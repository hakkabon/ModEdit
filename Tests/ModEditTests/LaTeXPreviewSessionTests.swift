import Foundation
import LaTeXLanguage
import LaTeXRendering
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

struct LaTeXPreviewSessionTests {
    // MARK: SourceDiff

    private func apply(_ diff: SourceDiff, to old: String, replacement: String) -> String {
        (old as NSString).replacingCharacters(
            in: NSRange(location: diff.range.lowerBound, length: diff.range.count),
            with: replacement)
    }

    @Test func equalStringsHaveNoDiff() {
        #expect(SourceDiff.between("same", "same") == nil)
        #expect(SourceDiff.between("", "") == nil)
    }

    @Test func typingProducesTheTypedEdit() {
        #expect(SourceDiff.between("abcdef", "abcXdef") == SourceDiff(range: 3..<3, replacementLength: 1))
        #expect(SourceDiff.between("abcXdef", "abcdef") == SourceDiff(range: 3..<4, replacementLength: 0))
        #expect(SourceDiff.between("abcdef", "abZdef") == SourceDiff(range: 2..<3, replacementLength: 1))
        #expect(SourceDiff.between("", "abc") == SourceDiff(range: 0..<0, replacementLength: 3))
        #expect(SourceDiff.between("abc", "") == SourceDiff(range: 0..<3, replacementLength: 0))
    }

    @Test func repeatedCharactersDoNotOverlapPrefixAndSuffix() {
        // "aa" -> "aaa": prefix and suffix would both claim the same units.
        let diff = SourceDiff.between("aa", "aaa")
        #expect(diff?.range.count == 0)
        #expect(diff?.replacementLength == 1)
    }

    @Test func diffNeverSplitsASurrogatePair() {
        // 😀 and 😁 share the lead surrogate (D83D) and differ in the trail.
        let diff = try! #require(SourceDiff.between("a😀b", "a😁b"))
        #expect(diff.range == 1..<3)
        #expect(diff.replacementLength == 2)
    }

    @Test func diffAppliedToTheOldTextGivesTheNewText() {
        let samples = ["", "a", "ab", "aXb", "😀", "a😀b😀", "line\nline\n", "\\textbf{x}", "$x$ $y$"]
        for old in samples {
            for new in samples {
                guard let diff = SourceDiff.between(old, new) else { #expect(old == new); continue }
                let newNS = new as NSString
                let replacement = newNS.substring(with: NSRange(location: diff.range.lowerBound,
                                                                length: diff.replacementLength))
                #expect(apply(diff, to: old, replacement: replacement) == new,
                        "\(old.debugDescription) -> \(new.debugDescription)")
            }
        }
    }

    // MARK: Session

    private func signature(_ syntax: LaTeXSyntax) -> [String] {
        syntax.nodes.map { "\($0.kind)|\($0.range)|\($0.display)" }
            + syntax.repairs.map { "repair \($0)" }
    }

    @Test func aSessionMatchesAFreshParseAcrossSnapshots() async throws {
        let session = LaTeXPreviewSession()
        var source = "\\section{Intro}\nSome \\textbf{bold} text with $x^2$.\n"
        let steps = [
            { (s: String) in s + "More \\emph{text}.\n" },
            { (s: String) in s.replacingOccurrences(of: "bold", with: "bolder") },
            { (s: String) in s.replacingOccurrences(of: "$x^2$", with: "$x^{2") },
            { (s: String) in s + "}$ and \\begin{align}a\\end{align}\n" },
            { (s: String) in String(s.dropFirst(5)) },
            { (s: String) in s },
            { (s: String) in "" },
            { (s: String) in "fresh start \\(y\\)\n" },
        ]
        for step in steps {
            source = step(source)
            let syntax = try await session.syntax(for: source)
            var fresh = try LaTeXParser()
            #expect(signature(syntax) == signature(fresh.parse(source)), "\(source.debugDescription)")
        }
    }
}

@Test func latexPreviewHostsSharedConversionAcrossEdits() async throws {
    let renderer = LaTeXPreviewRenderer()
    for source in [#"😀 \textbf{bold} $x^{2"#, #"😀 \textbf{bold} $x^{2}$"#, ""] {
        let html = try await renderer.renderHTML(from: source)
        #expect(html == PreviewPage.wrap(body: LaTeXHTML.render(source)))
        #expect(html.contains(PreviewPage.contentSecurityPolicy))
    }
}
