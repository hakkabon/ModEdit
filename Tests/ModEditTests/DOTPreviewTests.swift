import CoreGraphics
import DOTLanguage
import IncrementalParsing
import PDFKit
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
    let layout = DOTPreviewLayout()
    let drawing = try await layout.draw(graph)
    #expect(drawing.directed)
    #expect(drawing.nodes.count == 2)
    #expect(drawing.nodes.contains { $0.source.label == "Start" && $0.source.range.length == 1 })
    #expect(drawing.routes.count == 4)
    #expect(drawing.routes.contains { $0.isSelfLoop })
    #expect(Set(drawing.routes.compactMap { drawing.edgeLabels[$0.id] }) == ["first", "second", "return", "loop"])
    #expect(drawing.routes.allSatisfy { !$0.segments.isEmpty && $0.labelPosition != nil })
    #expect(!drawing.bounds.isEmpty)

    var display = DOTPreviewDisplay()
    display.show(drawing, revision: 1)
    #expect(display.canReveal(at: 1))
    let invalid = try await session.analyzeGraph(.init(text: "digraph { a ->", revision: .init(2)))
    #expect(invalid == .invalid)
    display.report("Check Problems for the current DOT errors.")
    #expect(display.drawing?.nodes.count == 2)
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
    #expect(display.drawing?.directed == false)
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

@Test func dotPDFDrawsTheGraphOnOnePaperPage() async throws {
    let drawing = try await dotDrawing(for: #"""
        digraph {
            a [label="Start <one>"]
            a -> b [label="first & only"]
        }
        """#)

    let data = try DOTPDFRenderer.pdfData(for: drawing)
    let pdf = try #require(PDFDocument(data: data))
    #expect(pdf.pageCount == 1)
    let page = try #require(pdf.page(at: 0))
    #expect(page.bounds(for: .mediaBox) == CGRect(x: 0, y: 0, width: 612, height: 792))

    let text = page.string ?? ""
    #expect(text.contains("Start <one>"))
    #expect(text.contains("first & only"))
}

@Test func dotPDFScalesALargeGraphIntoTheMargins() async throws {
    let edges = (0..<40).map { "n\($0) -> n\($0 + 1)" }.joined(separator: "\n")
    let drawing = try await dotDrawing(for: "digraph {\n\(edges)\n}")
    let margin: CGFloat = 54

    let data = try DOTPDFRenderer.pdfData(for: drawing, margin: margin)
    let pdf = try #require(PDFDocument(data: data))
    let page = try #require(pdf.page(at: 0))
    let text = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters))
    let bounds = try #require(text?.bounds(for: page))

    #expect(!bounds.isEmpty)
    #expect(bounds.minX >= margin - 1)
    #expect(bounds.minY >= margin - 1)
    #expect(bounds.maxX <= 612 - margin + 1)
    #expect(bounds.maxY <= 792 - margin + 1)
}

@Test func dotPDFRejectsEmptyGraphsAndImpossiblePages() async throws {
    let empty = DOTPreviewDrawing(nodes: [], routes: [], edgeLabels: [:],
                                  directed: true, bounds: .zero)
    #expect(throws: DOTPDFError.self) {
        _ = try DOTPDFRenderer.pdfData(for: empty)
    }

    let drawing = try await dotDrawing(for: "digraph { a }")
    #expect(throws: DOTPDFError.self) {
        _ = try DOTPDFRenderer.pdfData(for: drawing, margin: 400)
    }
}

private func dotDrawing(for source: String) async throws -> DOTPreviewDrawing {
    let preview = try await DOTProviderSession().analyzeGraph(
        .init(text: source, revision: .init(1)))
    guard case .graph(let graph) = preview else {
        Issue.record("Expected a drawable graph")
        throw DOTPDFError.emptyGraph
    }
    return try await DOTPreviewLayout().draw(graph)
}
