import Foundation
import AppKit
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

@Suite(.serialized)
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

    /// Await an observable result rather than assuming an OS event latency.
    @MainActor private func eventually(_ label: String = "project update", _ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(6)
        while !predicate(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(predicate(), Comment(rawValue: "Timed out waiting for " + label))
    }

    @Test @MainActor func fileEventsRefreshProblemsWithoutTyping() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("main.tex")
        let parts = directory.appendingPathComponent("parts")
        let child = parts.appendingPathComponent("chapter.tex")
        let buffer = EditorDocument()
        buffer.setText("\\input{parts/chapter} See \\ref{intro}")
        let model = EditorModel(document: buffer)
        model.setFormat(LaTeXFormat())
        model.documentURL = root
        defer { model.stopProjectUpdates(closing: true) }
        await model.refreshLanguageDiagnostics()
        #expect(model.languageAnalysis?.diagnostics.contains { $0.message.contains("Cannot read included") } == true)
        try FileManager.default.createDirectory(at: parts, withIntermediateDirectories: true)
        try "\\label{intro}".write(to: child, atomically: true, encoding: .utf8)
        try await eventually("nested file creation") { model.languageAnalysis?.diagnostics.isEmpty == true }
        try "\\label{changed}".write(to: child, atomically: true, encoding: .utf8)
        try await eventually("replacement") {
            model.languageAnalysis?.diagnostics.map(\.message) == ["Unresolved reference ‘intro’"]
        }
        try FileManager.default.removeItem(at: parts)
        try await eventually("directory deletion") {
            model.languageAnalysis?.diagnostics.contains { $0.message.contains("Cannot read included") } == true
        }
        try FileManager.default.createDirectory(at: parts, withIntermediateDirectories: true)
        try "\\label{intro}".write(to: child, atomically: true, encoding: .utf8)
        try await eventually("directory recreation") { model.languageAnalysis?.diagnostics.isEmpty == true }
    }

    @Test @MainActor func unchangedProjectsAvoidReadsAndEditsLoadOnlyTheirOwner() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("main.tex")
        let child = directory.appendingPathComponent("chapter.tex")
        let sibling = directory.appendingPathComponent("other.tex")
        try "\\label{intro}".write(to: child, atomically: true, encoding: .utf8)
        try "Unrelated prose".write(to: sibling, atomically: true, encoding: .utf8)
        let buffer = EditorDocument()
        buffer.setText("\\input{chapter} \\input{other} See \\ref{intro}")
        let model = EditorModel(document: buffer)
        model.setFormat(LaTeXFormat())
        model.documentURL = root
        defer { model.stopProjectUpdates(closing: true) }
        await model.refreshLanguageDiagnostics()
        await model.refreshLanguageDiagnostics()
        #expect(model.latestProjectAnalysis?.updateMetrics.loadedFiles.isEmpty == true)
        try "prefix \\label{intro}".write(to: child, atomically: true, encoding: .utf8)
        await model.refreshLanguageDiagnostics()
        #expect(model.latestProjectAnalysis?.sources[child] == "prefix \\label{intro}")
        // A watcher/read race can finish with a cached reconciliation pass.
        // The updated source above and target below prove that child was read;
        // this last pass may read nothing, but must not read an unrelated file.
        #expect(model.latestProjectAnalysis?.updateMetrics.loadedFiles.isSubset(of: [child]) == true)
        #expect(model.latestProjectAnalysis?.updateMetrics.reparsedDocuments.isSubset(of: [child]) == true)
        let reference = (buffer.text as NSString).range(of: "intro").location
        #expect(model.latestProjectAnalysis?.definition(in: root, at: reference)?.range == 14..<19)
    }

    @Test @MainActor func anotherOpenBufferAndItsClosureRefreshDependentProblems() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("main.tex")
        let child = directory.appendingPathComponent("chapter.tex")
        try "\\label{disk}".write(to: child, atomically: true, encoding: .utf8)
        let childDocument = ModEditDocument(registry: .standard, formatStore: InMemoryFormatPreferenceStore())
        childDocument.fileURL = child
        childDocument.buffer.setText("\\label{intro}")
        let childModel = EditorModel(document: childDocument.buffer)
        childModel.documentURL = child
        NSDocumentController.shared.addDocument(childDocument)
        defer {
            NSDocumentController.shared.removeDocument(childDocument)
            childModel.stopProjectUpdates(closing: true)
        }
        let buffer = EditorDocument()
        buffer.setText("\\input{chapter} See \\ref{intro}")
        let model = EditorModel(document: buffer)
        model.setFormat(LaTeXFormat())
        model.documentURL = root
        defer { model.stopProjectUpdates(closing: true) }
        await model.refreshLanguageDiagnostics()
        #expect(model.languageAnalysis?.diagnostics.isEmpty == true) // Unsaved overlay wins.
        _ = childModel.applyTextEdit(editedRange: NSRange(location: 7, length: 5), delta: 0, replacement: "other")
        try await eventually {
            model.languageAnalysis?.diagnostics.map(\.message) == ["Unresolved reference ‘intro’"]
        }
        _ = childModel.applyTextEdit(editedRange: NSRange(location: 7, length: 5), delta: 0, replacement: "intro")
        try await eventually("no diagnostics") { model.languageAnalysis?.diagnostics.isEmpty == true }
        childDocument.close()
        try await eventually {
            model.languageAnalysis?.diagnostics.map(\.message) == ["Unresolved reference ‘intro’"]
        }
    }

    @Test @MainActor func externalBibliographyAndDirectoryAliasRefreshAutomatically() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let one = directory.appendingPathComponent("one")
        let two = directory.appendingPathComponent("two")
        let alias = directory.appendingPathComponent("linked")
        for folder in [one, two] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let bibliography = directory.appendingPathComponent("refs.bib")
        try "@book{key, title={Book}}".write(to: bibliography, atomically: true, encoding: .utf8)
        try "\\label{intro}".write(to: one.appendingPathComponent("chapter.tex"), atomically: true, encoding: .utf8)
        try "\\label{other}".write(to: two.appendingPathComponent("chapter.tex"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: one)
        let buffer = EditorDocument()
        buffer.setText("\\input{linked/chapter} \\ref{intro} \\bibliography{refs} \\cite{key}")
        let model = EditorModel(document: buffer)
        model.setFormat(LaTeXFormat())
        model.documentURL = directory.appendingPathComponent("main.tex")
        defer { model.stopProjectUpdates(closing: true) }
        await model.refreshLanguageDiagnostics()
        #expect(model.languageAnalysis?.diagnostics.isEmpty == true)
        try "@book{new, title={Book}}".write(to: bibliography, atomically: true, encoding: .utf8)
        try await eventually {
            model.languageAnalysis?.diagnostics.contains { $0.message.contains("Unresolved citation") } == true
        }
        try FileManager.default.removeItem(at: alias)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: two)
        try await eventually {
            model.languageAnalysis?.diagnostics.contains { $0.message == "Unresolved reference ‘intro’" } == true
        }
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
