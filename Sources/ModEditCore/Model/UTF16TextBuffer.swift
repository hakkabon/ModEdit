import Foundation

/// Balanced UTF-16 rope for the document model. Leaves own bounded chunks;
/// edits copy only split leaves and tree paths, never the untouched suffix.
/// Immutable nodes keep rebalancing and metadata updates local and auditable.
/// EditorDocument owns synchronization; TextKit retains its separate storage.
public struct UTF16TextBuffer: Sendable {
    private static let chunkSize = 4096
    private final class Node: Sendable {
        let units: [UInt16]?
        let breakEnds: [Int]
        let left: Node?
        let right: Node?
        let length: Int
        let height: Int
        let breaks: Int
        let isASCII: Bool
        let startsLF: Bool
        let endsCR: Bool

        init(_ units: [UInt16]) {
            self.units = units
            left = nil
            right = nil
            length = units.count
            height = 1
            startsLF = units.first == 10
            endsCR = units.last == 13
            var ends: [Int] = []
            var index = 0
            var ascii = true
            while index < units.count {
                if units[index] > 127 { ascii = false }
                if units[index] == 13 {
                    if index + 1 < units.count && units[index + 1] == 10 { index += 1 }
                    ends.append(index + 1)
                } else if units[index] == 10 { ends.append(index + 1) }
                index += 1
            }
            isASCII = ascii
            breakEnds = ends
            breaks = ends.count
        }
        init(_ left: Node, _ right: Node) {
            units = nil
            breakEnds = []
            self.left = left
            self.right = right
            length = left.length + right.length
            height = max(left.height, right.height) + 1
            isASCII = left.isASCII && right.isASCII
            startsLF = left.startsLF
            endsCR = right.endsCR
            breaks = left.breaks + right.breaks - (left.endsCR && right.startsLF ? 1 : 0)
        }
    }
    private var root: Node?
    public init(_ source: String = "") { root = Self.build(Self.units(from: source)) }
    public var length: Int { root?.length ?? 0 }
    public var lineCount: Int { (root?.breaks ?? 0) + 1 }

    public mutating func replace(in range: NSRange, with text: String) {
        precondition(range.location >= 0 && range.length >= 0 && range.location <= length && range.length <= length - range.location)
        let (before, tail) = Self.split(root, at: range.location)
        let (_, after) = Self.split(tail, at: range.length)
        root = Self.join(Self.join(before, Self.build(Self.units(from: text))), after)
    }

    /// Materialize only the requested source window. Callers that still require
    /// String snapshots pay O(n) explicitly; ordinary mutation does not do so.
    public func string(in range: NSRange? = nil) -> String {
        let range = range ?? NSRange(location: 0, length: length)
        precondition(range.location >= 0 && range.length >= 0 && range.location <= length && range.length <= length - range.location)
        guard range.length > 0 else { return "" }
        if root?.isASCII == true {
            // ASCII has identical UTF-8 and UTF-16 offsets. Fill the final String
            // directly, avoiding both a whole-file UTF-16 temporary and decoding.
            return String(unsafeUninitializedCapacity: range.length) { bytes in
                Self.copyASCII(root, offset: 0, range: range.location..<NSMaxRange(range),
                               into: bytes.baseAddress!)
                return range.length
            }
        }
        var result: [UInt16] = []
        result.reserveCapacity(range.length)
        Self.append(root, offset: 0, range: range.location..<NSMaxRange(range), to: &result)
        // Foundation's contiguous UTF-16 conversion avoids the generic sequence
        // decoder's per-unit overhead on the supported macOS toolchain. Decode
        // once, after joining chunks, so a split surrogate pair stays intact.
        return result.withUnsafeBufferPointer { units in
            String(utf16CodeUnits: units.baseAddress!, count: units.count)
        }
    }

    public func lineStart(atLine line: Int) -> Int {
        let rank = line <= 1 ? 0 : min(line - 1, lineCount - 1)
        guard rank > 0, let root else { return 0 }
        return Self.breakEnd(root, rank: rank)
    }
    public func lineAndColumn(at requested: Int) -> (line: Int, column: Int) {
        let offset = min(max(requested, 0), length)
        guard let root else { return (1, 1) }
        var count = Self.prefixBreaks(root, length: offset)
        // A caret between CR and LF still belongs to the preceding line.
        if offset > 0 && offset < length && unit(at: offset - 1) == 13 && unit(at: offset) == 10 { count -= 1 }
        let start = count == 0 ? 0 : Self.breakEnd(root, rank: count)
        return (count + 1, offset - start + 1)
    }
    public func isLineStart(at offset: Int) -> Bool {
        guard offset >= 0 && offset <= length else { return false }
        if offset == 0 { return true }
        return unit(at: offset - 1) == 10 || (unit(at: offset - 1) == 13 && (offset == length || unit(at: offset) != 10))
    }
    private func unit(at offset: Int) -> UInt16 {
        var node = root!, index = offset
        while node.units == nil {
            if index < node.left!.length { node = node.left! }
            else {
                index -= node.left!.length
                node = node.right!
            }
        }
        return node.units![index]
    }

    private static func units(from source: String) -> [UInt16] {
        let text = source as NSString
        guard text.length > 0 else { return [] }
        // Copy directly from the platform string rather than walking UTF16View
        // one code unit at a time. This also preserves UTF-16 edit coordinates.
        return Array(unsafeUninitializedCapacity: text.length) { buffer, count in
            text.getCharacters(buffer.baseAddress!, range: NSRange(location: 0, length: text.length))
            count = text.length
        }
    }

    private static func build(_ units: [UInt16]) -> Node? {
        func subtree(_ start: Int, _ end: Int) -> Node {
            if end - start <= chunkSize { return Node(Array(units[start..<end])) }
            let middle = start + (end - start) / 2
            return Node(subtree(start, middle), subtree(middle, end))
        }
        return units.isEmpty ? nil : subtree(0, units.count)
    }
    // Join follows the taller spine; rotations preserve both subtree order
    // and aggregate counts. Adjacent small leaves are coalesced when possible.
    private static func join(_ left: Node?, _ right: Node?) -> Node? {
        guard let left else { return right }
        guard let right else { return left }
        if let a = left.units, let b = right.units, a.count + b.count <= chunkSize { return Node(a + b) }
        if left.height > right.height + 1 { return balanced(left.left!, join(left.right!, right)!) }
        if right.height > left.height + 1 { return balanced(join(left, right.left!)!, right.right!) }
        return Node(left, right)
    }
    private static func balanced(_ left: Node, _ right: Node) -> Node {
        if left.height > right.height + 1 {
            let a = left.left!, b = left.right!
            if a.height >= b.height { return Node(a, Node(b, right)) }
            return Node(Node(a, b.left!), Node(b.right!, right))
        }
        if right.height > left.height + 1 {
            let a = right.left!, b = right.right!
            if b.height >= a.height { return Node(Node(left, a), b) }
            return Node(Node(left, a.left!), Node(a.right!, b))
        }
        return Node(left, right)
    }
    private static func split(_ node: Node?, at offset: Int) -> (Node?, Node?) {
        guard let node else { return (nil, nil) }
        if offset == 0 { return (nil, node) }
        if offset == node.length { return (node, nil) }
        if let units = node.units { return (Node(Array(units[..<offset])), Node(Array(units[offset...]))) }
        let left = node.left!, right = node.right!
        if offset < left.length {
            let (a, b) = split(left, at: offset)
            return (a, join(b, right))
        }
        let (a, b) = split(right, at: offset - left.length)
        return (join(left, a), b)
    }
    /// Every output slot corresponds to one unit in the requested range. Leaves
    /// intersect that range without overlapping, so all slots are initialized
    /// exactly once. Only call when the root's cached ASCII predicate is true.
    private static func copyASCII(_ node: Node?, offset: Int, range: Range<Int>,
                                  into output: UnsafeMutablePointer<UInt8>) {
        guard let node, offset < range.upperBound, offset + node.length > range.lowerBound else { return }
        if let units = node.units {
            let start = max(0, range.lowerBound - offset)
            let end = min(units.count, range.upperBound - offset)
            units.withUnsafeBufferPointer { source in
                let input = source.baseAddress! + start
                let destination = output + (offset + start - range.lowerBound)
                for index in 0..<(end - start) {
                    destination[index] = UInt8(truncatingIfNeeded: input[index])
                }
            }
        } else {
            copyASCII(node.left, offset: offset, range: range, into: output)
            copyASCII(node.right, offset: offset + node.left!.length, range: range, into: output)
        }
    }

    private static func append(_ node: Node?, offset: Int, range: Range<Int>, to result: inout [UInt16]) {
        guard let node, offset < range.upperBound, offset + node.length > range.lowerBound else { return }
        if let units = node.units {
            result.append(contentsOf: units[max(0, range.lowerBound - offset)..<min(units.count, range.upperBound - offset)])
        } else {
            append(node.left, offset: offset, range: range, to: &result)
            append(node.right, offset: offset + node.left!.length, range: range, to: &result)
        }
    }
    // Prefix counts treat a trailing CR as a complete break. The public caret
    // lookup defers that break if the next unit is LF (even across leaves).
    private static func prefixBreaks(_ node: Node, length: Int) -> Int {
        if length == 0 { return 0 }
        if length >= node.length { return node.breaks }
        if let units = node.units {
            var lower = 0, upper = node.breakEnds.count
            while lower < upper {
                let middle = (lower + upper) / 2
                if node.breakEnds[middle] <= length { lower = middle + 1 } else { upper = middle }
            }
            return lower + (units[length - 1] == 13 && units[length] == 10 ? 1 : 0)
        }
        let left = node.left!, right = node.right!
        if length <= left.length { return prefixBreaks(left, length: length) }
        return left.breaks + prefixBreaks(right, length: length - left.length) - (left.endsCR && right.startsLF ? 1 : 0)
    }
    // The final CR in the left subtree and the first LF in the right subtree
    // represent one break, whose end lies one unit into the right subtree.
    private static func breakEnd(_ node: Node, rank: Int) -> Int {
        if node.units != nil { return node.breakEnds[rank - 1] }
        let left = node.left!, right = node.right!
        let joined = left.endsCR && right.startsLF
        if rank <= left.breaks {
            if joined && rank == left.breaks { return left.length + 1 }
            return breakEnd(left, rank: rank)
        }
        return left.length + breakEnd(right, rank: rank - left.breaks + (joined ? 1 : 0))
    }

    /// Structural checks for randomized tests; never called on the edit path.
    public func validateInvariants() -> Bool {
        func check(_ node: Node) -> Bool {
            if let units = node.units { return !units.isEmpty && units.count <= Self.chunkSize && node.height == 1 }
            guard let left = node.left, let right = node.right else { return false }
            return abs(left.height - right.height) <= 1 && node.height == max(left.height, right.height) + 1
                && node.isASCII == (left.isASCII && right.isASCII)
                && node.length == left.length + right.length
                && node.breaks == left.breaks + right.breaks - (left.endsCR && right.startsLF ? 1 : 0)
                && check(left) && check(right)
        }
        return root.map(check) ?? true
    }
}
