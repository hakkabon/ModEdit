import Foundation
import LaTeXLanguage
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

    // MARK: Formula cache

    @Test func formulaCacheRemembersHitsAndFailures() {
        var cache = FormulaCache(capacity: 4)
        let key = FormulaCache.Key(tex: "x^2", display: false)
        #expect(cache.value(for: key) == nil)
        cache.insert("<math/>", for: key)
        #expect(cache.value(for: key) == .some("<math/>"))
        let bad = FormulaCache.Key(tex: "\\bad", display: true)
        cache.insert(nil, for: bad)
        // Cached as a failure: present, with no result.
        let hit = cache.value(for: bad)
        #expect(hit != nil)
        #expect(hit! == nil)
        // Display mode is part of the key.
        #expect(cache.value(for: .init(tex: "x^2", display: true)) == nil)
    }

    @Test func formulaCacheEvictsTheLeastRecentlyUsed() {
        var cache = FormulaCache(capacity: 3)
        func key(_ i: Int) -> FormulaCache.Key { .init(tex: "f\(i)", display: false) }
        for i in 0..<3 { cache.insert("h\(i)", for: key(i)) }
        _ = cache.value(for: key(0))          // 0 is now the most recent
        cache.insert("h3", for: key(3))       // evicts 1
        #expect(cache.count == 3)
        #expect(cache.value(for: key(1)) == nil)
        #expect(cache.value(for: key(0)) != nil)
        #expect(cache.value(for: key(2)) != nil)
        #expect(cache.value(for: key(3)) != nil)
    }

    @Test func formulaCacheRespectsTheByteBudget() {
        var cache = FormulaCache(capacity: 100, byteBudget: 1_000)
        for i in 0..<20 { cache.insert(String(repeating: "x", count: 100), for: .init(tex: "f\(i)", display: false)) }
        #expect(cache.count < 20)
        // An entry larger than the whole budget is not stored.
        cache.insert(String(repeating: "x", count: 5_000), for: .init(tex: "huge", display: false))
        #expect(cache.value(for: .init(tex: "huge", display: false)) == nil)
    }
}
