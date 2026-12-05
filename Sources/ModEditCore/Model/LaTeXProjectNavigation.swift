import Foundation
import LaTeXLanguage

/// A bounded include closure for navigation. Open buffers override disk text.
/// Commands come from the language kit's CST, so comments and verbatim examples
/// cannot introduce dependencies or label declarations.
struct LaTeXProjectNavigation {
    struct Command {
        let name: String
        let value: String
        let range: Range<Int>
    }
    struct Target: Equatable {
        let url: URL
        let range: Range<Int>
        let source: String
    }

    static func commands(in source: String) throws -> [Command] {
        var parser = try LaTeXParser()
        let nodes = parser.parse(source).nodes
        let text = source as NSString
        var literal: String?
        var commands: [Command] = []
        for i in nodes.indices {
            let node = nodes[i]
            switch node.kind {
            case .open(let name) where name == "env:verbatim" || name == "env:verbatim*":
                literal = name
            case .close(let name) where name == literal:
                literal = nil
            case .text where literal == nil:
                guard ["\\input", "\\include", "\\label", "\\ref"].contains(node.display) else { continue }
                var j = i + 1
                while j < nodes.count, case .text = nodes[j].kind,
                      nodes[j].display.allSatisfy(\.isWhitespace) { j += 1 }
                guard j < nodes.count, case .open("group") = nodes[j].kind else { continue }
                let start = nodes[j].range.upperBound
                j += 1
                while j < nodes.count, case .text = nodes[j].kind { j += 1 }
                guard j < nodes.count, case .close("group") = nodes[j].kind,
                      !nodes[j].range.isEmpty else { continue }
                let range = start..<nodes[j].range.lowerBound
                let value = text.substring(with: NSRange(range))
                guard !value.isEmpty, !value.contains(where: { $0.isWhitespace || "\\%#".contains($0) }) else { continue }
                commands.append(.init(name: node.display, value: value, range: range))
            default: break
            }
        }
        return commands
    }

    static func definition(root: URL, source: String, offset: Int,
                           overlays: [URL: String]) throws -> Target? {
        let root = root.standardizedFileURL.resolvingSymlinksInPath()
        var pending = [(root, source)]
        var visited = Set<URL>()
        var definitions: [String: [Target]] = [:]
        var queried: Command?
        var bytes = 0
        while let (url, text) = pending.popLast() {
            guard visited.insert(url).inserted else { continue }
            bytes += text.utf8.count
            guard visited.count <= 100, bytes <= 8 * 1024 * 1024 else { return nil }
            let commands = try commands(in: text)
            if url == root { queried = commands.first { $0.range.contains(offset) } }
            for command in commands {
                if command.name == "\\label" {
                    definitions[command.value, default: []].append(.init(url: url, range: command.range, source: text))
                } else if command.name == "\\input" || command.name == "\\include" {
                    var path = command.value
                    if (path as NSString).pathExtension.isEmpty { path += ".tex" }
                    let child = url.deletingLastPathComponent().appendingPathComponent(path)
                        .standardizedFileURL.resolvingSymlinksInPath()
                    guard child.pathExtension.lowercased() == "tex" else { continue }
                    let childText = overlays[child] ?? (try? String(contentsOf: child, encoding: .utf8))
                    guard let childText else { continue }
                    if url == root, command.range.contains(offset) {
                        return .init(url: child, range: 0..<0, source: childText)
                    }
                    pending.append((child, childText))
                }
            }
        }
        guard let queried, ["\\ref", "\\label"].contains(queried.name),
              let matches = definitions[queried.value], matches.count == 1 else { return nil }
        return matches[0]
    }
}
