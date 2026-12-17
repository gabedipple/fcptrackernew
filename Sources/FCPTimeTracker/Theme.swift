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
    /// A colour that switches between its dark (charcoal) and light (white)
    /// value with the window's appearance.
    static func themed(dark: UInt32, light: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }

    /// The same colour in light and dark.
    static func hex(_ value: UInt32) -> Color { Color(nsColor: NSColor(hex: value)) }
}

/// Soft UI on one surface: white in light mode, charcoal in dark mode.
/// Panels are pressed out of the surface (raised) or into it (sunken)
/// with a highlight and a shadow instead of borders. The accent and event
/// colours are the "colour blocks" palette, the same in both modes.
enum Theme {
    /// The one surface everything sits on.
    static let surface = Color.themed(dark: 0x1E2028, light: 0xECEEF2)
    /// Light edge of a raised panel (top left).
    static let highlight = Color.themed(dark: 0x2B2D35, light: 0xFFFFFF)
    /// Dark edge of a raised panel (bottom right).
    static let shadow = Color.themed(dark: 0x0D0E12, light: 0xBDC0C8)

    static let window = surface
    static let sidebar = surface
    static let popover = surface
    static let card = surface
    static let raised = surface
    static let line = Color.themed(dark: 0x2C2F38, light: 0xD9DCE3)
    static let grid = Color.themed(dark: 0x30333D, light: 0xD2D5DC)

    static let text = Color.themed(dark: 0xECEEF3, light: 0x22252D)
    static let text2 = Color.themed(dark: 0xC5CAD3, light: 0x3A3F4B)
    static let muted = Color.themed(dark: 0x9BA1AE, light: 0x5D6472)
    static let faint = Color.themed(dark: 0x8A90A0, light: 0x646B78)

    // Colour blocks palette
    static let blue = Color.hex(0x037CC1)
    static let orange = Color.hex(0xFB8700)
    static let pink = Color.hex(0xFB4673)
    static let red = Color.hex(0xF73710)
    static let yellow = Color.hex(0xFAC400)
    static let green = Color.hex(0x018E64)

    static let accent = blue
    static let onAccent = Color.white
    static let money = green
    static let live = green
    static let warning = yellow
    static let danger = red

    /// Colours handed out to events (and clients) by name.
    static let eventPalette: [Color] = [red, blue, pink, yellow, green, orange]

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
    /// Pressed out of the surface: a highlight top left, a shadow bottom right.
    func raisedSurface(cornerRadius: CGFloat, depth: CGFloat = 1) -> some View {
        background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Theme.surface)
                .shadow(color: Theme.highlight, radius: 7 * depth, x: -5 * depth, y: -5 * depth)
                .shadow(color: Theme.shadow, radius: 8 * depth, x: 6 * depth, y: 6 * depth)
        )
    }

    /// Pressed into the surface: shadow inside the top left, light inside the bottom right.
    func sunkenSurface(cornerRadius: CGFloat) -> some View {
        background(SunkenShape(cornerRadius: cornerRadius))
    }

    /// The raised panel used for every section of the Reports window.
    func card(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .raisedSurface(cornerRadius: 18)
    }
}

/// A rounded rectangle that looks pressed into the surface.
struct SunkenShape: View {
    let cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(Theme.surface)
            .overlay(
                shape.stroke(Theme.shadow, lineWidth: 6)
                    .blur(radius: 4)
                    .offset(x: 2, y: 2)
                    .clipShape(shape)
            )
            .overlay(
                shape.stroke(Theme.highlight, lineWidth: 6)
                    .blur(radius: 4)
                    .offset(x: -2, y: -2)
                    .clipShape(shape)
            )
    }
}

/// Filled blue button ("Open Reports", "Add Time…").
struct AccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppFont.text(13, .bold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Theme.accent)
                    .shadow(color: Theme.highlight, radius: 4, x: -3, y: -3)
                    .shadow(color: Theme.shadow, radius: 5, x: 3, y: 4)
            )
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .contentShape(Rectangle())
    }
}

/// Raised surface-coloured button ("Export CSV", "Quit"); sinks when pressed.
struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppFont.text(13, .semibold))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background {
                if configuration.isPressed {
                    SunkenShape(cornerRadius: 11)
                } else {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Theme.surface)
                        .shadow(color: Theme.highlight, radius: 4, x: -3, y: -3)
                        .shadow(color: Theme.shadow, radius: 5, x: 3, y: 4)
                }
            }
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

/// Two-option switch: a sunken track with the chosen option raised out of it.
struct PillToggle: View {
    let left: String
    let right: String
    @Binding var isRight: Bool

    var body: some View {
        HStack(spacing: 0) {
            segment(left, selected: !isRight) { isRight = false }
            segment(right, selected: isRight) { isRight = true }
        }
        .padding(4)
        .sunkenSurface(cornerRadius: 12)
    }

    private func segment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(AppFont.text(12, selected ? .bold : .semibold))
                .foregroundStyle(selected ? Theme.accent : Theme.muted)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Theme.surface)
                            .shadow(color: Theme.highlight, radius: 3, x: -2, y: -2)
                            .shadow(color: Theme.shadow, radius: 4, x: 2, y: 3)
                    }
                }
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
