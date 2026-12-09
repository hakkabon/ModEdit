import CoreGraphics
import Foundation

/// Paper choices offered for preview PDF export.
///
/// Sizes are in PostScript points (72 per inch), matching WebKit's PDF
/// coordinate space. The enum is `Codable` so the choice can live in the
/// app-wide editor settings.
public enum PreviewPDFPageSize: String, CaseIterable, Codable, Identifiable, Sendable {
    case letter
    case a4
    case legal

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .letter: return "US Letter"
        case .a4: return "A4"
        case .legal: return "US Legal"
        }
    }

    public var pointSize: CGSize {
        switch self {
        case .letter: return CGSize(width: 612, height: 792)
        case .a4: return CGSize(width: 595.28, height: 841.89)
        case .legal: return CGSize(width: 612, height: 1008)
        }
    }
}

/// Printable margin presets for preview PDF export.
public enum PreviewPDFMargin: String, CaseIterable, Codable, Identifiable, Sendable {
    case none
    case narrow
    case standard
    case wide

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .narrow: return "Narrow"
        case .standard: return "Standard"
        case .wide: return "Wide"
        }
    }

    public var points: CGFloat {
        switch self {
        case .none: return 0
        case .narrow: return 36
        case .standard: return 54
        case .wide: return 72
        }
    }
}

/// Page geometry and margins for one PDF export.
public struct PreviewPDFOptions: Equatable, Sendable {
    public init(pageSize: PreviewPDFPageSize = .letter, margin: PreviewPDFMargin = .standard) { self.pageSize = pageSize; self.margin = margin }

    public var pageSize: PreviewPDFPageSize = .letter
    public var margin: PreviewPDFMargin = .standard

    public var pageRect: CGRect {
        CGRect(origin: .zero, size: pageSize.pointSize)
    }

    public var contentWidth: CGFloat {
        max(1, pageRect.width - margin.points * 2)
    }

    public var contentHeight: CGFloat {
        max(1, pageRect.height - margin.points * 2)
    }
}

/// A top-to-bottom span of the rendered web page.
///
/// `ClosedRange<CGFloat>` would carry the same values, but a named type keeps
/// the pagination API readable and makes the finite-number validation obvious.
public struct PreviewPDFContentSpan: Equatable, Sendable {
    public let top: CGFloat
    public let bottom: CGFloat

    public init(top: CGFloat, bottom: CGFloat) {
        self.top = top
        self.bottom = bottom
    }

    public var height: CGFloat { bottom - top }
    public var range: ClosedRange<CGFloat> { top...bottom }
}

/// The geometry reported by the offscreen web view before PDF capture.
public struct PreviewPDFContentMetrics: Equatable, Sendable {
    public init(height: CGFloat, spans: [PreviewPDFContentSpan]) { self.height = height; self.spans = spans }

    /// The full rendered height in CSS pixels, which WebKit maps 1:1 to points.
    public let height: CGFloat

    /// Line boxes and replaced elements that must not be split by a page break
    /// when a nearby gap exists.
    public let spans: [PreviewPDFContentSpan]
}

/// Chooses page boundaries for a continuously rendered preview.
///
/// WebKit's `createPDF` captures a page as one tall image-like PDF page. To
/// produce normal paper-sized pages without slicing through a line of text, the
/// exporter measures every text-line and replaced-element box, then moves each
/// break to the top of the first box that would cross the available content
/// height. If the crossing box is taller than a page (for example a long table
/// or image), the break stays at the regular interval and the box is split.
public enum PreviewPDFPagination {
    /// A page that is almost entirely blank is worse than splitting a line;
    /// only move a break backwards when it preserves most of the page.
    private static let minimumFillRatio: CGFloat = 0.2

    public static func pageRanges(contentHeight: CGFloat,
                           contentSpans: [PreviewPDFContentSpan],
                           pageContentHeight: CGFloat) -> [ClosedRange<CGFloat>] {
        guard contentHeight.isFinite, contentHeight > 0,
              pageContentHeight.isFinite, pageContentHeight > 0
        else { return [] }

        let limit = max(pageContentHeight, 1)
        guard contentHeight > limit + 0.5 else { return [0...contentHeight] }

        let spans: [PreviewPDFContentSpan] = contentSpans
            .filter { span in
                span.top.isFinite && span.bottom.isFinite
                    && span.bottom > span.top
            }
            .map { span in
                PreviewPDFContentSpan(top: max(0, span.top),
                                      bottom: min(contentHeight, span.bottom))
            }
            .filter { span in
                span.bottom > span.top
            }
            .sorted { first, second in
                if first.top != second.top { return first.top < second.top }
                return first.bottom < second.bottom
            }

        var ranges: [ClosedRange<CGFloat>] = []
        var start: CGFloat = 0
        while contentHeight - start > limit + 0.5 {
            let desired = start + limit
            // Only a box that begins before the desired break and ends after it
            // would be cut. A box that begins after the break is already safe.
            //
            // Spans are sorted by top, so trying them in order prefers the
            // outermost box (a table or image) over a line inside it. If that
            // box starts too near the previous break to preserve a useful part
            // of the page, a later, inner line can still supply the break.
            let minimumEnd = start + max(1, limit * minimumFillRatio)
            var end = desired
            for span in spans where span.top < desired && span.bottom > desired {
                let candidate = min(span.top, contentHeight)
                if candidate > minimumEnd {
                    end = candidate
                    break
                }
            }
            if end <= start + 0.5 {
                end = desired
            }
            ranges.append(start...end)
            start = end
        }

        if start < contentHeight - 0.5 {
            ranges.append(start...contentHeight)
        }
        return ranges
    }
}
