import Foundation
import Darwin
import CoreServices
import Testing
@testable import ModEditAppKit

struct ProjectFileChangeFeedTests {
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test func batchesAtomicSavesDeletionAndMissingNestedFiles() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("chapter.tex")
        let missing = directory.appendingPathComponent("new/nested.tex")
        try "one".write(to: first, atomically: true, encoding: .utf8)
        let feed = ProjectFileChangeFeed(onChange: {})
        await feed.watch([first, missing])
        #expect(await feed.takeChanges() == nil) // Coverage has just changed.
        #expect(await feed.takeChanges() == [])
        try "two".write(to: first, atomically: true, encoding: .utf8)
        #expect(await feed.takeChanges()?.contains(first) == true)
        try FileManager.default.removeItem(at: first)
        #expect(await feed.takeChanges()?.contains(first) == true)
        try FileManager.default.createDirectory(at: missing.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "created".write(to: missing, atomically: true, encoding: .utf8)
        #expect(await feed.takeChanges()?.contains(missing) == true)
        // Moving coverage to the newly existing parent invalidates selective mode.
        await feed.watch([missing])
        #expect(await feed.takeChanges() == nil)
        feed.invalidate() // Same policy as event loss or application reactivation.
        #expect(await feed.takeChanges() == nil)
    }

    @Test func deletionKeepsItsPhysicalEventSpelling() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("chapter.tex")
        try "body".write(to: file, atomically: true, encoding: .utf8)
        let pointer = try #require(realpath(file.path, nil))
        let physicalPath = String(cString: pointer)
        free(pointer)
        let journal = ProjectFileChangeFeed.Journal(notify: {})
        journal.tracked = [file]
        journal.spellings = [file: ProjectFileChangeFeed.eventSpellings(file)]
        #expect(journal.spellings[file]?.contains(physicalPath) == true)
        try FileManager.default.removeItem(at: file)
        journal.record(path: physicalPath, flags: FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved))
        #expect(journal.changed == [file])
        #expect(ProjectFileChangeFeed.eventSpellings(file).contains(physicalPath))
    }

    @Test func droppedAndRootEventsRequireRescanAndNewCoverage() {
        let journal = ProjectFileChangeFeed.Journal(notify: {})
        for flag in [kFSEventStreamEventFlagMustScanSubDirs,
                     kFSEventStreamEventFlagUserDropped, kFSEventStreamEventFlagKernelDropped,
                     kFSEventStreamEventFlagEventIdsWrapped, kFSEventStreamEventFlagRootChanged,
                     kFSEventStreamEventFlagMount, kFSEventStreamEventFlagUnmount] {
            journal.needsScan = false
            journal.needsRestart = false
            journal.record(path: "/unrelated", flags: FSEventStreamEventFlags(flag))
            #expect(journal.needsScan)
            #expect(journal.needsRestart)
        }
    }

    @Test func detectsSymlinkRetargetAndExternalTargetChanges() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let one = directory.appendingPathComponent("one.tex")
        let two = directory.appendingPathComponent("two.tex")
        let link = directory.appendingPathComponent("chapter.tex")
        try "one".write(to: one, atomically: true, encoding: .utf8)
        try "two".write(to: two, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: one)
        let feed = ProjectFileChangeFeed(onChange: {})
        await feed.watch([link, one])
        _ = await feed.takeChanges()
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: two)
        #expect(await feed.takeChanges()?.contains(link) == true)
        await feed.watch([link, two])
        _ = await feed.takeChanges()
        try "new".write(to: two, atomically: true, encoding: .utf8)
        let changes = await feed.takeChanges()
        #expect(changes?.contains(link) == true)
        #expect(changes?.contains(two) == true)
    }
}
