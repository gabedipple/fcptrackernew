import SwiftUI
import AppKit
import CoreText

// MARK: - Appearance (System / Light / Dark)

/// Which look the app uses. "System" follows the Mac's Light/Dark setting.
enum Appearance: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }

    static let storageKey = "appearance"

    static var saved: Appearance {
        Appearance(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .system
    }

    /// Applies the look to every window, the menu bar popover included.
    @MainActor
    static func apply(_ appearance: Appearance = saved) {
        switch appearance {
        case .system: NSApplication.shared.appearance = nil
        case .light: NSApplication.shared.appearance = NSAppearance(named: .aqua)
        case .dark: NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// System / Light / Dark switch, used in the Reports sidebar and Settings.
struct AppearancePicker: View {
    @AppStorage(Appearance.storageKey) private var appearance: Appearance = .system

    var body: some View {
        Picker("Appearance", selection: $appearance) {
            ForEach(Appearance.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .onChange(of: appearance) { Appearance.apply($0) }
    }
}

// MARK: - Colours

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}

extension Color {
    /// A colour that switches between its dark ("Violet Night") and light
    /// ("Daylight") value with the window's appearance.
    static func themed(dark: UInt32, light: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

/// Night Edit colours: Violet Night in dark mode, Daylight in light mode.
enum Theme {
    static let window = Color.themed(dark: 0x14161B, light: 0xFFFFFF)
    static let sidebar = Color.themed(dark: 0x101216, light: 0xF4F5F8)
    static let popover = Color.themed(dark: 0x1A1C22, light: 0xFFFFFF)
    static let card = Color.themed(dark: 0x1A1C22, light: 0xF7F8FA)
    static let cardBorder = Color.themed(dark: 0x262A33, light: 0xE3E6EC)
    static let raised = Color.themed(dark: 0x22252D, light: 0xEEF0F4)
    static let line = Color.themed(dark: 0x2A2E37, light: 0xE3E6EC)
    static let grid = Color.themed(dark: 0x2C3039, light: 0xDDE0E7)

    static let text = Color.themed(dark: 0xECEEF3, light: 0x15171C)
    static let text2 = Color.themed(dark: 0xC5CAD3, light: 0x3A3F4B)
    static let muted = Color.themed(dark: 0x9BA1AE, light: 0x5D6472)
    static let faint = Color.themed(dark: 0x8A90A0, light: 0x646B78)

    static let accent = Color.themed(dark: 0x8B7CFF, light: 0x6A55F5)
    static let onAccent = Color.themed(dark: 0x0E0F13, light: 0xFFFFFF)
    static let money = Color.themed(dark: 0x3DF5A2, light: 0x0B8A5F)
    static let live = Color.themed(dark: 0x3DF5A2, light: 0x12A87A)
    static let warning = Color.themed(dark: 0xFFC857, light: 0xB07D00)
    static let danger = Color.themed(dark: 0xFF7A59, light: 0xC93A22)

    /// Colours handed out to events (and clients) by name.
    static let eventPalette: [Color] = [
        .themed(dark: 0xFF7A59, light: 0xF0603F),   // coral
        .themed(dark: 0x4FC3F7, light: 0x1E8FE0),   // sky
        .themed(dark: 0xC38BFF, light: 0x9B5CF5),   // lilac
        .themed(dark: 0xFFC857, light: 0xE8A400),   // amber
        .themed(dark: 0x3DF5A2, light: 0x12A87A),   // mint
        .themed(dark: 0xFF8FB1, light: 0xE0457B),   // pink
        .themed(dark: 0x7BE0D6, light: 0x0F9E94),   // teal
        .themed(dark: 0xB8C2FF, light: 0x4F63D9),   // periwinkle
    ]

    /// A steady colour per name, so an event keeps its colour everywhere.
    static func eventColor(_ name: String) -> Color {
        let h = name.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return eventPalette[Int(h % UInt32(eventPalette.count))]
    }

    static let unclassified = Color.themed(dark: 0x8E96A8, light: 0x8A90A0)
}

// MARK: - Fonts (DM Sans for text, Outfit for numbers)

enum AppFont {
    /// Registers the fonts copied into the app's Resources/Fonts by build-app.sh.
    /// Without them (e.g. `swift run`), SwiftUI falls back to the system font.
    static func registerBundled() {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return }
        for url in files where ["ttf", "otf"].contains(url.pathExtension.lowercased()) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    /// DM Sans, for labels and body text.
    static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let name: String
        switch weight {
        case .bold, .heavy, .black: name = "DMSans-Bold"
        case .semibold: name = "DMSans-SemiBold"
        case .medium: name = "DMSans-Medium"
        default: name = "DMSans-Regular"
        }
        return .custom(name, size: size)
    }

    /// Outfit with even-width digits, for times, money and counts.
    static func number(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        let name: String
        switch weight {
        case .bold, .heavy, .black: name = "Outfit-Bold"
        case .medium, .regular, .light, .thin, .ultraLight: name = "Outfit-Medium"
        default: name = "Outfit-SemiBold"
        }
        return Font.custom(name, size: size).monospacedDigit()
    }
}

// MARK: - Shared pieces

extension View {
    /// The rounded panel used for every section of the Reports window.
    func card(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.cardBorder))
    }
}

/// Filled violet button ("Open Reports", "Add Time…").
struct AccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppFont.text(13, .bold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.accent))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
    }
}

/// Quiet bordered button ("Export CSV", "Quit").
struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppFont.text(13, .semibold))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Rectangle())
    }
}

/// Small icon-only button for edit / clear actions.
struct IconButton: View {
    let systemName: String
    let help: String
    var tint: Color = Theme.muted
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Two-option pill switch, like the Events / Tasks toggle in the mockup.
struct PillToggle: View {
    let left: String
    let right: String
    @Binding var isRight: Bool

    var body: some View {
        HStack(spacing: 0) {
            segment(left, selected: !isRight) { isRight = false }
            segment(right, selected: isRight) { isRight = true }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.sidebar))
    }

    private func segment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(AppFont.text(12, selected ? .bold : .semibold))
                .foregroundStyle(selected ? Theme.onAccent : Theme.muted)
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Theme.accent : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Status dot that gently pulses while tracking (still when Reduce Motion is on).
struct StatusDot: View {
    let color: Color
    let pulsing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animate = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 10, height: 10)
            .background(
                Circle()
                    .fill(color.opacity(0.45))
                    .scaleEffect(animate ? 2.2 : 1)
                    .opacity(animate ? 0 : 1)
            )
            .onAppear { startIfNeeded() }
            .onChange(of: pulsing) { _ in startIfNeeded() }
    }

    private func startIfNeeded() {
        guard pulsing, !reduceMotion else { animate = false; return }
        animate = false
        withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { animate = true }
    }
}
