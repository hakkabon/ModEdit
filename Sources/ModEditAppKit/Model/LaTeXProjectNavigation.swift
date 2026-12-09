import ModEditCore
import Foundation
import LaTeXLanguage

/// Host adapter. The language kit owns include syntax and binding policy.
enum LaTeXProjectNavigation {
    typealias Target = LaTeXProjectSession.Target

    static func definition(root: URL, source: String, offset: Int,
                           overlays: [URL: String]) async throws -> Target? {
        let root = root.standardizedFileURL.resolvingSymlinksInPath()
        let result = try await LaTeXProjectSession().analyze(root: root, source: source, overlays: overlays) {
            try? String(contentsOf: $0, encoding: .utf8)
        }
        return result.definition(in: root, at: offset)
    }
}
