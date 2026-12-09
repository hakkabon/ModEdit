import CoreGraphics
import CoreText
import Foundation
import SwiftLayout

/// Draws a laid-out DOT graph into a single PDF page.
///
/// The macOS export path renders DOT through the same SVG page used for HTML
/// and lets WebKit paginate it. The iPad prototype has no preview web view, so
/// this renderer projects `DOTPreviewDrawing` directly with Core Graphics and
/// Core Text. Both paths share node positions, routed edges, labels and
/// arrowheads from `DOTPreviewLayout`.
///
/// The graph is scaled down to fit the printable area and centered. A graph
/// that already fits is not enlarged, so a small graph keeps its preview size.
public enum DOTPDFRenderer {
    public static let padding: CGFloat = 28

    /// A page large enough for the graph or an error when there is nothing to
    /// draw. Page geometry is validated because a hand-edited setting could
    /// otherwise create a zero-sized or negative content rectangle.
    public static func pdfData(for drawing: DOTPreviewDrawing,
                        pageSize: CGSize = CGSize(width: 612, height: 792),
                        margin: CGFloat = 54) throws -> Data {
        guard !drawing.nodes.isEmpty else {
            throw DOTPDFError.emptyGraph
        }
        guard pageSize.width.isFinite, pageSize.height.isFinite,
              pageSize.width > 0, pageSize.height > 0,
              margin.isFinite, margin >= 0,
              margin * 2 < min(pageSize.width, pageSize.height)
        else { throw DOTPDFError.invalidPage }

        let padded = drawing.bounds.insetBy(dx: -padding, dy: -padding)
        guard padded.width.isFinite, padded.height.isFinite,
              padded.width > 0, padded.height > 0
        else { throw DOTPDFError.invalidPage }

        let output = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        let metadata: CFDictionary = [
            kCGPDFContextCreator as String: "ModEdit",
            kCGPDFContextTitle as String: "ModEdit DOT export"
        ] as CFDictionary
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer,
                                      mediaBox: &mediaBox,
                                      metadata)
        else { throw DOTPDFError.pdfCompositionFailed }

        context.beginPDFPage(nil)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(mediaBox)

        let contentWidth = pageSize.width - margin * 2
        let contentHeight = pageSize.height - margin * 2
        let scale = min(1, contentWidth / padded.width, contentHeight / padded.height)
        let scaledWidth = padded.width * scale
        let scaledHeight = padded.height * scale
        let originX = margin + (contentWidth - scaledWidth) / 2
        let originY = margin + (contentHeight - scaledHeight) / 2

        context.saveGState()
        // Flip the page's y axis so the drawing's top-left coordinates match
        // the preview. Text applies its own local flip in `drawText`.
        context.translateBy(x: originX, y: pageSize.height - originY)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -padded.minX, y: -padded.minY)

        drawEdges(drawing, in: context)
        drawEdgeLabels(drawing, in: context)
        drawNodes(drawing, in: context)

        context.restoreGState()
        context.endPDFPage()
        context.closePDF()

        guard !output.isEmpty else {
            throw DOTPDFError.pdfCompositionFailed
        }
        return output as Data
    }

    // MARK: Graph

    private static func drawEdges(_ drawing: DOTPreviewDrawing,
                                  in context: CGContext) {
        let color = CGColor(gray: 0.5, alpha: 0.85)
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(1.5)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        for route in drawing.routes {
            let path = CGMutablePath()
            for segment in route.segments {
                switch segment {
                case .line(let start, let end):
                    if path.isEmpty { path.move(to: point(start)) }
                    path.addLine(to: point(end))
                case .cubicCurve(let start, let control1, let control2, let end):
                    if path.isEmpty { path.move(to: point(start)) }
                    path.addCurve(to: point(end),
                                  control1: point(control1),
                                  control2: point(control2))
                }
            }
            guard !path.isEmpty else { continue }
            context.addPath(path)
            context.strokePath()

            if drawing.directed, let arrow = route.arrowhead {
                let tip = CGMutablePath()
                tip.move(to: point(arrow.tip))
                tip.addLine(to: point(arrow.left))
                tip.addLine(to: point(arrow.right))
                tip.closeSubpath()
                context.addPath(tip)
                context.fillPath()
            }
        }
    }

    private static func drawNodes(_ drawing: DOTPreviewDrawing,
                                  in context: CGContext) {
        let fill = CGColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 0.12)
        let stroke = CGColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 0.55)
        let textColor = CGColor(gray: 0.1, alpha: 1)
        let font = systemFont(size: 13)
        context.setLineWidth(1)

        for node in drawing.nodes {
            let rect = CGRect(x: node.center.x - node.size.width / 2,
                              y: node.center.y - node.size.height / 2,
                              width: node.size.width,
                              height: node.size.height)
            let rounded = CGPath(roundedRect: rect,
                                 cornerWidth: 7,
                                 cornerHeight: 7,
                                 transform: nil)
            context.addPath(rounded)
            context.setFillColor(fill)
            context.fillPath()
            context.addPath(rounded)
            context.setStrokeColor(stroke)
            context.strokePath()

            let lines = node.source.label
                .prefix(160)
                .split(separator: "\n", omittingEmptySubsequences: false)
                .prefix(3)
                .map(String.init)
            let lineHeight: CGFloat = 17
            let firstY = node.center.y - CGFloat(lines.count - 1) * lineHeight / 2
            for (index, line) in lines.enumerated() where !line.isEmpty {
                drawText(line,
                         centeredAt: CGPoint(x: node.center.x,
                                             y: firstY + CGFloat(index) * lineHeight),
                         font: font,
                         color: textColor,
                         in: context)
            }
        }
    }

    private static func drawEdgeLabels(_ drawing: DOTPreviewDrawing,
                                       in context: CGContext) {
        let fill = CGColor(gray: 0.5, alpha: 0.12)
        let stroke = CGColor(gray: 0.5, alpha: 0.3)
        let textColor = CGColor(gray: 0.1, alpha: 1)
        let font = systemFont(size: 11)
        context.setLineWidth(1)

        for route in drawing.routes {
            guard let label = drawing.edgeLabels[route.id],
                  let center = route.labelPosition
            else { continue }
            let width = DOTPreviewLayout.measuredTextWidth(label, size: 11) + 10
            let rect = CGRect(x: CGFloat(center.x) - width / 2,
                              y: CGFloat(center.y) - 11,
                              width: width,
                              height: 22)
            let rounded = CGPath(roundedRect: rect,
                                 cornerWidth: 4,
                                 cornerHeight: 4,
                                 transform: nil)
            context.addPath(rounded)
            context.setFillColor(fill)
            context.fillPath()
            context.addPath(rounded)
            context.setStrokeColor(stroke)
            context.strokePath()

            drawText(label,
                     centeredAt: CGPoint(x: CGFloat(center.x),
                                         y: CGFloat(center.y)),
                     font: font,
                     color: textColor,
                     in: context)
        }
    }

    // MARK: Text and geometry

    private static func drawText(_ text: String,
                                 centeredAt center: CGPoint,
                                 font: CTFont,
                                 color: CGColor,
                                 in context: CGContext) {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(
            line, &ascent, &descent, &leading))
        // The drawing space has y growing downward. The local flip makes the
        // glyphs upright while keeping the baseline at the measured center.
        let baseline = center.y + (ascent - descent) / 2

        context.saveGState()
        context.translateBy(x: center.x - width / 2, y: baseline)
        context.scaleBy(x: 1, y: -1)
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private static func systemFont(size: CGFloat) -> CTFont {
        CTFontCreateUIFontForLanguage(.system, size, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
    }

    private static func point(_ value: FfiPoint) -> CGPoint {
        CGPoint(x: CGFloat(value.x), y: CGFloat(value.y))
    }
}

public enum DOTPDFError: LocalizedError {
    case emptyGraph
    case invalidPage
    case pdfCompositionFailed

    public var errorDescription: String? {
        switch self {
        case .emptyGraph:
            return "This graph has no nodes to export."
        case .invalidPage:
            return "The selected page size leaves no room for the graph."
        case .pdfCompositionFailed:
            return "The graph could not be written as a PDF."
        }
    }
}
