import Foundation
import UniformTypeIdentifiers

/// Rewrites local preview resources into self-contained `data:` URLs for HTML
/// export.
///
/// The live preview and PDF export can resolve relative images and stylesheets
/// against the document directory. A saved HTML file has no such base URL, so
/// an exported page that merely copied the preview would lose its images as
/// soon as it left the source folder. This pass embeds local images, media,
/// fonts and linked stylesheets. Remote URLs, scripts and anything that fails
/// the size budget are left untouched, matching the preview's local-only
/// resource policy.
///
/// The pass is deliberately a small HTML/CSS scanner rather than a DOM parser.
/// It understands quoted attributes, comments, raw `<style>`/`<script>`
/// bodies, CSS `url(...)` references and simple `@import` chains. It never
/// evaluates document content.
public struct HTMLResourceEmbedder: Sendable {
    public init(baseURL: URL?, maximumResourceBytes: Int = Self.defaultMaximumResourceBytes, maximumTotalBytes: Int = Self.defaultMaximumTotalBytes) {
        self.baseURL = baseURL; self.maximumResourceBytes = maximumResourceBytes; self.maximumTotalBytes = maximumTotalBytes
    }

    public static let defaultMaximumResourceBytes = 8 * 1_024 * 1_024
    public static let defaultMaximumTotalBytes = 24 * 1_024 * 1_024

    public let baseURL: URL?
    public var maximumResourceBytes = HTMLResourceEmbedder.defaultMaximumResourceBytes
    public var maximumTotalBytes = HTMLResourceEmbedder.defaultMaximumTotalBytes

    public func embedResources(in html: String) -> String {
        guard let baseURL else { return html }
        var budget = Budget(remaining: maximumTotalBytes)
        return Self.rewrite(html,
                            baseURL: baseURL,
                            budget: &budget,
                            maximumResourceBytes: maximumResourceBytes)
    }

    // MARK: HTML

    private struct Edit {
        let range: Range<String.Index>
        let replacement: String
    }

    private static func rewrite(_ html: String,
                                baseURL: URL,
                                budget: inout Budget,
                                maximumResourceBytes: Int) -> String {
        var edits: [Edit] = []
        for tag in HTMLTagScanner.tags(in: html) where !tag.isClosing {
            if tag.name == "link" {
                if let edit = linkedStylesheetEdit(for: tag,
                                                   baseURL: baseURL,
                                                   budget: &budget,
                                                   maximumResourceBytes: maximumResourceBytes) {
                    edits.append(edit)
                }
                continue
            }

            if tag.name == "style", let contentRange = tag.contentRange {
                let css = String(html[contentRange])
                let embedded = embedCSS(css,
                                        baseURL: baseURL,
                                        budget: &budget,
                                        maximumResourceBytes: maximumResourceBytes,
                                        depth: 0)
                if embedded != css {
                    edits.append(Edit(range: contentRange, replacement: embedded))
                }
                continue
            }

            // Scripts are blocked by the preview policy, so there is no reason
            // to pull their sources into an export.
            if tag.name == "script" { continue }

            var embeddedSource = false
            for attribute in tag.attributes {
                if attribute.name == "style",
                   let value = attribute.value,
                   let valueRange = attribute.valueRange,
                   attribute.quote != nil {
                    let embedded = embedCSS(value,
                                            baseURL: baseURL,
                                            budget: &budget,
                                            maximumResourceBytes: maximumResourceBytes,
                                            depth: 0)
                    if embedded != value {
                        edits.append(Edit(range: valueRange,
                                          replacement: HTMLEscaping.escape(embedded)))
                    }
                    continue
                }

                guard isResourceAttribute(tag: tag.name, attribute: attribute.name),
                      let value = attribute.value,
                      let resource = resolve(value, relativeTo: baseURL),
                      let mime = mimeType(for: resource),
                      allows(mime: mime, tag: tag.name, attribute: attribute.name),
                      let data = readData(resource,
                                          budget: &budget,
                                          maximumResourceBytes: maximumResourceBytes)
                else { continue }

                let dataURL = "data:\(mime);base64,\(data.base64EncodedString())"
                edits.append(Edit(
                    range: attribute.range,
                    replacement: "\(attribute.name)=\"\(dataURL)\""))
                if attribute.name == "src" { embeddedSource = true }
            }

            // A srcset can still point at the source folder after src has been
            // embedded. Remove it so the browser consistently uses the
            // self-contained source.
            if embeddedSource,
               let srcset = tag.attributes.first(where: { $0.name == "srcset" }) {
                edits.append(Edit(range: srcset.range, replacement: ""))
            }
        }

        guard !edits.isEmpty else { return html }
        var result = html
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            result.replaceSubrange(edit.range, with: edit.replacement)
        }
        return result
    }

    private static func linkedStylesheetEdit(for tag: HTMLTag,
                                             baseURL: URL,
                                             budget: inout Budget,
                                             maximumResourceBytes: Int) -> Edit? {
        guard let rel = tag.value(of: "rel"),
              rel.split(whereSeparator: \.isWhitespace)
                  .contains(where: { $0.lowercased() == "stylesheet" }),
              let href = tag.value(of: "href"),
              let resource = resolve(href, relativeTo: baseURL),
              let css = readText(resource,
                                 budget: &budget,
                                 maximumResourceBytes: maximumResourceBytes),
              !css.localizedCaseInsensitiveContains("</style")
        else { return nil }

        let embedded = embedCSS(css,
                                baseURL: resource.deletingLastPathComponent(),
                                budget: &budget,
                                maximumResourceBytes: maximumResourceBytes,
                                depth: 0)
        var attributes = ""
        if let media = tag.value(of: "media"), !media.isEmpty {
            attributes = " media=\"\(HTMLEscaping.escape(media))\""
        }
        return Edit(range: tag.range,
                    replacement: "<style\(attributes)>\n\(embedded)\n</style>")
    }

    private static func isResourceAttribute(tag: String, attribute: String) -> Bool {
        switch tag {
        case "img", "source", "track", "input":
            return attribute == "src"
        case "video", "audio":
            return attribute == "src" || attribute == "poster"
        case "image":
            return attribute == "href" || attribute == "xlink:href"
        default:
            return false
        }
    }

    private static func allows(mime: String,
                               tag: String,
                               attribute: String) -> Bool {
        if attribute == "poster" || tag == "img" || tag == "image" {
            return mime.hasPrefix("image/")
        }
        if tag == "track" {
            return mime == "text/vtt" || mime == "application/ttml+xml"
        }
        return isEmbeddableMIME(mime)
    }

    private static func isEmbeddableMIME(_ mime: String) -> Bool {
        mime.hasPrefix("image/")
            || mime.hasPrefix("audio/")
            || mime.hasPrefix("video/")
            || mime.hasPrefix("font/")
            || mime == "text/vtt"
            || mime == "application/font-woff"
            || mime == "application/vnd.ms-fontobject"
    }

    // MARK: CSS

    private static func embedCSS(_ css: String,
                                 baseURL: URL,
                                 budget: inout Budget,
                                 maximumResourceBytes: Int,
                                 depth: Int) -> String {
        guard depth < 4 else { return css }

        var result = inlineImports(css,
                                   baseURL: baseURL,
                                   budget: &budget,
                                   maximumResourceBytes: maximumResourceBytes,
                                   depth: depth)
        result = embedCSSURLs(result,
                              baseURL: baseURL,
                              budget: &budget,
                              maximumResourceBytes: maximumResourceBytes)
        return result
    }

    private static func inlineImports(_ css: String,
                                      baseURL: URL,
                                      budget: inout Budget,
                                      maximumResourceBytes: Int,
                                      depth: Int) -> String {
        let pattern = #"@import\s+(?:url\(\s*)?(?:"([^"]+)"|'([^']+)'|([^'")\s;]+))\s*\)?\s*;"#
        guard let expression = try? NSRegularExpression(
            pattern: pattern, options: [.caseInsensitive])
        else { return css }

        let matches = expression.matches(
            in: css, range: NSRange(css.startIndex..., in: css))
        guard !matches.isEmpty else { return css }

        var result = css
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result),
                  let raw = firstCapture(in: match, of: result)
            else { continue }
            guard let resource = resolve(raw, relativeTo: baseURL),
                  let imported = readText(resource,
                                          budget: &budget,
                                          maximumResourceBytes: maximumResourceBytes)
            else { continue }
            let embedded = embedCSS(imported,
                                    baseURL: resource.deletingLastPathComponent(),
                                    budget: &budget,
                                    maximumResourceBytes: maximumResourceBytes,
                                    depth: depth + 1)
            result.replaceSubrange(fullRange, with: embedded)
        }
        return result
    }

    private static func embedCSSURLs(_ css: String,
                                     baseURL: URL,
                                     budget: inout Budget,
                                     maximumResourceBytes: Int) -> String {
        let pattern = #"url\(\s*(['"]?)([^'")]+)\1\s*\)"#
        guard let expression = try? NSRegularExpression(
            pattern: pattern, options: [.caseInsensitive])
        else { return css }

        let matches = expression.matches(
            in: css, range: NSRange(css.startIndex..., in: css))
        guard !matches.isEmpty else { return css }

        var result = css
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result),
                  let raw = capture(match, at: 2, of: result),
                  let resource = resolve(raw, relativeTo: baseURL),
                  let mime = mimeType(for: resource),
                  isEmbeddableMIME(mime),
                  let data = readData(resource,
                                      budget: &budget,
                                      maximumResourceBytes: maximumResourceBytes)
            else { continue }
            let dataURL = "data:\(mime);base64,\(data.base64EncodedString())"
            result.replaceSubrange(fullRange, with: "url(\"\(dataURL)\")")
        }
        return result
    }

    private static func capture(_ match: NSTextCheckingResult,
                                at index: Int,
                                of string: String) -> String? {
        guard index < match.numberOfRanges,
              let range = Range(match.range(at: index), in: string)
        else { return nil }
        return String(string[range])
    }

    private static func firstCapture(in match: NSTextCheckingResult,
                                     of string: String) -> String? {
        for index in 1..<match.numberOfRanges {
            guard let range = Range(match.range(at: index), in: string) else {
                continue
            }
            return String(string[range])
        }
        return nil
    }

    // MARK: Resource loading

    private struct Budget {
        var remaining: Int
    }

    private static func resolve(_ raw: String, relativeTo base: URL) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("#"),
              !trimmed.hasPrefix("//")
        else { return nil }

        if let colon = trimmed.firstIndex(of: ":") {
            let scheme = trimmed[..<colon].lowercased()
            if scheme == "file" {
                guard let url = URL(string: trimmed), url.isFileURL,
                      url.host == nil || url.host == "" || url.host == "localhost"
                else { return nil }
                return url.standardizedFileURL
            }
            // Any other scheme is either remote or a non-file resource. A
            // relative path may contain a colon, but not a scheme-shaped one.
            if !scheme.contains("/") { return nil }
        }

        let withoutFragment = trimmed
            .split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? trimmed
        let withoutQuery = withoutFragment
            .split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? withoutFragment
        let decoded = withoutQuery.removingPercentEncoding ?? withoutQuery
        guard !decoded.isEmpty else { return nil }

        if decoded.hasPrefix("/") {
            return URL(fileURLWithPath: decoded).standardizedFileURL
        }
        return base.appendingPathComponent(decoded).standardizedFileURL
    }

    private static func mimeType(for url: URL) -> String? {
        UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
    }

    private static func readData(_ url: URL,
                                 budget: inout Budget,
                                 maximumResourceBytes: Int) -> Data? {
        guard let size = fileSize(url, maximumResourceBytes: maximumResourceBytes),
              size <= budget.remaining,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count == size
        else { return nil }
        budget.remaining -= size
        return data
    }

    private static func readText(_ url: URL,
                                 budget: inout Budget,
                                 maximumResourceBytes: Int) -> String? {
        guard let data = readData(url,
                                  budget: &budget,
                                  maximumResourceBytes: maximumResourceBytes),
              let text = String(data: data, encoding: .utf8)
        else { return nil }
        return text
    }

    private static func fileSize(_ url: URL,
                                 maximumResourceBytes: Int) -> Int? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path,
                                             isDirectory: &isDirectory),
              !isDirectory.boolValue,
              let values = try? url.resourceValues(
                forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize,
              size > 0,
              size <= maximumResourceBytes
        else { return nil }
        return size
    }
}

// MARK: - Scanner

public struct HTMLAttribute {
    public let name: String
    public let value: String?
    public let range: Range<String.Index>
    public let valueRange: Range<String.Index>?
    public let quote: Character?
}

public struct HTMLTag {
    public let name: String
    public let range: Range<String.Index>
    public let attributes: [HTMLAttribute]
    public let isClosing: Bool
    public let contentRange: Range<String.Index>?

    public func value(of name: String) -> String? {
        attributes.first { $0.name == name }?.value
    }
}

/// A small, quote-aware tag scanner for the resource pass.
///
/// It intentionally does not build a DOM. It only needs tag names, attribute
/// ranges and the raw body range of text-only elements so edits can be applied
/// to the original string without reserializing the document.
public enum HTMLTagScanner {
    /// Elements whose content the HTML parser treats as text rather than
    /// markup. Their bodies must not be scanned for resource attributes.
    private static let rawTextElements: Set<String> = [
        "script", "style", "title", "textarea", "xmp", "iframe",
        "noembed", "noframes", "plaintext"
    ]

    public static func tags(in html: String) -> [HTMLTag] {
        var tags: [HTMLTag] = []
        var index = html.startIndex

        while let open = html[index...].firstIndex(of: "<") {
            if html[open...].hasPrefix("<!--") {
                guard let end = html.range(of: "-->",
                                           range: html.index(open, offsetBy: 4)..<html.endIndex)
                else { break }
                index = end.upperBound
                continue
            }

            let afterOpen = html.index(after: open)
            guard afterOpen < html.endIndex else { break }
            if html[afterOpen] == "!" || html[afterOpen] == "?" {
                guard let end = html[afterOpen...].firstIndex(of: ">") else { break }
                index = html.index(after: end)
                continue
            }

            if html[afterOpen] == "/" {
                guard let parsed = parseClosingTag(html, open: open,
                                                   nameStart: html.index(after: afterOpen))
                else {
                    // A stray `<` in text is not a tag. Skip it and keep
                    // looking for real tags after it.
                    index = afterOpen
                    continue
                }
                tags.append(parsed.tag)
                index = parsed.end
                continue
            }

            guard let parsed = parseStartTag(html, open: open, nameStart: afterOpen) else {
                index = afterOpen
                continue
            }
            tags.append(parsed.tag)
            if let contentRange = parsed.tag.contentRange {
                // Jump to the closing tag so raw content is never scanned as
                // markup. The closing tag is parsed on the next iteration.
                index = contentRange.upperBound
            } else {
                index = parsed.end
            }
        }
        return tags
    }

    private struct Parsed {
        let tag: HTMLTag
        let end: String.Index
    }

    private static func parseClosingTag(_ html: String,
                                        open: String.Index,
                                        nameStart: String.Index) -> Parsed? {
        var cursor = nameStart
        while cursor < html.endIndex, isNameCharacter(html[cursor]) {
            cursor = html.index(after: cursor)
        }
        let name = String(html[nameStart..<cursor]).lowercased()
        guard !name.isEmpty,
              let end = html[cursor...].firstIndex(of: ">")
        else { return nil }
        let tagEnd = html.index(after: end)
        return Parsed(tag: HTMLTag(name: name,
                                   range: open..<tagEnd,
                                   attributes: [],
                                   isClosing: true,
                                   contentRange: nil),
                      end: tagEnd)
    }

    private static func parseStartTag(_ html: String,
                                      open: String.Index,
                                      nameStart: String.Index) -> Parsed? {
        var cursor = nameStart
        while cursor < html.endIndex, isNameCharacter(html[cursor]) {
            cursor = html.index(after: cursor)
        }
        let name = String(html[nameStart..<cursor]).lowercased()
        guard !name.isEmpty else { return nil }

        var attributes: [HTMLAttribute] = []
        while cursor < html.endIndex {
            skipWhitespace(html, &cursor)
            guard cursor < html.endIndex else { break }
            if html[cursor] == ">" {
                cursor = html.index(after: cursor)
                break
            }
            if html[cursor] == "/" {
                let next = html.index(after: cursor)
                if next < html.endIndex, html[next] == ">" {
                    cursor = html.index(after: next)
                    break
                }
                cursor = next
                continue
            }

            let attributeStart = cursor
            while cursor < html.endIndex,
                  !isWhitespace(html[cursor]),
                  html[cursor] != "=",
                  html[cursor] != ">",
                  html[cursor] != "/" {
                cursor = html.index(after: cursor)
            }
            let attributeName = String(html[attributeStart..<cursor]).lowercased()
            guard !attributeName.isEmpty else {
                cursor = html.index(after: cursor)
                continue
            }

            skipWhitespace(html, &cursor)
            var value: String?
            var valueRange: Range<String.Index>?
            var quote: Character?
            if cursor < html.endIndex, html[cursor] == "=" {
                cursor = html.index(after: cursor)
                skipWhitespace(html, &cursor)
                if cursor < html.endIndex,
                   html[cursor] == "\"" || html[cursor] == "'" {
                    quote = html[cursor]
                    let valueStart = html.index(after: cursor)
                    cursor = valueStart
                    while cursor < html.endIndex, html[cursor] != quote! {
                        cursor = html.index(after: cursor)
                    }
                    valueRange = valueStart..<cursor
                    value = String(html[valueStart..<cursor])
                    if cursor < html.endIndex {
                        cursor = html.index(after: cursor)
                    }
                } else {
                    let valueStart = cursor
                    while cursor < html.endIndex,
                          !isWhitespace(html[cursor]),
                          html[cursor] != ">" {
                        cursor = html.index(after: cursor)
                    }
                    valueRange = valueStart..<cursor
                    value = String(html[valueStart..<cursor])
                }
            }

            attributes.append(HTMLAttribute(
                name: attributeName,
                value: value,
                range: attributeStart..<cursor,
                valueRange: valueRange,
                quote: quote))
        }

        let tagEnd = cursor
        var contentRange: Range<String.Index>?
        if name == "plaintext" {
            contentRange = tagEnd..<html.endIndex
        } else if rawTextElements.contains(name) {
            if let closing = closingTagRange(for: name, in: html, from: tagEnd) {
                contentRange = tagEnd..<closing.lowerBound
            } else {
                contentRange = tagEnd..<html.endIndex
            }
        }

        return Parsed(tag: HTMLTag(name: name,
                                   range: open..<tagEnd,
                                   attributes: attributes,
                                   isClosing: false,
                                   contentRange: contentRange),
                      end: tagEnd)
    }

    /// Finds `</name>` only when the name is followed by a delimiter, so
    /// `</stylex>` is not mistaken for the end of a `<style>` element.
    private static func closingTagRange(for name: String,
                                        in html: String,
                                        from start: String.Index) -> Range<String.Index>? {
        var searchStart = start
        while searchStart < html.endIndex,
              let closing = html.range(of: "</\(name)",
                                       options: .caseInsensitive,
                                       range: searchStart..<html.endIndex) {
            let afterName = closing.upperBound
            if afterName >= html.endIndex {
                return nil
            }
            let delimiter = html[afterName]
            if delimiter == ">" || delimiter == "/" || isWhitespace(delimiter) {
                return closing
            }
            searchStart = afterName
        }
        return nil
    }

    private static func isNameCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
            || character == "-" || character == ":" || character == "_"
    }

    private static func isWhitespace(_ character: Character) -> Bool {
        character == " " || character == "\t"
            || character == "\n" || character == "\r"
    }

    private static func skipWhitespace(_ html: String,
                                       _ cursor: inout String.Index) {
        while cursor < html.endIndex, isWhitespace(html[cursor]) {
            cursor = html.index(after: cursor)
        }
    }
}
