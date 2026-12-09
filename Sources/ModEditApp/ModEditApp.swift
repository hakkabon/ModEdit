import AppKit
import ModEditAppKit

/// Application entry point.
///
/// The macOS shell lives in `ModEditAppKit`; the app target only starts the
/// document-based AppKit shell so that the core stays a reusable (and testable)
/// library.
@main
struct ModEditApp {
    static func main() {
        ModEditApplication.run()
    }
}
