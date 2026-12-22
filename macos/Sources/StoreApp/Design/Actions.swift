import NovrinUI
import StoreCore
import SwiftUI

/// Get, update or open an app, or see how far that is.
struct AppAction: View {
    let app: StoreApp
    var isLarge = false
    @Environment(StoreModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        let busy = model.busy[app.id]
        HStack(spacing: 10) {
            if let busy { ProgressPill(busy: busy, isLarge: isLarge).transition(calm ? .opacity : .scale(scale: 0.9).combined(with: .opacity)) }
            else { buttons.transition(calm ? .opacity : .scale(scale: 0.9).combined(with: .opacity)) }
        }
        .animation(calm ? nil : .fill, value: busy == nil)
    }

    @ViewBuilder private var buttons: some View {
        let there = model.installed[app.id], main = MainButton(isLarge: isLarge), quiet = QuietButton(isLarge: isLarge)
        if let update = model.update(for: app) {
            Button(isLarge ? "Update to \(update)" : "Update") { model.install(app) }.buttonStyle(main).accessibilityLabel("Update \(app.name) to \(update)")
        }
        if let there {
            if there.app != nil { Button("Open") { Task { await model.launch(app) } }.buttonStyle(quiet).accessibilityLabel("Open \(app.name)") }
            else if model.update(for: app) == nil { Text("Installed").foregroundStyle(Tone.secondary) }
            if isLarge, there.isOurs { Button("Uninstall…") { Task { await model.uninstall(app) } }.buttonStyle(quiet) }
        } else if let release = app.mac {
            if let guide = release.guide { Button("How to install") { model.openLink(guide) }.buttonStyle(main) }
            else { Button("Install") { model.install(app) }.buttonStyle(main).accessibilityLabel("Install \(app.name)") }
        } else if let page = app.builds[.web]?.url.flatMap(Web.link) {
            Button(isLarge ? "Open web app" : "Open") { model.openLink(page) }.buttonStyle(quiet)
        } else {
            Text(app.platforms.isEmpty ? "Coming soon" : "For \(app.platforms.map(\.label).formatted(.list(type: .and)))").font(.system(size: isLarge ? 15 : 12, weight: .medium))
                .foregroundStyle(Tone.secondary).lineLimit(1)
        }
    }
}

/// Fills as the download goes, then shows a tick.
struct ProgressPill: View {
    let busy: Busy
    var isLarge = false
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var calm

    private var share: Double {
        switch busy {
        case .stage(.starting): 0
        case .stage(.downloading(let percent)): Double(percent) / 100
        case .stage(.installing), .done: 1
        }
    }
    private var label: String {
        switch busy {
        case .stage(.starting): "Starting…"
        case .stage(.downloading(let percent)): "Downloading \(percent)%"
        case .stage(.installing): "Installing…"
        case .done: "Done"
        }
    }

    var body: some View {
        let isDone = busy == .done
        ZStack {
            Capsule().fill(.white.opacity(0.14))
            GeometryReader { box in
                Rectangle().fill(LinearGradient(colors: [palette.main, palette.bright.opacity(0.85)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: box.size.width).offset(x: -box.size.width * (1 - share)).animation(calm ? nil : .fill, value: share)
            }
            if !isDone, !calm, share == 0 || share == 1 { Sheen() }
            HStack(spacing: 6) {
                if isDone { Tick() }
                Text(label).font(.system(size: isLarge ? 14 : 12, weight: .semibold).monospacedDigit()).lineLimit(1).shadow(color: .black.opacity(0.35), radius: 2)
            }
        }
        .clipShape(.capsule).overlay(Capsule().strokeBorder(.white.opacity(0.18)))
        .frame(width: isLarge ? 190 : 136, height: isLarge ? 40 : 30)
        .background { if isDone, !calm { Pulse() } }
        .accessibilityElement().accessibilityLabel(label).accessibilityAddTraits(.updatesFrequently)
    }
}

/// Light crossing the bar while there is no number to show.
private struct Sheen: View {
    @State private var isAcross = false
    var body: some View {
        GeometryReader { box in
            LinearGradient(colors: [.clear, .white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: box.size.width * 0.5).offset(x: isAcross ? box.size.width : -box.size.width * 0.5)
        }
        .onAppear { withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { isAcross = true } }
        .allowsHitTesting(false)
    }
}
private struct Tick: View {
    @State private var isIn = false
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).scaleEffect(isIn || calm ? 1 : 0.1)
            .onAppear { withAnimation(.popIn) { isIn = true } }
    }
}
private struct Pulse: View {
    @State private var isOut = false
    @Environment(\.palette) private var palette
    var body: some View {
        Capsule().strokeBorder(palette.bright, lineWidth: 2).scaleEffect(x: isOut ? 1.18 : 1, y: isOut ? 1.7 : 1).opacity(isOut ? 0 : 0.9)
            .onAppear { withAnimation(.timingCurve(0.22, 0.9, 0.3, 1, duration: 0.7)) { isOut = true } }
    }
}
