import CoreGraphics
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

@Suite("Preview PDF options")
struct PreviewPDFOptionsTests {

    @Test func paperSizesAndMarginsUsePostScriptPoints() {
        #expect(PreviewPDFPageSize.letter.pointSize == CGSize(width: 612, height: 792))
        #expect(PreviewPDFPageSize.a4.pointSize.width > 595)
        #expect(PreviewPDFPageSize.a4.pointSize.height > 841)
        #expect(PreviewPDFPageSize.legal.pointSize == CGSize(width: 612, height: 1008))
        #expect(PreviewPDFMargin.none.points == 0)
        #expect(PreviewPDFMargin.narrow.points == 36)
        #expect(PreviewPDFMargin.standard.points == 54)
        #expect(PreviewPDFMargin.wide.points == 72)
    }

    @Test func contentRectInsetMatchesTheSelectedMargin() {
        let options = PreviewPDFOptions(pageSize: .a4, margin: .narrow)

        #expect(options.pageRect.width == PreviewPDFPageSize.a4.pointSize.width)
        #expect(options.pageRect.height == PreviewPDFPageSize.a4.pointSize.height)
        #expect(options.contentWidth == options.pageRect.width - 72)
        #expect(options.contentHeight == options.pageRect.height - 72)
    }

    @Test func zeroMarginsKeepTheWholePaperUsable() {
        let options = PreviewPDFOptions(pageSize: .letter, margin: .none)

        #expect(options.contentWidth == 612)
        #expect(options.contentHeight == 792)
    }
}

@Suite("Preview PDF pagination")
struct PreviewPDFPaginationTests {

    @Test func shortContentStaysOnOnePage() {
        let ranges = PreviewPDFPagination.pageRanges(
            contentHeight: 400,
            contentSpans: [PreviewPDFContentSpan(top: 0, bottom: 400)],
            pageContentHeight: 700)

        #expect(ranges == [0...400])
    }

    @Test func breaksMoveToTheTopOfACrossingLine() {
        let ranges = PreviewPDFPagination.pageRanges(
            contentHeight: 2_000,
            contentSpans: [
                PreviewPDFContentSpan(top: 0, bottom: 18),
                PreviewPDFContentSpan(top: 660, bottom: 678),
                PreviewPDFContentSpan(top: 690, bottom: 708)
            ],
            pageContentHeight: 700)

        // The second line would cross 700, so the first page ends at its top.
        #expect(ranges == [0...690, 690...1_390, 1_390...2_000])
    }

    @Test func tallReplacedElementsAreSplitAtTheRegularInterval() {
        let ranges = PreviewPDFPagination.pageRanges(
            contentHeight: 1_500,
            contentSpans: [PreviewPDFContentSpan(top: 0, bottom: 1_500)],
            pageContentHeight: 700)

        #expect(ranges == [0...700, 700...1_400, 1_400...1_500])
    }

    @Test func anOuterBoxIsPreferredWhenItStillFillsThePage() {
        let ranges = PreviewPDFPagination.pageRanges(
            contentHeight: 1_200,
            contentSpans: [
                PreviewPDFContentSpan(top: 500, bottom: 1_100),
                PreviewPDFContentSpan(top: 690, bottom: 708)
            ],
            pageContentHeight: 700)

        // Breaking at the table top avoids splitting it and still keeps most
        // of the page filled; the line inside it is not the better break.
        #expect(ranges == [0...500, 500...1_200])
    }

    @Test func anInnerLineSuppliesABreakWhenTheOuterBoxStartedTooEarly() {
        let ranges = PreviewPDFPagination.pageRanges(
            contentHeight: 2_000,
            contentSpans: [
                PreviewPDFContentSpan(top: 0, bottom: 1_200),
                PreviewPDFContentSpan(top: 690, bottom: 708)
            ],
            pageContentHeight: 700)

        // The container began at the top of the page, so breaking there would
        // leave an almost empty page. The line at 690 is the safe break.
        #expect(ranges == [0...690, 690...1_390, 1_390...2_000])
    }

    @Test func breaksInAGapStayAtTheRegularInterval() {
        let ranges = PreviewPDFPagination.pageRanges(
            contentHeight: 1_600,
            contentSpans: [
                PreviewPDFContentSpan(top: 0, bottom: 650),
                PreviewPDFContentSpan(top: 720, bottom: 740)
            ],
            pageContentHeight: 700)

        #expect(ranges == [0...700, 700...1_400, 1_400...1_600])
    }

    @Test func invalidOrOutOfBoundsSpansAreIgnored() {
        let ranges = PreviewPDFPagination.pageRanges(
            contentHeight: 1_000,
            contentSpans: [
                PreviewPDFContentSpan(top: -100, bottom: -1),
                PreviewPDFContentSpan(top: 900, bottom: 1_100),
                PreviewPDFContentSpan(top: 100, bottom: 100),
                PreviewPDFContentSpan(top: .nan, bottom: 200)
            ],
            pageContentHeight: 600)

        #expect(ranges == [0...600, 600...1_000])
    }

    @Test func rangesCoverTheContentWithoutGaps() {
        let ranges = PreviewPDFPagination.pageRanges(
            contentHeight: 3_333,
            contentSpans: [],
            pageContentHeight: 640)

        #expect(ranges.first?.lowerBound == 0)
        #expect(ranges.last?.upperBound == 3_333)
        for pair in zip(ranges, ranges.dropFirst()) {
            #expect(pair.0.upperBound == pair.1.lowerBound)
        }
    }

    @Test func nonPositiveGeometryProducesNoPages() {
        #expect(PreviewPDFPagination.pageRanges(
            contentHeight: 0,
            contentSpans: [],
            pageContentHeight: 700).isEmpty)
        #expect(PreviewPDFPagination.pageRanges(
            contentHeight: 500,
            contentSpans: [],
            pageContentHeight: 0).isEmpty)
    }
}
