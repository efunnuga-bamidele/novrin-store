import NovrinUI
import StoreCore
import SwiftUI

/// A new version of the store itself.
struct StoreBanner: View {
    @Environment(StoreModel.self) private var model
    var body: some View {
        if let new = model.storeUpdate {
            HStack(spacing: 16) {
                EmblemView(.bag).frame(width: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Novrin Store \(new) is available").font(.system(size: 14, weight: .semibold))
                    Text("You have \(model.version). The store opens again by itself.").font(.system(size: 12)).foregroundStyle(Tone.secondary)
                }
                Spacer()
                if let busy = model.busy[Catalog.storeID] { ProgressPill(busy: busy) } else { Button("Update now") { model.updateStore() }.buttonStyle(MainButton()) }
            }
            .padding(16).glass().rise(0)
        }
    }
}

struct DiscoverPage: View {
    @Environment(StoreModel.self) private var model
    var body: some View {
        Page(title: model.isSearching ? "Search" : "Discover") {
            if model.isSearching { Results(apps: model.apps(in: .discover)) } else if let catalog = model.catalog {
                StoreBanner()
                let featured = catalog.shelf.filter { $0.featured == true }
                if !featured.isEmpty {
                    row { ForEach(Array(featured.enumerated()), id: \.element.id) { place, app in FeatureCard(app: app).rise(place) } }
                }
                let mac = catalog.shelf.filter { $0.mac != nil }
                if !mac.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle("For this Mac")
                        AppGrid(apps: mac)
                    }
                }
                if !catalog.recent.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle("Recently updated")
                        row { ForEach(Array(catalog.recent.prefix(12).enumerated()), id: \.element.id) { place, app in AppTile(app: app).rise(place + 3) } }
                    }
                }
                let games = catalog.shelf.filter { $0.category == "Games" }
                if !games.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle("Games")
                        row { ForEach(Array(games.enumerated()), id: \.element.id) { place, app in AppTile(app: app).rise(place + 5) } }
                    }
                }
            }
        }
    }
    /// Scrolls sideways, out to the window's edges, with room for the glow.
    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 14, content: content).padding(.horizontal, 30).padding(.vertical, 10) }.padding(.horizontal, -30)
    }
}

struct Results: View {
    let apps: [StoreApp]
    @Environment(StoreModel.self) private var model
    var body: some View {
        SectionTitle("Results for “\(model.query.trimmingCharacters(in: .whitespaces))”", note: apps.count == 1 ? "1 app" : "\(apps.count) apps")
        if apps.isEmpty { Text("Nothing found.").foregroundStyle(Tone.secondary) } else { AppGrid(apps: apps) }
    }
}

struct ListPage: View {
    let section: StoreModel.Section
    @Environment(StoreModel.self) private var model
    var body: some View {
        Page(title: model.isSearching ? "Search" : section.title) {
            let apps = model.apps(in: section)
            if model.isSearching { Results(apps: apps) } else {
                if section == .all, let catalog = model.catalog {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { chip("All", nil); ForEach(catalog.categories, id: \.self) { chip($0, $0) } }.padding(.vertical, 2)
                    }
                }
                AppGrid(apps: apps)
            }
        }
    }
    private func chip(_ text: String, _ category: String?) -> some View {
        let isOn = model.category == category
        return Button { model.category = category } label: {
            Text(text.count > 40 ? text.prefix(40) + "…" : text).font(.system(size: 13, weight: .medium)).padding(.horizontal, 15).frame(height: 30)
                .background(.white.opacity(isOn ? 0.92 : 0.12), in: .capsule).foregroundStyle(isOn ? Tone.ink : .white).overlay(Capsule().strokeBorder(.white.opacity(0.14)))
        }
        .buttonStyle(Press(scale: 0.95)).animation(.lift, value: isOn).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct InstalledPage: View {
    @Environment(StoreModel.self) private var model
    var body: some View {
        if model.catalog != nil, model.problem == nil, model.mine.isEmpty, model.storeUpdate == nil {
            IntroPage(.arrived, title: "Installed", tagline: "Apps you install from Novrin Store appear here.", features: ["Open, update and remove your apps in one place", "Every download is checked before it is installed", "Updates install by themselves while an app is closed"]) {
                Button("Browse apps for this Mac") { model.section = .mac }.buttonStyle(MainButton(isLarge: true))
            }
        } else {
            Page(title: "Installed", searches: false) {
                StoreBanner()
                let updates = model.updates, rest = model.mine.filter { model.update(for: $0) == nil }
                if !updates.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            SectionTitle("Updates", note: "\(updates.count) available")
                            Spacer()
                            if updates.count > 1 { Button("Update all") { model.updateAll() }.buttonStyle(MainButton()) }
                        }
                        AppGrid(apps: updates, isMine: true)
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(updates.isEmpty ? "On this Mac" : "Up to date", note: rest.count == 1 ? "1 app" : "\(rest.count) apps")
                    AppGrid(apps: rest, isMine: true)
                }
                HStack { Spacer(); GoButton(model.isChecking ? "…" : "Check") { Task { await model.check(asked: true) } }.disabled(model.isChecking).accessibilityLabel("Check for updates"); Spacer() }.padding(.top, 24).padding(.bottom, 10)
            }
        }
    }
}
