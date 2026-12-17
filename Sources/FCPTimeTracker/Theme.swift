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

/// Glass look: frosted, see-through panels over soft colour blobs.
/// Light mode is "Aurora" (blue, aqua and violet blobs on pale blue);
/// dark mode is "Night Glass" (magenta, violet and teal blobs on near-black).
enum Theme {
    /// Base colour under the blobs.
    static let surface = Color.themed(dark: 0x12101A, light: 0xEEF4FB)
    /// Frosted panel tint and its bright edge.
    static let glass = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.08) : NSColor(white: 1, alpha: 0.42)
    })
    static let glassEdge = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.16) : NSColor(white: 1, alpha: 0.75)
    })
    /// Slightly clearer or smokier well inside a panel (tracks, chart area).
    static let well = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0, alpha: 0.2) : NSColor(white: 1, alpha: 0.5)
    })
    /// The chosen segment of a switch.
    static let chip = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.16) : NSColor(white: 1, alpha: 0.92)
    })
    static let panelShadow = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0, alpha: 0.45) : NSColor(srgbRed: 0.2, green: 0.3, blue: 0.5, alpha: 0.14)
    })
    /// Blob colours, back to front.
    static let blobs: [Color] = [
        .themed(dark: 0xB02E7A, light: 0x7FB8FF),
        .themed(dark: 0x5A2FC0, light: 0xB9A4FF),
        .themed(dark: 0x1F8FA0, light: 0x8FF0E0),
        .themed(dark: 0x7A2F9A, light: 0xC9E4FF),
    ]

    static let window = surface
    static let sidebar = Color.clear
    static let popover = surface
    static let card = glass
    static let raised = glass
    static let line = glassEdge
    static let grid = Color.themed(dark: 0x3A3350, light: 0xC9D3E3)

    static let text = Color.themed(dark: 0xF3EEF8, light: 0x1F2A44)
    static let text2 = Color.themed(dark: 0xD6CDE3, light: 0x3A4763)
    static let muted = Color.themed(dark: 0xB9AECB, light: 0x55627E)
    static let faint = Color.themed(dark: 0x9A8FAE, light: 0x66728C)

    /// Navy in light mode, pale lilac in dark mode.
    static let accent = Color.themed(dark: 0xD9CCF0, light: 0x2B3A80)
    static let accentGradient = LinearGradient(
        colors: [.themed(dark: 0xF3EEF8, light: 0x1F2A5C), .themed(dark: 0xD9CCF0, light: 0x3B4FA0)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let onAccent = Color.themed(dark: 0x1A1424, light: 0xFFFFFF)
    /// Colour for selections and titles: sky to violet in light mode,
    /// magenta to violet in dark mode.
    static let highlightGradient = LinearGradient(
        colors: [.themed(dark: 0xD0459F, light: 0x2FA8E0), .themed(dark: 0x8A5BF0, light: 0x7B5CF0)],
        startPoint: .leading, endPoint: .trailing)
    /// Section headings and the selected item's label.
    static let heading = Color.themed(dark: 0xE9BDFF, light: 0x3B4FA0)
    static let money = Color.themed(dark: 0x5FF0B8, light: 0x13987A)
    static let live = money
    static let warning = Color.themed(dark: 0xFFC46A, light: 0xD9900A)
    static let danger = Color.themed(dark: 0xFF7A9A, light: 0xD93B63)

    // Event and task colours (the deep end of each gradient).
    static let pink = Color.hex(0xF2557E)
    static let blue = Color.themed(dark: 0x5B7CFA, light: 0x2FA8E0)
    static let violet = Color.themed(dark: 0x9A5BF0, light: 0x7B5CF0)
    static let amber = Color.themed(dark: 0xFF9A4A, light: 0xFFB03A)
    static let mint = Color.themed(dark: 0x2FBF9A, light: 0x22B98A)
    static let slate = Color.themed(dark: 0x8E86A0, light: 0x8E98AD)

    /// Colours handed out to events (and clients) by name.
    static let eventPalette: [Color] = [pink, blue, violet, amber, mint, slate]

    /// A steady colour per name, so an event keeps its colour everywhere.
    static func eventColor(_ name: String) -> Color {
        let h = name.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return eventPalette[Int(h % UInt32(eventPalette.count))]
    }

    /// Bar fill: lighter at the top, full colour at the bottom.
    static func barGradient(_ color: Color) -> LinearGradient {
        LinearGradient(colors: [color.opacity(0.62), color], startPoint: .top, endPoint: .bottom)
    }

    static let unclassified = Color.themed(dark: 0x8E86A0, light: 0x8A90A0)
}

/// Real macOS blur of whatever is behind the window (the desktop and other
/// windows), the same material Finder's sidebar and menus use.
struct WindowBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.material = material
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

/// See-through window background: the blurred desktop. A wash of the theme's
/// colour blobs can be laid on top with `tint`; it's off by default.
struct GlassBackground: View {
    var material: NSVisualEffectView.Material = .underWindowBackground
    /// Strength of the colour-blob wash (0 = plain blur).
    var tint: Double = 0

    var body: some View {
        ZStack {
            WindowBlur(material: material)
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height, d = max(w, h)
                ZStack {
                    blob(Theme.blobs[0], size: d * 0.75).position(x: w * 0.15, y: h * 0.1)
                    blob(Theme.blobs[1], size: d * 0.7).position(x: w * 0.88, y: h * 0.08)
                    blob(Theme.blobs[2], size: d * 0.7).position(x: w * 0.6, y: h * 0.6)
                    blob(Theme.blobs[3], size: d * 0.8).position(x: w * 0.08, y: h * 0.92)
                }
                .clipped()
            }
            .opacity(tint)
            .allowsHitTesting(false)
        }
    }

    private func blob(_ color: Color, size: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color, color.opacity(0)], center: .center,
                                 startRadius: 0, endRadius: size / 2))
            .frame(width: size, height: size)
    }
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
    /// A frosted glass panel with a bright edge and a soft shadow.
    func raisedSurface(cornerRadius: CGFloat, depth: CGFloat = 1) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(
            shape.fill(.ultraThinMaterial)
                .overlay(shape.fill(Theme.glass))
                .overlay(shape.strokeBorder(Theme.glassEdge, lineWidth: 1))
                .shadow(color: Theme.panelShadow, radius: 22 * depth, x: 0, y: 12 * depth)
        )
    }

    /// A clearer well inside a glass panel (tracks, tiles, chart area).
    func sunkenSurface(cornerRadius: CGFloat) -> some View {
        background(SunkenShape(cornerRadius: cornerRadius))
    }

    /// The glass panel used for every section of the Reports window.
    func card(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .raisedSurface(cornerRadius: 22)
    }
}

/// Coloured glass behind a selected item (sidebar tab, list row).
struct HighlightShape: View {
    let cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape.fill(Theme.highlightGradient.opacity(0.22))
            .overlay(shape.strokeBorder(Theme.highlightGradient.opacity(0.6), lineWidth: 1))
    }
}

/// A well inside a glass panel.
struct SunkenShape: View {
    let cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape.fill(Theme.well)
            .overlay(shape.strokeBorder(Theme.glassEdge, lineWidth: 1))
    }
}

/// Pill button in the accent gradient ("Open Reports", "Add Time…").
struct AccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppFont.text(13, .bold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(
                Capsule().fill(Theme.accentGradient)
                    .shadow(color: Theme.panelShadow, radius: 10, x: 0, y: 6)
            )
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .contentShape(Capsule())
    }
}

/// Glass pill button ("Export CSV", "Quit").
struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppFont.text(13, .semibold))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                Capsule().fill(configuration.isPressed ? Theme.well : Theme.chip)
                    .overlay(Capsule().strokeBorder(Theme.glassEdge, lineWidth: 1))
                    .shadow(color: Theme.panelShadow, radius: 6, x: 0, y: 3)
            )
            .contentShape(Capsule())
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

/// Two-option switch: a glass track with the chosen option in the highlight gradient.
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
        .background(Capsule().fill(Theme.well).overlay(Capsule().strokeBorder(Theme.glassEdge, lineWidth: 1)))
    }

    private func segment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(AppFont.text(12, selected ? .bold : .semibold))
                .foregroundStyle(selected ? Color.white : Theme.muted)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background {
                    if selected {
                        Capsule().fill(Theme.highlightGradient)
                            .shadow(color: Theme.panelShadow, radius: 5, x: 0, y: 2)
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
