import CoreServices
import Darwin
import Foundation

/// Directory events survive atomic saves, missing-file creation and inode replacement.
/// Only a flushed, uninterrupted stream may supply a selective `changedFiles` set.
/// All stream control (including the blocking flush barrier) runs off the main actor.
final class ProjectFileChangeFeed: @unchecked Sendable {
    final class Journal: @unchecked Sendable {
        let lock = NSLock()
        var tracked: Set<URL> = []
        var spellings: [URL: Set<String>] = [:]
        var changed: Set<URL> = []
        var needsScan = true
        var needsRestart = false
        let notify: @Sendable () -> Void

        init(notify: @escaping @Sendable () -> Void) { self.notify = notify }

        func record(path: String, flags: FSEventStreamEventFlags) {
            let gap = flags & FSEventStreamEventFlags(
                kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped |
                kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped |
                kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount |
                kFSEventStreamEventFlagUnmount) != 0
            // Do not standardize against the live filesystem: Foundation removes
            // /private for existing paths but retains it after deletion.
            let event = URL(fileURLWithPath: path).path
            lock.lock()
            if gap { needsScan = true; needsRestart = true }
            // A directory event invalidates descendants, including paths that do not exist yet.
            let affected = tracked.filter {
                (spellings[$0] ?? [$0.path]).contains {
                    $0 == event || $0.hasPrefix(event + "/")
                }
            }
            changed.formUnion(affected)
            lock.unlock()
            if gap || !affected.isEmpty { notify() }
        }
    }

    private let control = DispatchQueue(label: "ModEdit.project-files.control")
    private let events = DispatchQueue(label: "ModEdit.project-files.events")
    private let journal: Journal
    // Accessed only on control, except deinit after all queued operations have released self.
    private var stream: FSEventStreamRef?
    private var roots: Set<URL> = []
    private var stamps: [URL: FileStamp] = [:]

    /// FSEvents is asynchronous even with a delivery barrier. Metadata checks
    /// bridge the syscall-to-daemon delay without rereading source contents.
    /// Both link identity and resolved identity matter for retargeted aliases.
    private struct FileStamp: Equatable {
        let resolvedPath: String
        let link: Identity?
        let target: Identity?
        init(_ url: URL) {
            resolvedPath = url.resolvingSymlinksInPath().path
            link = Identity(url.path)
            target = Identity(resolvedPath)
        }
    }

    private struct Identity: Equatable {
        let device: Int32
        let inode: UInt64
        let size: Int64
        let mode: UInt16
        let modifiedSeconds: Int
        let modifiedNanos: Int
        let changedSeconds: Int
        let changedNanos: Int
        init?(_ path: String) {
            var value = stat()
            guard lstat(path, &value) == 0 else { return nil }
            device = value.st_dev; inode = value.st_ino
            size = value.st_size; mode = value.st_mode
            modifiedSeconds = value.st_mtimespec.tv_sec
            modifiedNanos = value.st_mtimespec.tv_nsec
            changedSeconds = value.st_ctimespec.tv_sec
            changedNanos = value.st_ctimespec.tv_nsec
        }
    }

    func isWatching() async -> Bool {
        await withCheckedContinuation { continuation in
            control.async { [self] in continuation.resume(returning: stream != nil) }
        }
    }

    init(onChange: @escaping @Sendable () -> Void) { journal = Journal(notify: onChange) }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    /// Recheck ancestors each time: a previously missing directory may now exist.
    /// Restarting coverage always requires a full read before selective mode resumes.
    func watch(_ files: Set<URL>) async {
        await withCheckedContinuation { continuation in
            control.async { [self] in
                let files = Set(files.map { $0.standardizedFileURL })
                var directories: Set<URL> = []
                for file in files {
                    // Also watch the directory containing any ancestor symlink.
                    // Watching only its target misses a retarget of the alias.
                    var ancestor = file
                    while ancestor.path != "/" {
                        // macOS's fixed /var, /tmp and /etc aliases are normalized
                        // below. Watching their parent would subscribe to all of /.
                        let systemAlias = ["/var", "/tmp", "/etc"].contains(ancestor.path)
                        if !systemAlias,
                           (try? FileManager.default.destinationOfSymbolicLink(atPath: ancestor.path)) != nil {
                            directories.insert(ancestor.deletingLastPathComponent().resolvingSymlinksInPath())
                        }
                        ancestor = ancestor.deletingLastPathComponent()
                    }
                    for spelling in [file, file.resolvingSymlinksInPath()] {
                        var parent = spelling.deletingLastPathComponent()
                        var isDirectory: ObjCBool = false
                        while !FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory)
                                || !isDirectory.boolValue {
                            let next = parent.deletingLastPathComponent()
                            if next == parent { break }
                            parent = next
                        }
                        directories.insert(parent.resolvingSymlinksInPath())
                    }
                }
                // FSEvents watches recursively; do not watch nested directories twice.
                directories = Set(directories.filter { candidate in
                    !directories.contains { other in
                        other != candidate && candidate.path.hasPrefix(other.path + "/")
                    }
                })
                journal.lock.lock()
                if journal.tracked != files { journal.needsScan = true }
                journal.tracked = files
                journal.spellings = Dictionary(uniqueKeysWithValues: files.map { ($0, Self.eventSpellings($0)) })
                journal.changed.formIntersection(files)
                let restart = journal.needsRestart
                journal.needsRestart = false
                journal.lock.unlock()
                if directories != roots || stream == nil || restart {
                    tearDown()
                    roots = directories
                    markUncertain()
                    if !directories.isEmpty { start(directories) }
                }
                continuation.resume()
            }
        }
    }

    /// Keep raw physical spellings independently of file existence. Foundation's
    /// standardization strips /private only while a path exists; applying it to
    /// event paths would consequently lose the deletion that removes that path.
    static func eventSpellings(_ file: URL) -> Set<String> {
        var result: Set<String> = [file.path]
        var ancestor = file
        var suffix: [String] = []
        while ancestor.path != "/" {
            if let physical = realpath(ancestor.path, nil) {
                let prefix = String(cString: physical)
                free(physical)
                let path = ([prefix] + suffix).joined(separator: "/")
                result.insert(path)
            }
            suffix.insert(ancestor.lastPathComponent, at: 0)
            ancestor = ancestor.deletingLastPathComponent()
        }
        return result
    }

    /// Enqueue synchronously so stop cannot overtake a subsequent watch request
    /// through an independently scheduled main-actor task.
    func stop() {
        control.async { [self] in
            tearDown()
            roots = []
            stamps = [:]
            journal.lock.lock()
            journal.tracked = []
            journal.spellings = [:]
            journal.changed = []
            journal.needsScan = true
            journal.lock.unlock()
        }
    }

    private func start(_ directories: Set<URL>) {
        var context = FSEventStreamContext(version: 0,
            info: Unmanaged.passUnretained(journal).toOpaque(),
            retain: { pointer in
                guard let pointer else { return nil }
                _ = Unmanaged<Journal>.fromOpaque(pointer).retain()
                return pointer
            }, release: { pointer in
                if let pointer { Unmanaged<Journal>.fromOpaque(pointer).release() }
            }, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
            guard let info else { return }
            let journal = Unmanaged<Journal>.fromOpaque(info).takeUnretainedValue()
            let paths = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            for index in 0..<count {
                journal.record(path: String(cString: paths[index]), flags: flags[index])
            }
        }, &context, directories.map(\.path) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.05, FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents |
                kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, events)
        if !FSEventStreamStart(stream) { tearDown() }
    }

    private func tearDown() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    func invalidate(restarting: Bool = false) {
        journal.lock.lock()
        journal.needsScan = true
        journal.needsRestart = journal.needsRestart || restarting
        journal.lock.unlock()
    }

    private func markUncertain() {
        journal.lock.lock()
        journal.needsScan = true
        journal.lock.unlock()
    }

    /// Consumes a batch, not an acknowledgement of success. A failed/cancelled
    /// analysis must call invalidate() so its consumed changes cannot be lost.
    func takeChanges() async -> Set<URL>? {
        await withCheckedContinuation { continuation in
            control.async { [self] in
                // FlushSync waits for callbacks on the separate events queue.
                if let stream { FSEventStreamFlushSync(stream) }
                journal.lock.lock()
                let current = Dictionary(uniqueKeysWithValues: journal.tracked.map { ($0, FileStamp($0)) })
                for (file, stamp) in current where stamps[file] != stamp {
                    journal.changed.insert(file)
                }
                stamps = current
                let result = journal.needsScan || stream == nil ? nil : journal.changed
                journal.needsScan = false
                journal.changed.removeAll()
                journal.lock.unlock()
                continuation.resume(returning: result)
            }
        }
    }
}
