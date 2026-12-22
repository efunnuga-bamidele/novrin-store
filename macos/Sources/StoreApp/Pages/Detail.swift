import NovrinUI
import StoreCore
import SwiftUI

struct DetailPage: View {
    let id: String
    @Environment(StoreModel.self) private var model
    @Environment(Pictures.self) private var pictures
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var start = Date()
    @State private var isIn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { model.back() } label: { Label("Back", systemImage: "chevron.left").font(.system(size: 14, weight: .medium)).padding(.vertical, 6).padding(.trailing, 10) }
                .buttonStyle(Press()).help("Back (⌘[)").padding(.horizontal, 30)
            if let app = model.catalog?.app(id) { page(app) } else {
                Text(model.catalog != nil ? "This app isn't in the store." : model.problem ?? "Loading…").foregroundStyle(Tone.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .environment(\.pageStart, start)
        .environment(\.openURL, OpenURLAction { link in model.openLink(Web.link(link.absoluteString)); return .handled })
    }

    /// Release notes are written in Markdown.
    static func styled(_ notes: String) -> AttributedString {
        let lines = notes.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            if let mark = line.firstMatch(of: /^#{1,6} +(.+)$/) { return "**\(mark.1)**" }
            if let mark = line.firstMatch(of: /^( *)[-*] +(.*)$/) { return "\(mark.1)•  \(mark.2)" }
            return String(line)
        }
        let text = lines.joined(separator: "\n")
        return (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(notes)
    }
    private func page(_ app: StoreApp) -> some View {
        let accent = Color(accent: app.accent), release = app.main?.1
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 28) {
                    AppIcon(app, 144).shadow(color: accent.opacity(0.85), radius: 36, y: 8)
                        .scaleEffect(isIn || calm ? 1 : 0.6).opacity(isIn || calm ? 1 : 0).onAppear { withAnimation(.popIn) { isIn = true } }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(app.name).font(.system(size: 38, weight: .light)).lineLimit(2).accessibilityAddTraits(.isHeader)
                        Text(app.line).font(.system(size: 16, weight: .light)).foregroundStyle(Tone.secondary)
                        Text("by \(app.developer ?? "BJTM Technologies")").font(.system(size: 12)).foregroundStyle(Tone.tertiary)
                        HStack(spacing: 10) {
                            if app.id == Catalog.storeID { Text("You're using it. Version \(model.version)").foregroundStyle(Tone.secondary) } else { AppAction(app: app, isLarge: true) }
                            if let source = app.repoUrl.flatMap(Web.link) { Button("Source") { model.openLink(source) }.buttonStyle(QuietButton(isLarge: true)) }
                        }
                        .padding(.top, 12)
                    }
                }
                .padding(.vertical, 18).rise(0)
                if !app.runsHere, !app.platforms.isEmpty {
                    Text("This app doesn't run on a Mac. You can still download its files below, for example to copy to your phone.").font(.system(size: 13)).foregroundStyle(Tone.secondary)
                }
                HStack(spacing: 12) {
                    fact("Version", release?.versionName ?? "—"); fact("Size", release?.size.map { $0.formatted(.byteCount(style: .file)) } ?? "—")
                    fact("Category", app.category ?? "—"); fact("Updated", app.updated?.formatted(date: .abbreviated, time: .omitted) ?? "—")
                }
                .rise(1)
                let shots = (app.screenshots ?? []).compactMap(pictures.url)
                if !shots.isEmpty { ScrollView(.horizontal) { HStack(spacing: 14) { ForEach(shots, id: \.self) { Shot(url: $0) } } } }
                if let text = app.description, !text.isEmpty { card("About this app", AttributedString(text)).rise(2) }
                if let notes = (app.mac ?? release)?.releaseNotes, !notes.isEmpty { card("What's new", Self.styled(notes)).rise(3) }
                if !app.platforms.isEmpty {
                    Card("Downloads") { VStack(spacing: 0) { ForEach(app.platforms, id: \.self) { download($0, app.builds[$0]!) } } }.fixedSize(horizontal: false, vertical: true).rise(4)
                }
            }
            .padding(EdgeInsets(top: 4, leading: 30, bottom: 40, trailing: 30)).frame(maxWidth: 1000, alignment: .leading).frame(maxWidth: .infinity)
        }
    }
    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.system(size: 11)).foregroundStyle(Tone.secondary)
            Text(value).font(.system(size: 16, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).glass(14).accessibilityElement(children: .combine)
    }
    private func card(_ title: String, _ text: AttributedString) -> some View {
        Card(title) { Text(text).font(.system(size: 14)).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }.fixedSize(horizontal: false, vertical: true)
    }
    private func download(_ platform: Platform, _ release: Release) -> some View {
        SettingRow(platform.label, note: platform == .web ? "Runs in your browser" : [release.versionName, release.size.map { $0.formatted(.byteCount(style: .file)) }].compactMap { $0 }.joined(separator: " · ")) {
            if let url = release.url.flatMap(Web.link) { Button(platform == .web ? "Open" : "Download") { model.openLink(url) }.buttonStyle(QuietButton()).accessibilityLabel("\(platform == .web ? "Open" : "Download") for \(platform.label)") }
        }
    }
}

private struct Shot: View {
    let url: URL
    @Environment(Pictures.self) private var pictures
    var body: some View {
        Group {
            if let image = pictures.image(url) { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) } else { Color.white.opacity(0.08).frame(width: 420) }
        }
        .frame(height: 260).clipShape(.rect(cornerRadius: 14)).task { await pictures.load(url, side: 1200) }.accessibilityHidden(true)
    }
}
