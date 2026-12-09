import ModEditCore
import Foundation
import IncrementalParsing
import LanguageTooling
import RenderedText

struct MarkdownEmbeddedRegionResolver: EmbeddedLanguageRegionResolver {
    func regions(in snapshot: SourceSnapshot) -> [EmbeddedLanguageRegion] {
        let aliases = ["graphviz": "dot", "bnf": "grammar", "ebnf": "grammar", "wsn": "grammar"]
        return MarkdownRenderer().islands(in: snapshot.text).compactMap { island in
            let language = aliases[island.language] ?? island.language
            guard ["json", "css", "dot", "grammar", "pl0", "latex", "yaml-metadata"].contains(language) else { return nil }
            return .init(id: "md.\(island.body.lowerBound)", languageID: language,
                         range: .init(location: island.body.lowerBound, length: island.body.count))
        }
    }
}

struct HTMLEmbeddedRegionResolver: EmbeddedLanguageRegionResolver {
    private struct Element {
        let name: String
        let type: String?
        let body: Range<Int>
    }

    func regions(in snapshot: SourceSnapshot) -> [EmbeddedLanguageRegion] {
        elements(snapshot.text as NSString).compactMap { element in
            let language: String
            switch (element.name, element.type ?? "") {
            case ("style", ""), ("style", "text/css"): language = "css"
            case ("script", "application/json"), ("script", "application/ld+json"), ("script", "importmap"): language = "json"
            case ("script", ""), ("script", "module"), ("script", "text/javascript"), ("script", "application/javascript"): language = "javascript"
            default: return nil
            }
            return .init(id: "html.\(element.body.lowerBound)", languageID: language,
                         range: .init(location: element.body.lowerBound, length: element.body.count))
        }
    }

    /// Parse raw-text elements as opening tag, opaque body and optional end tag.
    /// Quoted attributes, comments and raw text cannot introduce nested islands.
    private func elements(_ text: NSString) -> [Element] {
        var output: [Element] = []
        var i = 0
        func find(_ needle: String, from start: Int, insensitive: Bool = false) -> NSRange {
            text.range(of: needle, options: insensitive ? .caseInsensitive : .literal,
                       range: NSRange(location: start, length: text.length - start))
        }
        func unit() -> UInt16 { i < text.length ? text.character(at: i) : 0 }
        func space(_ c: UInt16) -> Bool { [9,10,12,13,32].contains(c) }
        func read(_ accepts: (UInt16) -> Bool) -> String {
            let start = i
            while i < text.length && accepts(unit()) { i += 1 }
            return text.substring(with: NSRange(location: start, length: i - start))
        }
        while i < text.length {
            let next = find("<", from: i)
            guard next.location != NSNotFound else { break }
            i = next.location + 1
            if i + 3 <= text.length && text.substring(with: NSRange(location: i, length: 3)) == "!--" {
                let close = find("-->", from: i + 3)
                i = close.location == NSNotFound ? text.length : NSMaxRange(close)
                continue
            }
            guard (65...90).contains(unit()) || (97...122).contains(unit()) else { continue }
            let tag = read { !space($0) && $0 != 47 && $0 != 62 }.lowercased()
            var type: String?
            while i < text.length && unit() != 62 {
                if space(unit()) || unit() == 47 { i += 1; continue }
                let attribute = read { !space($0) && ![47,61,62].contains($0) }.lowercased()
                _ = read(space)
                var value = ""
                if unit() == 61 {
                    i += 1
                    _ = read(space)
                    let quote = unit()
                    if quote == 34 || quote == 39 {
                        i += 1
                        value = read { $0 != quote }
                        if i < text.length { i += 1 }
                    } else { value = read { !space($0) && $0 != 62 } }
                }
                if attribute == "type" && type == nil { type = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            }
            guard i < text.length else { break }
            i += 1
            guard ["style","script","textarea","title","xmp","iframe","noembed","noframes"].contains(tag) else { continue }
            let start = i
            var end = text.length
            while i < text.length {
                let close = find("</" + tag, from: i, insensitive: true)
                guard close.location != NSNotFound else { i = text.length; break }
                i = NSMaxRange(close)
                if space(unit()) || unit() == 62 || unit() == 47 {
                    end = close.location
                    let delimiter = find(">", from: i)
                    i = delimiter.location == NSNotFound ? text.length : NSMaxRange(delimiter)
                    break
                }
            }
            output.append(.init(name: tag, type: type, body: start..<end))
        }
        return output
    }
}

/// One tracker per document. Reserve matches for unchanged bodies first, then
/// retain an identity across a body edit when its opening boundary survives.
final class IslandIdentityTracker: EmbeddedLanguageRegionResolver, @unchecked Sendable {
    private let lock = NSLock()
    private let host: String
    private let resolver: any EmbeddedLanguageRegionResolver
    private var previous: [EmbeddedLanguageRegion] = []
    private var oldText = "" as NSString
    private var counters: [String: Int] = [:]

    init(host: String, resolver: any EmbeddedLanguageRegionResolver) {
        self.host = host
        self.resolver = resolver
    }

    func regions(in snapshot: SourceSnapshot) -> [EmbeddedLanguageRegion] {
        lock.lock()
        defer { lock.unlock() }
        let text = snapshot.text as NSString
        let candidates = resolver.regions(in: snapshot)
        var prefix = 0, suffix = 0
        while prefix < min(oldText.length, text.length) && oldText.character(at: prefix) == text.character(at: prefix) { prefix += 1 }
        while suffix < min(oldText.length, text.length) - prefix &&
                oldText.character(at: oldText.length - suffix - 1) == text.character(at: text.length - suffix - 1) { suffix += 1 }
        var ids: [Int: String] = [:]
        let byStart = Dictionary(grouping: candidates.indices, by: { candidates[$0].range.location })
        func match(_ old: EmbeddedLanguageRegion, at offset: Int) {
            if let i = byStart[offset]?.first(where: { ids[$0] == nil && candidates[$0].languageID == old.languageID }) {
                ids[i] = old.id
            }
        }
        for old in previous {
            if old.range.upperBound <= prefix { match(old, at: old.range.location) }
            else if old.range.location >= oldText.length - suffix {
                match(old, at: old.range.location + text.length - oldText.length)
            }
        }
        // A repeated opening tag or fence can extend the common prefix into a
        // newly inserted sibling. Resolve remaining unique bodies before edits.
        struct Body: Hashable {
            let language: String
            let bytes: Data
        }
        func body(_ region: EmbeddedLanguageRegion, in source: NSString) -> Body {
            let content = source.substring(with: NSRange(location: region.range.location, length: region.range.length))
            return .init(language: region.languageID, bytes: Data(content.utf8))
        }
        let assigned = Set(ids.values)
        let oldBodies = Dictionary(grouping: previous.filter { !assigned.contains($0.id) }) { body($0, in: oldText) }
        let newBodies = Dictionary(grouping: candidates.indices.filter { ids[$0] == nil }) { body(candidates[$0], in: text) }
        for (key, matches) in newBodies where matches.count == 1 {
            if let originals = oldBodies[key], originals.count == 1 { ids[matches[0]] = originals[0].id }
        }
        let reserved = Set(ids.values)
        for old in previous where !reserved.contains(old.id) && old.range.location <= prefix {
            match(old, at: old.range.location)
        }
        previous = candidates.enumerated().map { i, candidate in
            let language = candidate.languageID
            let id: String
            if let retained = ids[i] { id = retained }
            else {
                id = "\(host).\(language).\(counters[language, default: 0])"
                counters[language, default: 0] += 1
            }
            return .init(id: id, languageID: language, range: candidate.range)
        }
        oldText = text
        return previous
    }
}
