import AppKit
import Testing
import UniformTypeIdentifiers
import WebKit
@testable import ModEditCore
@testable import ModEditAppKit

/// Observers and event dispatch share this history on the main actor.
@MainActor
private final class KeyEvents {
    var starts: [UInt64: ContinuousClock.Instant] = [:]
}

extension LivePreviewWindowTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MODEDIT_BENCHMARK"] == "1"))
    func measureWindowEditingLoop() async throws {
        for (ext, percent) in [("tex", 10), ("tex", 90), ("md", 50)] {
            try await measureWindow(ext: ext, percent: percent)
        }
    }

    private func measureWindow(ext: String, percent: Int) async throws {
        let paragraph = "A paragraph of example prose with an accented word café.\n\n"
        let block = ext == "md" ? "```json\n{\"name\":\"BenchKey\"\n```\n\n" : "\\emph{BenchKey} \\ref{missing}\n\n"
        let paragraphs = (64 * 1024 - block.utf8.count) / paragraph.utf8.count
        let before = paragraphs * percent / 100
        let source = String(repeating: paragraph, count: before) + block
            + String(repeating: paragraph, count: paragraphs - before)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ext)
        try source.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let document = ModEditDocument()
        document.fileURL = url
        try document.read(from: url, ofType: (ext == "md" ? UTType.markdownText : .latex).identifier)
        document.makeWindowControllers()
        let controller = try #require(document.windowControllers.first as? ModEditWindowController)
        let window = try #require(controller.window)
        defer { document.updateChangeCount(.changeCleared); window.close() }
        let model = controller.model
        model.showPreview = true
        model.showProblems = true
        model.showsRenderedEditing = false
        controller.showWindow(nil)
        let root = try #require(window.contentView)
        root.layoutSubtreeIfNeeded()
        let editor = try #require(descendant(EditorNSTextView.self, in: root))
        let web = try #require(descendant(WKWebView.self, in: root))
        let caret = NSMaxRange((source as NSString).range(of: "BenchKey"))
        editor.setSelectedRange(NSRange(location: caret, length: 0))
        editor.scrollRangeToVisible(editor.selectedRange())
        try #require(window.makeFirstResponder(editor))
        let clock = ContinuousClock()
        let events = KeyEvents()
        var draws: [UInt64: Double] = [:]
        var problems: [UInt64: Double] = [:]
        var previews: [UInt64: Double] = [:]
        let initial = model.textRevision
        func elapsed(_ start: ContinuousClock.Instant) -> Double {
            let d = start.duration(to: clock.now).components
            return Double(d.seconds) * 1000 + Double(d.attoseconds) / 1e15
        }
        editor.didDrawSource = { dirtyRect in
            // Count a draw only if it covers the newly typed character.
            guard let layout = editor.layoutManager, let container = editor.textContainer else { return }
            let insertion = editor.selectedRange().location
            guard insertion > caret else { return }
            let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: insertion - 1, length: 1),
                                           actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
                .offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y)
            guard dirtyRect.intersects(rect), editor.visibleRect.intersects(rect) else { return }
            let revision = model.textRevision
            if draws[revision] == nil, let start = events.starts[revision] { draws[revision] = elapsed(start) }
        }
        defer { editor.didDrawSource = nil }
        model.didPresentProblems = { revision in
            #expect(revision == model.textRevision)
            if problems[revision] == nil, let start = events.starts[revision] { problems[revision] = elapsed(start) }
        }
        defer { model.didPresentProblems = nil }
        // Observe what WebKit actually installed. Each typed x identifies a
        // different revision, even when debounce skips intermediate previews.
        let js = "(document.body?.innerText.match(/BenchKey(x*)/) || [null, null])[1]?.length ?? -1"
        var latest = -1
        let observer = Task { @MainActor in
            while !Task.isCancelled {
                if let count = try? await web.evaluateJavaScript(js) as? Int, count >= 0 {
                    #expect(count >= latest, "An older preview replaced a newer one")
                    latest = count
                    let revision = initial + UInt64(count)
                    if previews[revision] == nil, let start = events.starts[revision] { previews[revision] = elapsed(start) }
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        defer { observer.cancel() }
        func waitUntil(_ ready: () -> Bool) async throws {
            let deadline = clock.now.advanced(by: .seconds(10))
            while !ready(), clock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            try #require(ready(), "format=\(ext) revision=\(model.textRevision) DOM marker=\(latest) draws=\(draws.count) Problems=\(problems.count)")
        }
        try await waitUntil { latest == 0 && model.languageAnalysis?.revision.rawValue == initial }
        try #require(model.problemCount > 0)
        for _ in 0..<20 {
            for _ in 0..<3 {
                let revision = model.textRevision + 1
                let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: 7))
                events.starts[revision] = clock.now
                window.sendEvent(event)
                try #require(model.textRevision == revision)
                try await Task.sleep(for: .milliseconds(30))
            }
            let revision = model.textRevision
            try await waitUntil { draws[revision] != nil && problems[revision] != nil && previews[revision] != nil }
        }
        // Let outstanding callbacks drain and check the final source and DOM.
        try await Task.sleep(for: .milliseconds(350))
        #expect(editor.string == (source as NSString).replacingCharacters(
            in: NSRange(location: caret, length: 0), with: String(repeating: "x", count: 60)))
        #expect(latest == 60)
        for (stage, samples) in [("source", draws), ("Problems", problems), ("preview", previews)] {
            let values = samples.values.sorted()
            try #require(!values.isEmpty)
            let mid = values.count / 2
            let median = (values[mid] + values[(values.count - 1) / 2]) / 2
            let p95 = values[Int(ceil(0.95 * Double(values.count))) - 1]
            print(String(format: "WINDOW %@ @%d%% %@ %d/60 median %.1f ms p95 %.1f ms",
                         ext, percent, stage, values.count, median, p95))
        }
    }
}
