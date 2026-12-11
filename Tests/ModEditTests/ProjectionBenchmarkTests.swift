import AppKit
import Foundation
import LaTeXLanguage
import RenderedText
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

/// Opt-in component profile. Parsing/projection, presentation metadata, range
/// queries and native styling are timed separately; their medians are not sums
/// or an end-to-end keystroke latency. See Docs/ProjectionPerformance.md.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MODEDIT_PROJECTION_BENCHMARK"] == "1"))
@MainActor
struct ProjectionBenchmarkTests {
    private struct Record: Codable {
        let format: String
        let kibibytes: Int
        let sourceUTF16: Int
        let editPercent: Int
        let blocks: Int
        let runs: Int
        let samplesMS: [String: [Double]]
    }
    private struct Report: Codable {
        let label: String
        let operatingSystem: String
        let records: [Record]
    }

    @Test func measureProjectionStages() throws {
        let environment = ProcessInfo.processInfo.environment
        // Warm-only runs keep initial construction out of CPU samples. The
        // default campaign remains unchanged for comparison with older reports.
        let formats = ["markdown", "latex"].filter { format in
            environment["MODEDIT_PROJECTION_FORMAT"].map { $0 == format } ?? true
        }
        let sizes = [64, 256].filter { size in
            environment["MODEDIT_PROJECTION_SIZE"].flatMap(Int.init).map { $0 == size } ?? true
        }
        let edits = min(501, max(3, Int(environment["MODEDIT_PROJECTION_EDITS"] ?? "11") ?? 11))
        let editPercent = min(100, max(0, Int(environment["MODEDIT_PROJECTION_EDIT_PERCENT"] ?? "90") ?? 90))
        var records: [Record] = []
        for format in formats {
            for size in sizes {
                let unit = format == "markdown"
                    ? "A café 👩🏽‍💻 **bold** phrase, &amp; a [link](https://example.com).\n\n"
                    : "A café 👩🏽‍💻 \\textbf{bold} phrase and \\alpha.\n\n"
                let source = String(repeating: unit, count: size * 1024 / unit.utf8.count)
                var raw: EditorProjection = try format == "latex" ? .latex(source: source)
                    : .markdown(MarkdownRenderedText(source: source))
                var presentation = try RenderedEditorPresentation(source: source, latex: format == "latex")
                var parser = format == "latex" ? try LaTeXParser() : nil
                _ = parser?.parse(source)
                let offset = (source as NSString).length * editPercent / 100
                var samples: [String: [Double]] = [:]
                func timed<T>(_ stage: String, divisor: Double = 1, _ body: () throws -> T) rethrows -> T {
                    let start = DispatchTime.now().uptimeNanoseconds
                    // Model separate editor operations: do not retain Foundation
                    // temporaries from cold construction across later edit samples.
                    let result = try autoreleasepool(invoking: body)
                    samples[stage, default: []].append(
                        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000 / divisor)
                    return result
                }
                // New instances isolate the regex-input bridge during an
                // initial projection. Shared rule compilation was warmed above;
                // the first observation is dropped like the incremental stages.
                for _ in 0..<(environment["MODEDIT_PROJECTION_WARM_ONLY"] == "1" ? 0 : 4) {
                    let cold: EditorProjection = try timed("cold-projection") {
                        try format == "latex" ? .latex(source: source)
                            : .markdown(MarkdownRenderedText(source: source))
                    }
                    #expect(cold.document.source == source)
                }
                for step in 0..<edits {
                    let oldSource = presentation.source as NSString
                    let oldSubstitutions = presentation.substitutions
                    let oldImages = presentation.images
                    let edit = SourceEdit(range: offset..<(offset + step % 2),
                                          replacement: step.isMultiple(of: 2) ? "x" : "")
                    _ = try timed("projection-edit") { try raw.apply(edit) }
                    if parser != nil {
                        let syntax = timed("parser-edit") {
                            parser?.parse(raw.document.source, edit: edit.range,
                                          replacementLength: edit.replacement.utf16.count)
                        }
                        #expect(syntax?.nodes.isEmpty == false)
                    }
                    let rebuilt = try timed("document-materialization") {
                        try RenderedDocument(source: raw.document.source, blocks: raw.document.blocks)
                    }
                    #expect(rebuilt.map == raw.document.map)
                    #expect(rebuilt.displayText.utf8.elementsEqual(raw.document.displayText.utf8))
                    _ = try timed("presentation-edit") { try presentation.apply(edit) }
                    #expect(raw.document.source == presentation.source)
                    // Compare policies in the same process/iteration, using
                    // identical prepared runs. Alternate order to reduce cache
                    // bias; neither stage includes parsing or projection.
                    let prefixEnd = oldSource.lineRange(for: NSRange(
                        location: min(edit.range.lowerBound, raw.reusableSourcePrefixEnd), length: 0)).location
                    for reuse in step.isMultiple(of: 2) ? [false, true] : [true, false] {
                        let metadata = timed(reuse ? "metadata-reuse" : "metadata-full") {
                            reuse ? RenderedEditorPresentation.makeMetadata(in: raw.document,
                                retaining: oldSubstitutions, images: oldImages, before: prefixEnd)
                                : RenderedEditorPresentation.makeMetadata(in: raw.document)
                        }
                        #expect(metadata.substitutions == presentation.substitutions)
                        #expect(metadata.images == presentation.images)
                    }
                }
                let fresh = try RenderedEditorPresentation(source: presentation.source, latex: format == "latex")
                #expect(presentation.substitutions == fresh.substitutions)
                #expect(presentation.images == fresh.images)
                #expect(presentation.spans(activeLine: nil) == fresh.spans(activeLine: nil))

                var checksum = 0
                for _ in 0..<16 {
                    timed("span-query", divisor: 100) {
                        for index in 0..<100 {
                            let start = offset + index % 31
                            for span in presentation.spans(intersecting: start..<(start + 60), activeLine: nil) {
                                checksum &+= span.sourceRange.lowerBound
                            }
                        }
                    }
                }
                let storage = NSTextStorage(string: presentation.source)
                let theme = EditorTheme()
                let styler = RenderedEditorStyler(theme: theme, tabSize: 4)
                let range = presentation.lineRange(containing: offset)
                let spans = presentation.spans(intersecting: range, activeLine: nil)
                for _ in 0..<16 {
                    timed("native-style") {
                        storage.beginEditing()
                        storage.setAttributes(theme.baseAttributes, range: NSRange(range))
                        styler.apply(spans: spans, to: storage, clippedTo: range, source: storage.mutableString)
                        storage.endEditing()
                    }
                }
                #expect(checksum != 0)
                #expect(storage.string == presentation.source)
                // Drop the first observation of each stage (lazy runtime/font work).
                let measured = samples.mapValues { Array($0.dropFirst()) }
                for stage in measured.keys.sorted() {
                    let sorted = measured[stage]!.sorted()
                    let median = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
                    print(String(format: "PROJECTION %@ %d KiB %@ median %.6f ms", format, size, stage, median))
                }
                records.append(.init(format: format, kibibytes: size, sourceUTF16: presentation.sourceLength,
                    editPercent: editPercent,
                    blocks: presentation.text.document.blocks.count,
                    runs: presentation.text.document.blocks.reduce(0) { $0 + $1.runs.count }, samplesMS: measured))
            }
        }
        let env = ProcessInfo.processInfo.environment
        if let path = env["MODEDIT_PROJECTION_OUTPUT"] {
            let report = Report(label: env["MODEDIT_PROJECTION_LABEL"] ?? "unlabelled",
                operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString, records: records)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(report).write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }
}
