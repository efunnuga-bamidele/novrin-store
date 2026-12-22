import Foundation

public enum Platform: String, CaseIterable, Sendable {
    case android, windows, linux, macos, web
    public var label: String {
        switch self {
        case .android: "Android"
        case .windows: "Windows"
        case .linux: "Linux"
        case .macos: "Mac"
        case .web: "Web"
        }
    }
}

/// One build of an app, for one platform.
public struct Release: Decodable, Sendable, Equatable {
    public var fileName, url, versionName, sha256, releaseNotes, installGuide: String?
    public var size: Int64?
    init(fileName: String? = nil, url: String? = nil, versionName: String? = nil, sha256: String? = nil, size: Int64? = nil) {
        self.fileName = fileName; self.url = url; self.versionName = versionName; self.sha256 = sha256; self.size = size
    }

    /// How the file is put on this Mac.
    public enum Kind: String, Sendable { case macapp, installer, file }
    public var kind: Kind {
        switch ((fileName ?? "") as NSString).pathExtension.lowercased() {
        case "dmg", "zip": .macapp
        case "pkg": .installer
        default: .file
        }
    }
    public var version: String { versionName ?? "" }
    public var guide: URL? { installGuide.flatMap(Web.link) }
}

public struct StoreApp: Decodable, Sendable, Equatable, Identifiable {
    public let id, name: String
    public var developer, category, tagline, description, icon, iconUrl, accent, updatedAt, repoUrl: String?
    public var featured: Bool?
    public var screenshots: [String]?
    public var builds: [Platform: Release] = [:]

    private enum Keys: String, CodingKey { case id, name, developer, category, tagline, description, icon, iconUrl, accent, updatedAt, repoUrl, featured, screenshots, releases }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        func text(_ key: Keys) -> String? { (try? c.decodeIfPresent(String.self, forKey: key)) ?? nil }
        developer = text(.developer); category = text(.category); tagline = text(.tagline); description = text(.description)
        icon = text(.icon); iconUrl = text(.iconUrl); accent = text(.accent); updatedAt = text(.updatedAt); repoUrl = text(.repoUrl)
        featured = try? c.decodeIfPresent(Bool.self, forKey: .featured)
        screenshots = try? c.decodeIfPresent([String].self, forKey: .screenshots)
        // A platform this version does not know, or a build it cannot read, is left out; the app stays.
        for (key, one) in (try? c.decode([String: Lossy<Release>].self, forKey: .releases)) ?? [:] {
            if let platform = Platform(rawValue: key), let release = one.value { builds[platform] = release }
        }
    }

    public var mac: Release? { builds[.macos] }
    public var platforms: [Platform] { Platform.allCases.filter { builds[$0] != nil } }
    /// Can be installed on this Mac, or opened in a browser.
    public var runsHere: Bool { mac != nil || builds[.web] != nil }
    /// The build this page is about: the Mac's when there is one.
    public var main: (Platform, Release)? {
        ([.macos] + Platform.allCases).lazy.compactMap { p in builds[p].map { (p, $0) } }.first
    }
    public var updated: Date? { updatedAt.flatMap { try? Date($0, strategy: .iso8601) } }
    public var iconPath: String? { icon ?? iconUrl }
}

public struct Catalog: Decodable, Sendable, Equatable {
    public static let storeID = "novrin-store"
    public var generatedAt: String?
    public var apps: [StoreApp]

    private enum Keys: String, CodingKey { case generatedAt, apps }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        generatedAt = try? c.decodeIfPresent(String.self, forKey: .generatedAt)
        // One bad listing must not empty the store.
        var seen = Set<String>()
        apps = try c.decode([Lossy<StoreApp>].self, forKey: .apps).compactMap(\.value).filter { seen.insert($0.id).inserted }
    }

    public func app(_ id: String) -> StoreApp? { apps.first { $0.id == id } }
    /// Everything but the store's own listing.
    public var shelf: [StoreApp] { apps.filter { $0.id != Self.storeID } }
    public var categories: [String] { Set(shelf.compactMap(\.category)).filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    public var recent: [StoreApp] { shelf.filter { $0.updatedAt != nil }.sorted { $0.updatedAt! > $1.updatedAt! } }
    public func search(_ text: String) -> [StoreApp] {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return shelf }
        return shelf.filter { app in
            let all = [app.name, app.tagline, app.description, app.category].compactMap { $0 }.joined(separator: " ")
            return words.allSatisfy { all.localizedStandardContains($0) }
        }
    }
}

struct Lossy<Value: Decodable & Sendable>: Decodable, Sendable {
    let value: Value?
    init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
}

public enum Web {
    /// A web address the store may open or load. Anything else in the catalog (`file:`, `javascript:`) is no link.
    public static func link(_ text: String) -> URL? { link(text, base: nil) }
    public static func link(_ text: String, base: URL?) -> URL? {
        guard let url = URL(string: text, relativeTo: base)?.absoluteURL, let host = url.host(), !host.isEmpty else { return nil }
        if url.scheme == "https" { return url }
        #if DEBUG
        if url.scheme == "http", ["localhost", "127.0.0.1"].contains(host) { return url }
        #endif
        return nil
    }
}

public enum Version {
    /// Compares the numbers in both: 1.10 is newer than 1.9, and 1.2 is the same as 1.2.0.
    public static func isNewer(_ latest: String, than current: String) -> Bool {
        let a = numbers(latest), b = numbers(current)
        guard !a.isEmpty, !b.isEmpty else { return !latest.isEmpty && latest != current }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
    private static func numbers(_ text: String) -> [UInt64] {
        text.split { !("0"..."9").contains($0) }.map { UInt64($0) ?? .max }
    }
}
