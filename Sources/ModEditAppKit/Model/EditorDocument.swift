import ModEditCore

/// Desktop policy supplies its format catalogue to the shared atomic document.
/// Windowing, native undo and disk-write completion remain in ModEditDocument.
typealias EditorDocument = EditorTextDocument<any DocumentFormat, FormatRegistry>

extension EditorTextDocument where Format == any DocumentFormat, Catalog == FormatRegistry {
    convenience init(registry: FormatRegistry = .standard) {
        self.init(registry: registry, format: registry.fallback)
    }
}
