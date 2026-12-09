import AppKit
import LaTeXLanguage
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

/// Run in release mode with MODEDIT_BENCHMARK=1. These stages use the
/// production components independently so a slow layout cannot be mistaken
/// for an expensive buffer edit. Their sum is not end-to-end typing latency.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MODEDIT_BENCHMARK"] == "1"))
@MainActor
struct LaTeXEditingBenchmarkTests {
    @Test(arguments: [64, 256])
    func measureEditingStages(kibibytes: Int) throws {
        let paragraph = "Example with café and a forward reference \\ref{intro}.\n"
        let source = "\\label{intro}\n" + String(repeating: paragraph,
            count: kibibytes * 1024 / paragraph.utf8.count)
        for percent in [10, 90] {
            let text = source as NSString
            let line = text.lineRange(for: NSRange(location: text.length * percent / 100, length: 0))
            let offset = line.location + 3
            let document = EditorDocument()
            document.setText(source)
            var parser = try LaTeXParser()
            var labels = LaTeXLabelIndex()
            labels.update(parser.parse(source), source: source, parser: parser)

            let storage = NSTextStorage(string: source)
            let layout = NSLayoutManager()
            layout.allowsNonContiguousLayout = true
            let container = NSTextContainer(size: NSSize(width: 650, height: CGFloat.greatestFiniteMagnitude))
            storage.addLayoutManager(layout)
            layout.addTextContainer(container)
            let viewport = NSRange(location: line.location, length: min(1200, text.length - line.location))
            layout.ensureLayout(forCharacterRange: viewport)

            var samples: [String: [Double]] = [:]
            func timed<T>(_ stage: String, _ action: () -> T) -> T {
                let start = DispatchTime.now().uptimeNanoseconds
                let value = action()
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                samples[stage, default: []].append(Double(elapsed) / 1_000_000)
                return value
            }
            for step in 0..<9 {
                // Alternate inserting and deleting at the same UTF-16 position.
                let range = NSRange(location: offset, length: step % 2)
                let replacement = step.isMultiple(of: 2) ? "x" : ""
                _ = timed("buffer") { document.replaceText(in: range, with: replacement) }
                let snapshot = timed("snapshot") { document.text }
                let syntax = timed("parse") {
                    parser.parse(snapshot, edit: offset..<(offset + range.length),
                                 replacementLength: replacement.utf16.count)
                }
                let diagnostics = timed("bindings+diagnostics") {
                    labels.update(syntax, source: snapshot, parser: parser)
                    return labels.diagnostics
                }
                timed("TextKit edit+layout") {
                    storage.replaceCharacters(in: range, with: replacement)
                    layout.ensureLayout(forCharacterRange: viewport)
                }
                let lastReference = (snapshot as NSString).range(of: "intro", options: .backwards)
                #expect(labels.definition(at: lastReference.location) == (7..<12))
                #expect(diagnostics.isEmpty)
                #expect(storage.string == snapshot)
            }
            for key in samples.keys.sorted() {
                let values = samples[key]!.dropFirst().sorted()
                print(String(format: "LATEX %d KiB @%d%% %@ median %.3f ms",
                             kibibytes, percent, key, (values[3] + values[4]) / 2))
            }
        }
    }
}
