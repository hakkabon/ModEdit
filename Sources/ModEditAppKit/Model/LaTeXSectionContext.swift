import ModEditCore
import Foundation

/// The section nodes already come from the language projection. Build their
/// enclosing path without scanning source or maintaining a second parser.
enum LaTeXSectionContext {
    static func path(in sections: [LaTeXSection], at offset: Int) -> [LaTeXSection] {
        var ancestors: [LaTeXSection] = []
        for section in sections {
            guard section.range.lowerBound <= offset else { break }
            while let last = ancestors.last, last.level >= section.level {
                ancestors.removeLast()
            }
            ancestors.append(section)
        }
        return ancestors
    }
}
