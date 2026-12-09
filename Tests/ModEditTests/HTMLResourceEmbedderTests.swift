import Foundation
import Testing
@testable import ModEditCore
@testable import ModEditAppKit

@Suite("HTML resource embedding")
struct HTMLResourceEmbedderTests {

    @Test func embedsLocalImagesAsDataURLs() throws {
        try withDirectory { directory in
            try writePNG(named: "pic.png", in: directory)
            let html = #"<p>Text</p><img src="pic.png" alt="alt">"#

            let embedded = HTMLResourceEmbedder(baseURL: directory)
                .embedResources(in: html)

            #expect(embedded.contains("src=\"data:image/png;base64,"))
            #expect(!embedded.contains("src=\"pic.png\""))
            #expect(embedded.contains("alt=\"alt\""))
        }
    }

    @Test func leavesMissingRemoteAndDataResourcesAlone() throws {
        try withDirectory { directory in
            let html = """
                <img src="missing.png">
                <img src="https://example.com/remote.png">
                <img src="//example.com/remote.png">
                <img src="data:image/png;base64,AAAA">
                <img src="#fragment">
                """

            let embedded = HTMLResourceEmbedder(baseURL: directory)
                .embedResources(in: html)

            #expect(embedded == html)
        }
    }

    @Test func inlinesLinkedStylesheetsAndTheirResources() throws {
        try withDirectory { directory in
            try writePNG(named: "bg.png", in: directory)
            try """
                body { background: url("bg.png"); }
                """.write(to: directory.appendingPathComponent("style.css"),
                          atomically: true, encoding: .utf8)
            let html = #"<link rel="stylesheet" href="style.css" media="screen">"#

            let embedded = HTMLResourceEmbedder(baseURL: directory)
                .embedResources(in: html)

            #expect(!embedded.contains("<link"))
            #expect(embedded.contains("<style media=\"screen\">"))
            #expect(embedded.contains("url(\"data:image/png;base64,"))
        }
    }

    @Test func inlinesSimpleCSSImports() throws {
        try withDirectory { directory in
            try writePNG(named: "bg.png", in: directory)
            try "@import \"theme.css\";".write(
                to: directory.appendingPathComponent("style.css"),
                atomically: true, encoding: .utf8)
            try "body { background: url(bg.png); }".write(
                to: directory.appendingPathComponent("theme.css"),
                atomically: true, encoding: .utf8)
            let html = #"<link rel="stylesheet" href="style.css">"#

            let embedded = HTMLResourceEmbedder(baseURL: directory)
                .embedResources(in: html)

            #expect(!embedded.contains("@import"))
            #expect(embedded.contains("url(\"data:image/png;base64,"))
        }
    }

    @Test func rewritesCSSInStyleElementsAndAttributes() throws {
        try withDirectory { directory in
            try writePNG(named: "bg.png", in: directory)
            let html = """
                <style>body { background: url(bg.png); }</style>
                <div style="background: url('bg.png')">Text</div>
                """

            let embedded = HTMLResourceEmbedder(baseURL: directory)
                .embedResources(in: html)

            #expect(embedded.components(separatedBy: "data:image/png;base64,").count == 3)
        }
    }

    @Test func removesSrcsetOnlyWhenSrcWasEmbedded() throws {
        try withDirectory { directory in
            try writePNG(named: "pic.png", in: directory)
            let embedded = HTMLResourceEmbedder(baseURL: directory).embedResources(
                in: #"<img src="pic.png" srcset="pic.png 1x, pic@2x.png 2x">"#)

            #expect(embedded.contains("src=\"data:image/png;base64,"))
            #expect(!embedded.contains("srcset="))
        }
    }

    @Test func keepsScriptsAndOtherBlockedContentUntouched() throws {
        try withDirectory { directory in
            try writePNG(named: "pic.png", in: directory)
            try "alert(1)".write(to: directory.appendingPathComponent("app.js"),
                                 atomically: true, encoding: .utf8)
            let html = #"<script src="app.js"></script><img src="pic.png">"#

            let embedded = HTMLResourceEmbedder(baseURL: directory)
                .embedResources(in: html)

            #expect(embedded.contains(#"<script src="app.js"></script>"#))
            #expect(embedded.contains("data:image/png;base64,"))
        }
    }

    @Test func respectsThePerResourceSizeBudget() throws {
        try withDirectory { directory in
            try writePNG(named: "pic.png", in: directory)
            let html = #"<img src="pic.png">"#

            let embedded = HTMLResourceEmbedder(
                baseURL: directory,
                maximumResourceBytes: 3,
                maximumTotalBytes: 100).embedResources(in: html)

            #expect(embedded == html)
        }
    }

    @Test func respectsTheTotalResourceBudget() throws {
        try withDirectory { directory in
            try writePNG(named: "one.png", in: directory)
            try writePNG(named: "two.png", in: directory)
            let html = #"<img src="one.png"><img src="two.png">"#

            let embedded = HTMLResourceEmbedder(
                baseURL: directory,
                maximumResourceBytes: 100,
                maximumTotalBytes: 4).embedResources(in: html)

            #expect(embedded.contains("src=\"data:image/png;base64,"))
            #expect(embedded.contains("src=\"two.png\""))
        }
    }

    @Test func doesNotInlineAStylesheetThatCouldCloseTheStyleElement() throws {
        try withDirectory { directory in
            try "body { content: \"</style>\"; }".write(
                to: directory.appendingPathComponent("style.css"),
                atomically: true, encoding: .utf8)
            let html = #"<link rel="stylesheet" href="style.css">"#

            let embedded = HTMLResourceEmbedder(baseURL: directory)
                .embedResources(in: html)

            #expect(embedded == html)
        }
    }

    @Test func scannerHandlesQuotedAngleBracketsAndComments() throws {
        try withDirectory { directory in
            try writePNG(named: "pic.png", in: directory)
            let html = """
                <!-- <img src="missing.png"> -->
                <img title="a > b" src="pic.png">
                """

            let embedded = HTMLResourceEmbedder(baseURL: directory)
                .embedResources(in: html)

            #expect(embedded.contains("title=\"a > b\""))
            #expect(embedded.contains("src=\"data:image/png;base64,"))
            #expect(embedded.contains("<!-- <img src=\"missing.png\"> -->"))
        }
    }

    @Test func scannerKeepsLookingAfterAStrayLessThan() throws {
        try withDirectory { directory in
            try writePNG(named: "pic.png", in: directory)
            let html = #"<p>1 < 2</p><img src="pic.png">"#

            let embedded = HTMLResourceEmbedder(baseURL: directory)
                .embedResources(in: html)

            #expect(embedded.contains("src=\"data:image/png;base64,"))
        }
    }

    @Test func scannerDoesNotTreatTitleOrTextareaContentAsMarkup() throws {
        try withDirectory { directory in
            try writePNG(named: "pic.png", in: directory)
            let html = """
                <title><img src="pic.png"></title>
                <textarea><img src="pic.png"></textarea>
                """

            let embedded = HTMLResourceEmbedder(baseURL: directory)
                .embedResources(in: html)

            #expect(embedded == html)
        }
    }

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModEditResources-\(UUID().uuidString)",
                                    isDirectory: true)
        try FileManager.default.createDirectory(at: directory,
                                                withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    private func writePNG(named name: String, in directory: URL) throws {
        try Data([0x89, 0x50, 0x4E, 0x47]).write(
            to: directory.appendingPathComponent(name))
    }
}
