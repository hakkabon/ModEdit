import CoreGraphics
import DOTLanguage
import Foundation
import IncrementalParsing
import SwiftLayout

/// Renders a laid-out DOT graph as an inline SVG page.
///
/// The macOS preview draws the graph with SwiftUI's `Canvas`; export uses this
/// SVG projection of the same `DOTPreviewDrawing`, so node positions, routed
/// edges, labels and arrowheads match the native pane without taking a
/// screenshot. Text is escaped before it is placed in SVG content.
public enum DOTSVG {
    public static let padding: CGFloat = 28

    public static func page(for drawing: DOTPreviewDrawing) -> String {
        PreviewPage.wrap(body: body(for: drawing))
    }

    public static func body(for drawing: DOTPreviewDrawing) -> String {
        guard !drawing.nodes.isEmpty else {
            return "<p>This graph has no nodes.</p>"
        }

        let bounds = drawing.bounds.insetBy(dx: -padding, dy: -padding)
        let width = max(1, bounds.width)
        let height = max(1, bounds.height)
        let viewBox = "\(number(bounds.minX)) \(number(bounds.minY)) "
            + "\(number(width)) \(number(height))"

        var content = ""
        content += "<g class=\"edges\">\n"
        for route in drawing.routes {
            guard let path = pathData(for: route) else { continue }
            content += "<path class=\"edge\" d=\"\(path)\"/>\n"
            if drawing.directed, let arrow = route.arrowhead {
                content += "<polygon class=\"arrow\" points=\""
                    + "\(point(arrow.tip)) \(point(arrow.left)) \(point(arrow.right))"
                    + "\"/>\n"
            }
        }
        content += "</g>\n"

        content += "<g class=\"edge-labels\">\n"
        for route in drawing.routes {
            guard let label = drawing.edgeLabels[route.id],
                  let center = route.labelPosition
            else { continue }
            let width = DOTPreviewLayout.measuredTextWidth(label, size: 11) + 10
            let rect = CGRect(x: CGFloat(center.x) - width / 2,
                              y: CGFloat(center.y) - 11,
                              width: width,
                              height: 22)
            content += "<g class=\"edge-label\">"
            content += "<rect x=\"\(number(rect.minX))\" y=\"\(number(rect.minY))\" "
                + "width=\"\(number(rect.width))\" height=\"\(number(rect.height))\" rx=\"4\"/>"
            content += "<text x=\"\(number(CGFloat(center.x)))\" "
                + "y=\"\(number(CGFloat(center.y)))\" text-anchor=\"middle\" "
                + "dominant-baseline=\"middle\">\(HTMLEscaping.escape(label))</text>"
            content += "</g>\n"
        }
        content += "</g>\n"

        content += "<g class=\"nodes\">\n"
        for node in drawing.nodes {
            let rect = CGRect(x: node.center.x - node.size.width / 2,
                              y: node.center.y - node.size.height / 2,
                              width: node.size.width,
                              height: node.size.height)
            content += "<g class=\"node\">"
            content += "<rect x=\"\(number(rect.minX))\" y=\"\(number(rect.minY))\" "
                + "width=\"\(number(rect.width))\" height=\"\(number(rect.height))\" rx=\"7\"/>"
            content += text(for: node)
            content += "</g>\n"
        }
        content += "</g>\n"

        return """
        <style>
        .dot-graph { display: flex; justify-content: center; }
        .dot-graph svg { max-width: 100%; height: auto; }
        .dot-graph .edge { fill: none; stroke: rgba(127,127,127,0.85); stroke-width: 1.5; stroke-linecap: round; stroke-linejoin: round; }
        .dot-graph .arrow { fill: rgba(127,127,127,0.85); }
        .dot-graph .node rect { fill: rgba(10,132,255,0.12); stroke: rgba(10,132,255,0.55); stroke-width: 1; }
        .dot-graph .node text { fill: currentColor; font: 13px -apple-system, sans-serif; }
        .dot-graph .edge-label rect { fill: rgba(127,127,127,0.12); stroke: rgba(127,127,127,0.3); }
        .dot-graph .edge-label text { fill: currentColor; font: 11px -apple-system, sans-serif; }
        </style>
        <div class="dot-graph">
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="\(viewBox)" width="\(number(width))" height="\(number(height))" role="img" aria-label="DOT graph">
        <title>DOT graph</title>
        \(content)</svg>
        </div>
        """
    }

    private static func text(for node: DOTPreviewDrawing.Node) -> String {
        let lines = node.source.label
            .prefix(160)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .prefix(3)
            .map(String.init)
        guard !lines.isEmpty else { return "" }

        let lineHeight: CGFloat = 17
        let firstY = node.center.y - CGFloat(lines.count - 1) * lineHeight / 2
        var output = "<text x=\"\(number(node.center.x))\" "
            + "y=\"\(number(firstY))\" text-anchor=\"middle\" "
            + "dominant-baseline=\"middle\">"
        for (index, line) in lines.enumerated() {
            let dy = index == 0 ? 0 : lineHeight
            output += "<tspan x=\"\(number(node.center.x))\" dy=\"\(number(dy))\">"
                + "\(HTMLEscaping.escape(line))</tspan>"
        }
        output += "</text>"
        return output
    }

    private static func pathData(for route: FfiEdgeRoute) -> String? {
        var path = ""
        for segment in route.segments {
            switch segment {
            case .line(let start, let end):
                if path.isEmpty { path += "M \(point(start))" }
                path += " L \(point(end))"
            case .cubicCurve(let start, let control1, let control2, let end):
                if path.isEmpty { path += "M \(point(start))" }
                path += " C \(point(control1)) \(point(control2)) \(point(end))"
            }
        }
        return path.isEmpty ? nil : path
    }

    private static func point(_ value: FfiPoint) -> String {
        "\(number(CGFloat(value.x))),\(number(CGFloat(value.y)))"
    }

    private static func number(_ value: CGFloat) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"),
               Double(value))
    }
}

