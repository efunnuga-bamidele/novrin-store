import AppKit
import NovrinUI
import StoreCore
import SwiftUI

/// App pictures, loaded once.
@MainActor @Observable final class Pictures {
    private var images: [URL: NSImage] = [:]
    @ObservationIgnored private var asked: [URL: Date] = [:]
    private let site: URL
    init(site: URL) { self.site = site }

    func url(_ path: String?) -> URL? { path.flatMap { Web.link($0, base: site) } }
    func image(_ url: URL) -> NSImage? { images[url] }
    func load(_ url: URL, side: Int) {
        // A picture that failed is tried again, but not for every view that wants it.
        guard images[url] == nil, asked[url].map({ Date().timeIntervalSince($0) > 20 }) ?? true else { return }
        asked[url] = Date()
        // Not the view's task: a page that goes away must not leave the next one without the picture.
        Task {
        guard let (data, response) = try? await URLSession.shared.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200,
              let image = await Self.decode(data, side) else { return }
        images[url] = NSImage(cgImage: image, size: .zero)
        }
    }
    @concurrent private static func decode(_ data: Data, _ side: Int) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                               kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}

struct AppIcon: View {
    let app: StoreApp, side: Double
    @Environment(Pictures.self) private var pictures
    init(_ app: StoreApp, _ side: Double) { self.app = app; self.side = side }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.22, style: .continuous), url = pictures.url(app.iconPath)
        Group {
            if let url, let image = pictures.image(url) {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill).transition(.opacity)
            } else {
                let accent = Color(accent: app.accent)
                ZStack {
                    LinearGradient(colors: [accent, accent.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text(app.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()).font(.system(size: side * 0.36, weight: .bold))
                }
            }
        }
        .frame(width: side, height: side).clipShape(shape)
        .onChange(of: url, initial: true) { if let url { pictures.load(url, side: 288) } }
        .accessibilityHidden(true)
    }
}
