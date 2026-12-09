import Foundation
import AppKit
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

struct LaTeXProjectNavigationTests {
    @Test @MainActor func editorRevealsTheIncludedLabel() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("main.tex")
        let chapter = directory.appendingPathComponent("chapter.tex")
        try "\\label{intro}".write(to: chapter, atomically: true, encoding: .utf8)
        let source = "\\input{chapter} See \\ref{intro}"
        let document = EditorDocument()
        document.setText(source)
        let model = EditorModel(document: document)
        model.setFormat(LaTeXFormat())
        model.documentURL = root
        let coordinator = EditorTextView.Coordinator(model: model)
        let view = NSTextView()
        view.string = source
        coordinator.attach(to: view)
        view.setSelectedRange(NSRange(location: (source as NSString).range(of: "intro").location, length: 0))
        var revealed: LaTeXProjectNavigation.Target?
        model.revealProjectTarget = { revealed = $0; return true }
        #expect(await model.goToDefinition())
        #expect(revealed?.url == chapter)
        #expect(revealed?.range == 7..<12)
    }

    @Test @MainActor func problemsAndNavigationAgreeAfterExternalLabelChanges() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("main.tex")
        let child = directory.appendingPathComponent("chapter.tex")
        let document = EditorDocument()
        document.setText("\\input{chapter} See \\ref{intro}")
        let model = EditorModel(document: document)
        model.setFormat(LaTeXFormat())
        model.documentURL = root
        try "\\label{intro}".write(to: child, atomically: true, encoding: .utf8)
        await model.refreshLanguageDiagnostics()
        #expect(model.problemCount == 0)
        try "\\label{renamed}".write(to: child, atomically: true, encoding: .utf8)
        await model.refreshLanguageDiagnostics()
        #expect(model.languageAnalysis?.diagnostics.map(\.message) == ["Unresolved reference ‘intro’"])
        try FileManager.default.removeItem(at: child)
        await model.refreshLanguageDiagnostics()
        #expect(model.languageAnalysis?.diagnostics.contains { $0.message.contains("Cannot read included") } == true)
    }

    @Test func includesUseCurrentBuffersAndInvalidateBindings() async throws {
        let root = URL(fileURLWithPath: "/tmp/project/main.tex")
        let chapter = URL(fileURLWithPath: "/tmp/project/chapter.tex")
        let source = "\\input{chapter}\nSee \\ref{intro}"
        let offset = (source as NSString).range(of: "intro").location
        let initial = "\\label{intro}"
        let first = try await LaTeXProjectNavigation.definition(root: root, source: source, offset: offset,
                                                         overlays: [chapter: initial])
        #expect(first?.url == chapter)
        #expect(first?.range == 7..<12)
        let moved = "😀\n" + initial
        let second = try await LaTeXProjectNavigation.definition(root: root, source: source, offset: offset,
                                                          overlays: [chapter: moved])
        #expect(second?.range == 10..<15)
        #expect(try await LaTeXProjectNavigation.definition(root: root, source: source, offset: offset,
            overlays: [chapter: "\\label{renamed}"]) == nil)
        #expect(try await LaTeXProjectNavigation.definition(root: root, source: source, offset: offset,
            overlays: [chapter: initial + initial]) == nil)
    }

    @Test func cyclesAndLiteralExamplesKeepNavigationBounded() async throws {
        let root = URL(fileURLWithPath: "/tmp/project/main.tex")
        let child = URL(fileURLWithPath: "/tmp/project/child.tex")
        let source = "\\input{child}\n\\ref{key}"
        let body = "% \\label{key}\n\\verb|\\label{key}|\n\\input{main}\n\\label{key}"
        let result = try await LaTeXProjectNavigation.definition(root: root, source: source,
            offset: source.utf16.count - 2, overlays: [root: source, child: body])
        #expect(result?.url == child)
        #expect(result?.range.lowerBound == (body as NSString).range(of: "key", options: .backwards).location)
    }
}
