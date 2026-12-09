import Foundation
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

@Suite("Document storage scaling", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["MODEDIT_STORAGE_BENCHMARK"] == "1"))
struct DocumentStorageScalingTests {
    @Test func measureStorageAndSnapshots() throws {
        var rows: [[String: Any]] = []
        for megabytes in [10, 50] {
            let line = "A line of source text with a small value.\r\n"
            let source = String(repeating: line, count: megabytes * 1024 * 1024 / line.utf8.count)
            for percent in [10, 90] {
                let document = EditorDocument()
                let start = DispatchTime.now().uptimeNanoseconds
                document.setText(source)
                let load = DispatchTime.now().uptimeNanoseconds - start
                let location = document.textLength * percent / 100
                var samples: [UInt64] = []
                for iteration in 0..<45 {
                    let begin = DispatchTime.now().uptimeNanoseconds
                    document.replaceText(in: NSRange(location: location, length: 0), with: "x")
                    document.replaceText(in: NSRange(location: location, length: 1), with: "")
                    let duration = DispatchTime.now().uptimeNanoseconds - begin
                    if iteration >= 5 { samples.append(duration / 2) }
                }
                let beforeSnapshot = DispatchTime.now().uptimeNanoseconds
                let first = document.snapshot()
                let cold = DispatchTime.now().uptimeNanoseconds - beforeSnapshot
                var snapshots: [EditorDocument.Snapshot] = []
                var warm: [UInt64] = []
                for _ in 0..<9 {
                    let begin = DispatchTime.now().uptimeNanoseconds
                    snapshots.append(document.snapshot())
                    warm.append(DispatchTime.now().uptimeNanoseconds - begin)
                }
                #expect(first.text == source)
                #expect(snapshots.allSatisfy { $0.text == source })
                #expect(document.numberOfLines == source.utf8.filter { $0 == 10 }.count + 1)
                let row: [String: Any] = ["megabytes": megabytes, "percent": percent,
                    "utf16Length": document.textLength, "lineCount": document.numberOfLines,
                    "loadNanoseconds": load, "editMedianNanoseconds": samples.sorted()[samples.count / 2],
                    "firstSnapshotNanoseconds": cold, "repeatedSnapshotMedianNanoseconds": warm.sorted()[warm.count / 2],
                    "iterations": 40]
                rows.append(row)
                print("STORAGE \(megabytes) MB at \(percent)%: \(row)")
            }
        }
        if let path = ProcessInfo.processInfo.environment["MODEDIT_STORAGE_OUTPUT"] {
            let artifact: [String: Any] = ["rows": rows,
                "operatingSystem": ProcessInfo.processInfo.operatingSystemVersionString,
                "processorCount": ProcessInfo.processInfo.processorCount,
                "scope": "EditorDocument mutation and snapshots; excludes TextKit, highlighting, language analysis and rendering",
                "snapshotPolicy": "Retain nine same-revision snapshots; validate text outside the timed boundary"]
            try JSONSerialization.data(withJSONObject: artifact, options: [.prettyPrinted, .sortedKeys])
                .write(to: URL(fileURLWithPath: path))
        }
    }
}
