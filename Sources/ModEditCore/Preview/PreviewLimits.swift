import Foundation

/// Size policy shared by the live preview and preview export.
///
/// The cap keeps a debounced preview (or an explicit Export command) from
/// copying and rendering a multi-megabyte document on the main actor. It is a
/// UTF-16 length, matching `NSTextStorage`.
public enum PreviewLimits {
    public static let maximumSourceLength = 5 * 1_024 * 1_024
}

/// Interactive DOT budgets belong to the editor, not the reusable renderer.
public enum DOTPreviewLimits {
    public static let maximumSourceLength = 65_536
    public static let maximumNodes = 200
    public static let maximumEdges = 400
}
