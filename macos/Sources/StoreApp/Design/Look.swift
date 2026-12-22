import NovrinUI
import StoreCore
import SwiftUI

extension StoreModel.Section {
    var title: String {
        switch self {
        case .discover: "Discover"
        case .mac: "For this Mac"
        case .all: "All apps"
        case .installed: "Installed"
        case .settings: "Settings"
        }
    }
    var palette: Palette {
        switch self {
        case .discover: .violet
        case .mac: .blue
        case .all: .magenta
        case .installed: .green
        case .settings: .indigo
        }
    }
    var emblem: Emblem {
        switch self {
        case .discover: .bag
        case .mac: .laptop
        case .all: .shelves
        case .installed: .arrived
        case .settings: .settings
        }
    }
}

extension Emblem {
    /// The store's shopping bag, after its icon.
    static let bag = Emblem(light: 0xB9A6FF, middle: 0x6A3FE6, dark: 0x2A1278, body: "M52 74h136a16 16 0 0 1 16 15l10 104a24 24 0 0 1-24 26H50a24 24 0 0 1-24-26L36 89a16 16 0 0 1 16-15Z", marks: [
        Mark("M84 96V66a36 36 0 0 1 72 0v30", stroke: 12),
        Mark("M88 186v-62h18l28 38v-38h18v62h-18l-28-38v38Z"),
    ])
    static let laptop = Emblem(light: 0x9FDCFF, middle: 0x2A7FDC, dark: 0x0F2C7A, body: square, marks: [
        Mark("M80 74h80a10 10 0 0 1 10 10v58H70V84a10 10 0 0 1 10-10ZM84 88v40h72V88Z"),
        Mark("M56 158h128", stroke: 12),
    ])
    static let shelves = Emblem(light: 0xFF9DF2, middle: 0xA527C9, dark: 0x3D0F7E, body: circle, marks: [
        Mark("M84 72h20a10 10 0 0 1 10 10v20a10 10 0 0 1-10 10H84a10 10 0 0 1-10-10V82a10 10 0 0 1 10-10ZM84 126h20a10 10 0 0 1 10 10v20a10 10 0 0 1-10 10H84a10 10 0 0 1-10-10v-20a10 10 0 0 1 10-10ZM138 126h20a10 10 0 0 1 10 10v20a10 10 0 0 1-10 10h-20a10 10 0 0 1-10-10v-20a10 10 0 0 1 10-10Z"),
        Mark("M148 70l22 22-22 22-22-22Z"),
    ])
    static let arrived = Emblem(light: 0xB6FF9A, middle: 0x3F9A4A, dark: 0x12492A, body: diamond, marks: [
        Mark("M120 74v62M94 112l26 26 26-26M88 164h64", stroke: 13),
    ])
}

extension Animation {
    static let rise = Animation.timingCurve(0.22, 0.9, 0.3, 1, duration: 0.45)
    static let fill = Animation.timingCurve(0.22, 0.9, 0.3, 1, duration: 0.45)
    static let lift = Animation.timingCurve(0.22, 0.9, 0.3, 1, duration: 0.2)
    static let popIn = Animation.timingCurve(0.3, 1.6, 0.5, 1, duration: 0.52)
}

extension StoreApp {
    /// What the app does, in one line. Some listings have no tagline.
    var line: String {
        if let tagline, !tagline.isEmpty { return tagline }
        return description?.split(whereSeparator: \.isNewline).first.map(String.init) ?? category ?? ""
    }
}

extension Color {
    /// The catalog's `#7c5cff`. Anything else gives the store's own violet.
    init(accent: String?) {
        let text = (accent ?? "").dropFirst()
        self.init(hex: accent?.first == "#" && text.count == 6 ? UInt32(text, radix: 16) ?? 0x7C5CFF : 0x7C5CFF)
    }
}

// MARK: Entrances

private struct PageStart: EnvironmentKey { static let defaultValue = Date.distantPast }
extension EnvironmentValues {
    /// When this page came up. Cards seen later, while scrolling, don't wait for their turn.
    var pageStart: Date { get { self[PageStart.self] } set { self[PageStart.self] = newValue } }
}

/// Cards rise in one after another.
private struct Rise: ViewModifier {
    let place: Int
    @Environment(\.pageStart) private var start
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var isUp = false
    func body(content: Content) -> some View {
        content.opacity(isUp || calm ? 1 : 0).offset(y: isUp || calm ? 0 : 16)
            .onAppear {
                guard !calm else { isUp = true; return }
                let wait = max(0, Double(min(place, 12)) * 0.04 - Date().timeIntervalSince(start))
                withAnimation(.rise.delay(wait)) { isUp = true }
            }
    }
}

/// Lifts under the pointer, with a glow in the app's colour.
private struct Lift: ViewModifier {
    let glow: Color, radius: Double
    @State private var isOver = false
    @Environment(\.accessibilityReduceMotion) private var calm
    func body(content: Content) -> some View {
        content
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(glow.opacity(isOver ? 0.8 : 0), lineWidth: 1.5).allowsHitTesting(false))
            .shadow(color: glow.opacity(isOver ? 0.45 : 0), radius: 18, y: 6)
            .offset(y: isOver && !calm ? -3 : 0)
            .onHover { isOver = $0 }
            .animation(.lift, value: isOver)
    }
}

extension View {
    func rise(_ place: Int) -> some View { modifier(Rise(place: place)) }
    func lift(_ glow: Color, radius: Double) -> some View { modifier(Lift(glow: glow, radius: radius)) }
    func glass(_ radius: Double = 18, tint: Color = .white) -> some View {
        background(LinearGradient(colors: [tint.opacity(0.16), tint.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Tone.edge))
    }
}

struct Press: ButtonStyle {
    var scale = 0.97
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).scaleEffect(configuration.isPressed ? scale : 1).animation(.novrinPop, value: configuration.isPressed)
    }
}

/// The button for the one thing to do with an app.
struct MainButton: ButtonStyle {
    var isLarge = false
    @Environment(\.palette) private var palette
    @State private var isOver = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: isLarge ? 15 : 13, weight: .semibold)).lineLimit(1).foregroundStyle(.white)
            .padding(.horizontal, isLarge ? 24 : 16).frame(minWidth: isLarge ? 120 : 74).frame(height: isLarge ? 40 : 30)
            .background(LinearGradient(colors: [palette.main, palette.main.opacity(0.7)], startPoint: .top, endPoint: .bottom), in: .capsule)
            .overlay(Capsule().strokeBorder(palette.bright.opacity(0.65)))
            .brightness(isOver ? 0.08 : 0).shadow(color: palette.bright.opacity(isOver ? 0.45 : 0), radius: 10)
            .scaleEffect(configuration.isPressed ? 0.95 : 1).animation(.novrinPop, value: configuration.isPressed).animation(.lift, value: isOver)
            .contentShape(Capsule()).onHover { isOver = $0 }
    }
}
struct QuietButton: ButtonStyle {
    var isLarge = false
    @State private var isOver = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: isLarge ? 15 : 13, weight: .semibold)).lineLimit(1).foregroundStyle(.white)
            .padding(.horizontal, isLarge ? 22 : 16).frame(minWidth: isLarge ? 0 : 74).frame(height: isLarge ? 40 : 30)
            .background(.white.opacity(isOver ? 0.26 : 0.15), in: .capsule).overlay(Capsule().strokeBorder(.white.opacity(0.16)))
            .scaleEffect(configuration.isPressed ? 0.95 : 1).animation(.novrinPop, value: configuration.isPressed).animation(.lift, value: isOver)
            .contentShape(Capsule()).onHover { isOver = $0 }
    }
}
