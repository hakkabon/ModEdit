import CoreGraphics
import DOTLanguage
import IncrementalParsing
import DOTRendering
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

@Test func dotPreviewLaysOutLabelsAndRetainsTheLastDrawableRevision() async throws {
    let source = #"""
        digraph {
            a [label="Start"]
            a -> b [label="first"]
            a -> b [label="second"]
            b -> a [label="return"]
            b -> b [label="loop"]
        }
        """#
    let session = DOTProviderSession()
    let preview = try await session.analyzeGraph(.init(text: source, revision: .init(1)))
    guard case .graph(let graph) = preview else {
        Issue.record("Expected a drawable graph")
        return
    }
    let layout = DOTLayout()
    let drawing = try await layout.draw(graph)
    #expect(drawing.scene.directed)
    #expect(drawing.scene.nodes.count == 2)
    #expect(drawing.sources.values.contains { $0.label == "Start" && $0.range.length == 1 })
    #expect(drawing.scene.routes.count == 4)
    #expect(drawing.scene.routes.contains { $0.isSelfLoop })
    #expect(Set(drawing.scene.routes.compactMap { drawing.scene.edgeLabels[$0.id] }) == ["first", "second", "return", "loop"])
    #expect(drawing.scene.routes.allSatisfy { !$0.segments.isEmpty && $0.labelPosition != nil })
    #expect(!drawing.scene.bounds.isEmpty)

    var display = DOTPreviewDisplay()
    display.show(drawing, revision: 1)
    #expect(display.canReveal(at: 1))
    let invalid = try await session.analyzeGraph(.init(text: "digraph { a ->", revision: .init(2)))
    #expect(invalid == .invalid)
    display.report("Check Problems for the current DOT errors.")
    #expect(display.drawing?.scene.nodes.count == 2)
    #expect(display.message?.hasPrefix("Showing the previous graph.") == true)
    #expect(!display.canReveal(at: 2))

    let fixed = try await session.analyzeGraph(.init(text: "graph { a -- b }", revision: .init(3)))
    guard case .graph(let undirected) = fixed else {
        Issue.record("Expected a drawable undirected graph")
        return
    }
    let updated = try await layout.draw(undirected)
    display.show(updated, revision: 3)
    #expect(display.message == nil)
    #expect(display.canReveal(at: 3))
    #expect(display.drawing?.scene.directed == false)
}

@Test func dotFormatOffersNativePreviewAndHTMLExport() {
    let format = DOTFormat()
    #expect(format.supportsPreview)
    #expect(format.makePreviewRenderer() != nil)
}

@Test func dotRendererProjectsTheNativeGraphAsEscapedSVG() async throws {
    let source = #"""
        digraph {
            a [label="Start <one>"]
            a -> b [label="first & only"]
        }
        """#
    let html = try await DOTPreviewRenderer().renderHTML(from: source)

    #expect(html.contains("<svg"))
    #expect(html.contains("Start &lt;one&gt;"))
    #expect(html.contains("first &amp; only"))
    #expect(html.contains("class=\"node\""))
    #expect(html.contains("class=\"edge\""))
    #expect(html.contains("class=\"arrow\""))
    #expect(html.contains(PreviewPage.contentSecurityPolicy))
}

@Test func dotRendererRejectsInvalidSource() async {
    await #expect(throws: DOTPreviewExportError.self) {
        _ = try await DOTPreviewRenderer().renderHTML(from: "digraph { a ->")
    }
}

@Test func dotRendererMatchesTheNativePreviewSizeLimit() async {
    let source = "digraph { a }\n" + String(repeating: "// padding\n", count: 6_000)
    #expect(source.utf16.count > DOTPreviewRenderer.maximumSourceLength)

    await #expect(throws: DOTPreviewExportError.self) {
        _ = try await DOTPreviewRenderer().renderHTML(from: source)
    }
}
