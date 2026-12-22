import NovrinUI
import StoreCore
import SwiftUI

struct RootView: View {
    @Bindable var model: StoreModel
    @Environment(\.accessibilityReduceMotion) private var calm

    private var sections: [AppSection] {
        StoreModel.Section.allCases.map { s in
            let count = s == .installed ? model.updates.count + (model.storeUpdate == nil ? 0 : 1) : 0
            return AppSection(s.rawValue, count > 0 ? "\(s.title) · \(count)" : s.title, emblem: s.emblem, palette: s.palette, atBottom: s == .settings)
        }
    }

    var body: some View {
        Shell(sections, current: Binding { model.section.rawValue } set: { model.section = .init(rawValue: $0) ?? .discover; model.detail = nil }) { id in
            ZStack {
                if let detail = model.detail {
                    DetailPage(id: detail).id(detail).transition(.move(edge: .trailing).combined(with: .opacity))
                } else {
                    page(.init(rawValue: id) ?? .discover).transition(.move(edge: .leading).combined(with: .opacity))
                }
            }
            .animation(calm ? nil : .novrinPage, value: model.detail)
            .clipped()
        }
        .overlay(alignment: .bottom) { ToastView() }
        .environment(model)
        .environment(pictures)
    }
    @State private var pictures: Pictures
    init(model: StoreModel) { self.model = model; _pictures = State(initialValue: Pictures(site: model.site)) }

    @ViewBuilder private func page(_ section: StoreModel.Section) -> some View {
        switch section {
        case .discover: DiscoverPage()
        case .mac, .all: ListPage(section: section)
        case .installed: InstalledPage()
        case .settings: SettingsPage()
        }
    }
}

/// The top of a page: its name, the search field and the refresh button.
struct PageTop: View {
    let title: String
    var searches = true
    @Environment(StoreModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var calm
    @FocusState private var isTyping: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 12) {
            Text(title).font(.system(size: 30, weight: .light)).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            if searches {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(Tone.secondary).accessibilityHidden(true)
                    TextField("Search apps", text: $model.query, prompt: Text("Search apps").foregroundStyle(.white.opacity(0.55))).textFieldStyle(.plain).font(.system(size: 14)).focused($isTyping)
                        .onExitCommand { model.query = "" }
                    if model.isSearching {
                        Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(Tone.secondary).accessibilityLabel("Clear the search")
                    }
                }
                .padding(.horizontal, 14).frame(width: 240, height: 34)
                .background(.white.opacity(0.12), in: .capsule).overlay(Capsule().strokeBorder(.white.opacity(isTyping ? 0.5 : 0.14)))
                .animation(.lift, value: isTyping)
            }
            Button { Task { await model.refresh(asked: true) } } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 14, weight: .semibold))
                    .rotationEffect(.degrees(model.isRefreshing && !calm ? 360 : 0))
                    .animation(model.isRefreshing && !calm ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default, value: model.isRefreshing)
                    .frame(width: 34, height: 34).background(.white.opacity(0.12), in: .circle).overlay(Circle().strokeBorder(.white.opacity(0.14)))
            }
            .buttonStyle(Press(scale: 0.9)).help("Look for new apps (⌘R)").accessibilityLabel("Refresh")
        }
        .padding(.horizontal, 30).padding(.bottom, 14)
        .onChange(of: model.searchAsked, initial: true) { if searches, model.takeSearch() { isTyping = true } }
    }
}

/// A page that scrolls under its top. Before the first list is there, it says so.
struct Page<Content: View>: View {
    let title: String
    var searches = true
    @ViewBuilder let content: () -> Content
    @Environment(StoreModel.self) private var model
    @State private var start = Date()

    var body: some View {
        VStack(spacing: 0) {
            PageTop(title: title, searches: searches)
            if let problem = model.problem {
                VStack(spacing: 18) {
                    EmblemView(.bag, moving: true).frame(width: 150)
                    Text("The store couldn't be loaded").font(.system(size: 22, weight: .light))
                    Text(problem).foregroundStyle(Tone.secondary).multilineTextAlignment(.center)
                    GoButton("Try again") { Task { await model.refresh(asked: true, quietly: true) } }.padding(.top, 16)
                }
                .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        if model.catalog == nil { Loading() } else { content() }
                    }
                    .padding(EdgeInsets(top: 8, leading: 30, bottom: 40, trailing: 30)).frame(maxWidth: .infinity, alignment: .leading)
                }
                .environment(\.pageStart, start)
            }
        }
        .onChange(of: model.catalog == nil) { start = Date() }
    }
}

struct ToastView: View {
    @Environment(StoreModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        ZStack {
            if let toast = model.toast {
                HStack(spacing: 10) {
                    Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(toast.isError ? Tone.warning : Color(hex: 0xB6FF9A)).accessibilityHidden(true)
                    Text(toast.text).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Button { model.dismissToast() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }.buttonStyle(.plain).foregroundStyle(Tone.secondary).accessibilityLabel("Dismiss")
                }
                .foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 12).frame(maxWidth: 520)
                .background(Color(hex: 0x1B1436).opacity(0.96), in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Tone.edge))
                .shadow(color: .black.opacity(0.45), radius: 18, y: 8).fixedSize(horizontal: false, vertical: true)
                .id(toast.id).transition(calm ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .onAppear { AccessibilityNotification.Announcement(toast.text).post() }
            }
        }
        .padding(.bottom, 24).animation(.timingCurve(0.22, 0.9, 0.3, 1, duration: 0.3), value: model.toast)
    }
}
