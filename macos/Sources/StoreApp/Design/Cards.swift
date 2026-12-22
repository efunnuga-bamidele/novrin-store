import NovrinUI
import StoreCore
import SwiftUI

/// A wide card for a featured app.
struct FeatureCard: View {
    let app: StoreApp
    @Environment(StoreModel.self) private var model
    var body: some View {
        let accent = Color(accent: app.accent)
        Button { model.open(app) } label: {
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Spacer(minLength: 0)
                    Text((app.category ?? "").uppercased()).font(.system(size: 11, weight: .semibold)).tracking(1.2).foregroundStyle(.white.opacity(0.75))
                    Text(app.name).font(.system(size: 26, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(app.line).font(.system(size: 14)).foregroundStyle(.white.opacity(0.8)).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                AppIcon(app, 104).shadow(color: accent.opacity(0.9), radius: 26, y: 8).shadow(color: .black.opacity(0.35), radius: 10, y: 8)
            }
            .padding(22).frame(width: 372, height: 190)
            .background {
                ZStack {
                    LinearGradient(colors: [accent.opacity(0.55), accent.opacity(0.16)], startPoint: .topTrailing, endPoint: .bottomLeading)
                    EllipticalGradient(colors: [.white.opacity(0.24), .clear], center: .init(x: 0.85, y: 0), endRadiusFraction: 0.7)
                }
            }
            .clipShape(.rect(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Tone.edge))
        }
        .buttonStyle(Press()).lift(accent, radius: 22)
        .accessibilityLabel("\(app.name). \(app.line)")
    }
}

/// An icon with a name, in a row that scrolls sideways.
struct AppTile: View {
    let app: StoreApp
    @Environment(StoreModel.self) private var model
    var body: some View {
        Button { model.open(app) } label: {
            VStack(alignment: .leading, spacing: 8) {
                AppIcon(app, 92)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text([app.category, app.main?.1.versionName].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(Tone.tertiary).lineLimit(1)
                }
            }
            .padding(12).frame(width: 128, alignment: .leading).glass(18)
        }
        .buttonStyle(Press(scale: 0.95)).lift(Color(accent: app.accent), radius: 18)
        .accessibilityLabel("\(app.name), \(app.category ?? "")")
    }
}

/// One app in a list, with its button.
struct AppRow: View {
    let app: StoreApp
    /// Says which version is here, instead of what the app does.
    var isMine = false
    @Environment(StoreModel.self) private var model
    var body: some View {
        Button { model.open(app) } label: {
            HStack(spacing: 14) {
                AppIcon(app, 54)
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(note).font(.system(size: 12)).foregroundStyle(Tone.secondary).lineLimit(isMine ? 1 : 2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                AppAction(app: app).hidden() // keeps its room; the real one is on top
            }
            .padding(12).frame(maxWidth: .infinity, minHeight: 78).glass()
        }
        .buttonStyle(Press(scale: 0.985))
        .overlay(alignment: .trailing) { AppAction(app: app).padding(.trailing, 14) }
        .lift(Color(accent: app.accent), radius: 18)
        .accessibilityElement(children: .contain)
    }
    private var note: String {
        guard isMine, let there = model.installed[app.id] else { return app.line }
        return (model.update(for: app).map { "\(there.version) → \($0)" } ?? "Version \(there.version)") + (there.isOurs || there.app == nil ? "" : " · added by hand")
    }
}

struct SectionTitle: View {
    let text: String, note: String?
    init(_ text: String, note: String? = nil) { self.text = text; self.note = note }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(text).font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if let note { Text(note).font(.system(size: 13)).foregroundStyle(Tone.secondary) }
        }
    }
}

/// Apps side by side, as many as fit. When the list changes, the ones that stay slide to their new place.
struct AppGrid: View {
    let apps: [StoreApp]
    var isMine = false
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 370), spacing: 14)], spacing: 14) {
            ForEach(Array(apps.enumerated()), id: \.element.id) { place, app in AppRow(app: app, isMine: isMine).rise(place) }
        }
        .animation(calm ? nil : .fill, value: apps.map(\.id))
    }
}

/// Grey shapes while the first list loads.
struct Loading: View {
    @State private var isBright = false
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack(spacing: 16) { ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 22).frame(width: 372, height: 190) } }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 370), spacing: 14)], spacing: 14) { ForEach(0..<8, id: \.self) { _ in RoundedRectangle(cornerRadius: 18).frame(height: 78) } }
        }
        .foregroundStyle(.white.opacity(isBright ? 0.13 : 0.06))
        .onAppear { if !calm { withAnimation(.easeInOut(duration: 0.7).repeatForever()) { isBright = true } } }
        .accessibilityElement().accessibilityLabel("Loading the store")
    }
}
