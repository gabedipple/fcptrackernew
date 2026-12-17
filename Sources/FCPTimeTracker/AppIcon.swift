import AppKit
import SwiftUI

/// The clapperboard clock icons bundled in Contents/Resources.
enum AppIcon {
    /// Menu bar glyph, drawn as a template so macOS tints it for the menu bar.
    static let menuBarGlyph: NSImage? = {
        guard let image = Bundle.main.image(forResource: "MenuBarGlyph") else { return nil }
        image.isTemplate = true
        image.size = NSSize(width: 18, height: 18)
        return image
    }()

    private static var observation: NSKeyValueObservation?

    /// Finder shows the light icon from AppIcon.icns. While the app runs,
    /// its own windows and alerts use the light or dark icon to match the
    /// current appearance.
    static func followAppearance() {
        let app = NSApplication.shared
        update(for: app.effectiveAppearance)
        observation = app.observe(\.effectiveAppearance, options: [.new]) { app, _ in
            DispatchQueue.main.async { update(for: app.effectiveAppearance) }
        }
    }

    private static func update(for appearance: NSAppearance) {
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let name = dark ? "AppIcon-dark" : "AppIcon-light"
        if let url = Bundle.main.url(forResource: name, withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            NSApplication.shared.applicationIconImage = image
        }
    }
}

/// The menu bar glyph, or the system clock symbol if the image is missing
/// (for example when run with `swift run` outside the app bundle).
struct MenuBarGlyph: View {
    var body: some View {
        if let image = AppIcon.menuBarGlyph {
            Image(nsImage: image)
        } else {
            Image(systemName: "clock")
        }
    }
}
