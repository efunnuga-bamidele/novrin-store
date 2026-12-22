import Foundation
import NovrinKit

public struct Places: Sendable {
    /// Where the store installs apps.
    public var apps: URL
    /// Other folders where a Novrin app may already be.
    public var others: [URL]
    /// Where installers are kept for the person to open.
    public var downloads: URL
    public var support: AppFolder

    public init(home: URL, applications: URL, support: AppFolder) {
        apps = home.appending(path: "Applications/Novrin")
        others = [applications, home.appending(path: "Applications")]
        downloads = home.appending(path: "Downloads/Novrin")
        self.support = support
    }
}

/// What the store wrote down about an app. The file is shared with the Electron version, so its names stay.
struct Record: Codable, Sendable {
    var version, kind: String
    var exec: String?
    var files: [String]?
    var sha256, fileName, installedAt: String?
}

public struct Settings: Codable, Sendable, Equatable {
    public var autoUpdate = true, checkAtLogin = true
    public init() {}
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoUpdate = try c.decodeIfPresent(Bool.self, forKey: .autoUpdate) ?? true
        checkAtLogin = try c.decodeIfPresent(Bool.self, forKey: .checkAtLogin) ?? true
    }
}

public struct Installed: Sendable, Equatable {
    public var version: String
    /// Nil for an app that its own installer put somewhere.
    public var app: URL?
    /// Installed by the store, so it may update it by itself and remove it.
    public var isOurs: Bool
    public init(version: String, app: URL?, isOurs: Bool) { self.version = version; self.app = app; self.isOurs = isOurs }
}

public enum Stage: Sendable, Equatable {
    case starting, downloading(Int), installing
}

public enum Outcome: Sendable, Equatable {
    case installed(version: String), updated(version: String)
    /// The app has its own installer, saved here for the person to go through.
    case installer(URL)
}

public struct UpdateReport: Sendable, Equatable {
    public struct Item: Sendable, Equatable { public let id, name, version: String }
    public var updated: [Item] = [], waiting: [Item] = []
    public var store: String?
    public init() {}
}

/// Everything the store does to this Mac. The window only names an app; each address, file name and checksum comes from the catalog.
public actor StoreService {
    public typealias Fetch = @Sendable (_ url: URL, _ file: URL, _ size: Int64?, _ progress: @escaping @Sendable (Int) -> Void) async throws -> Void
    public typealias Watch = @Sendable (_ id: String, _ stage: Stage?) -> Void

    private let places: Places, machine: Machine, site: URL, fetch: Fetch, watch: Watch
    private let records: JSONStore<[String: Record]>, settingsFile: JSONStore<Settings>
    /// The list as it was last loaded.
    public private(set) var catalog: Catalog?
    /// The apps being worked on, and where each one goes.
    private var working: [String: URL?] = [:]

    public init(places: Places, machine: Machine = .live, site: URL, fetch: @escaping Fetch = { try await Download.fetch($0, to: $1, expected: $2, progress: $3) },
                watch: @escaping Watch = { _, _ in }) {
        self.places = places; self.machine = machine; self.site = site; self.fetch = fetch; self.watch = watch
        records = JSONStore(folder: places.support, name: "installed.json")
        settingsFile = JSONStore(folder: places.support, name: "settings.json")
    }

    // MARK: Catalog

    @discardableResult public func refresh() async throws -> Catalog { try use(try await load()) }
    private func load() async throws -> Data {
        var request = URLRequest(url: site.appending(path: "catalog.json").appending(queryItems: [.init(name: "t", value: String(Int(Date().timeIntervalSince1970)))]))
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw StoreError("Couldn't reach the store (HTTP \(status)).") }
        return data
    }
    @discardableResult func use(_ data: Data) throws -> Catalog {
        guard let fresh = try? JSONDecoder().decode(Catalog.self, from: data) else { throw StoreError("The store's list of apps couldn't be read. Try again later.") }
        catalog = fresh
        return fresh
    }
    private func app(_ id: String) async throws -> StoreApp {
        if catalog == nil { try await refresh() }
        guard let app = catalog?.app(id) else { throw StoreError("That app isn't in the store.") }
        return app
    }

    // MARK: Settings

    public func settings() -> Settings {
        if case .value(let s)? = try? settingsFile.load() { s } else { Settings() }
    }
    public func save(_ settings: Settings) throws { try settingsFile.save(settings) }

    // MARK: What is installed

    private func known() throws -> [String: Record] {
        if case .value(let all) = try records.load() { all } else { [:] }
    }
    /// A record may only point at an app in a folder the store installs to; the file could have been edited.
    private func place(_ record: Record) -> URL? {
        guard record.kind == Release.Kind.macapp.rawValue, let path = record.exec else { return nil }
        let url = URL(filePath: path), folder = url.standardizedFileURL.deletingLastPathComponent().path
        return url.pathExtension == "app" && ([places.apps] + places.others).contains { $0.standardizedFileURL.path == folder } ? url : nil
    }

    public func installed() throws -> [String: Installed] {
        var all = try known(), result: [String: Installed] = [:]
        let before = all.count
        for (id, record) in all where record.kind == Release.Kind.macapp.rawValue {
            // Removed by hand
            guard let url = place(record), MacApps.exists(url) else { if working[id] == nil { all[id] = nil }; continue }
            // It may have been replaced by a newer copy by hand.
            let real = InstalledBundle(url)?.version ?? ""
            result[id] = Installed(version: !real.isEmpty && Version.isNewer(real, than: record.version) ? real : record.version, app: url, isOurs: true)
        }
        for (id, record) in all where record.kind != Release.Kind.macapp.rawValue { result[id] = Installed(version: record.version, app: nil, isOurs: false) }
        if all.count != before { try records.save(all) }
        for app in catalog?.shelf ?? [] where result[app.id] == nil && app.mac != nil { result[app.id] = found(app) }
        return result
    }
    /// A Novrin app that is on this Mac without the store having put it there.
    private func found(_ app: StoreApp) -> Installed? {
        for folder in [places.apps] + places.others {
            let url = folder.appending(path: MacApps.fileName(app.name))
            if MacApps.exists(url), let bundle = InstalledBundle(url), bundle.id.hasPrefix("org.novrin.") {
                return Installed(version: bundle.version, app: url, isOurs: false)
            }
        }
        return nil
    }

    // MARK: Installing

    public var isWorking: Bool { !working.isEmpty }

    public func install(_ id: String) async throws -> Outcome {
        guard working[id] == nil else { throw StoreError("Already working on this app.") }
        working[id] = .some(nil)
        watch(id, .starting)
        defer { working[id] = nil; watch(id, nil) }

        let app = try await app(id)
        guard id != Catalog.storeID, let release = app.mac else { throw StoreError("\(app.name) isn't available for Mac.") }
        if release.installGuide != nil { throw StoreError("\(app.name) needs a few setup steps. Use “How to install”.") }
        let before = try installed()[id]
        var target: URL?
        if release.kind == .macapp {
            let url = try self.target(for: app, before)
            working[id] = .some(url)
            target = url
        }

        let temporary = FileManager.default.temporaryDirectory.appending(path: "novrin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let (file, sum) = try await download(release, id, into: temporary)
        try Task.checkCancellation()
        watch(id, .installing)

        var record = Record(version: release.version, kind: release.kind.rawValue, sha256: sum, fileName: release.fileName, installedAt: Date().formatted(.iso8601))
        guard let target else {
            let kept = places.downloads.appending(path: file.lastPathComponent)
            try FileManager.default.createDirectory(at: places.downloads, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: kept)
            try FileManager.default.moveItem(at: file, to: kept)
            try write(record, id)
            return .installer(kept)
        }
        let (new, staging) = try await stage(file, beside: target, name: app.name)
        defer { try? FileManager.default.removeItem(at: staging) } // with the old copy in it
        if let other = InstalledBundle(target), before == nil, other.id != InstalledBundle(new)?.id { throw StoreError("Another app is already at \(target.path). Move it away first.") }
        if MacApps.isRunning(target, on: machine) { throw StoreError("Quit \(app.name) first, then update.") }
        try MacApps.put(new, at: target)
        record.exec = target.path
        record.files = [target.path]
        try write(record, id)
        // Its name in the store changed: the copy under the old name goes.
        if let old = before?.app, !MacApps.same(old, target), MacApps.exists(old) { try? FileManager.default.removeItem(at: old) }
        return before == nil ? .installed(version: release.version) : .updated(version: release.version)
    }
    private func write(_ record: Record, _ id: String) throws {
        var all = try known()
        all[id] = record
        try records.save(all)
    }

    /// Where the app goes: over the copy that is there, or in the store's folder. Refuses what would harm another app or a running one.
    private func target(for app: StoreApp, _ before: Installed?) throws -> URL {
        let folder = before?.app?.deletingLastPathComponent() ?? places.apps
        let url = folder.appending(path: MacApps.fileName(app.name))
        let owner = try known().first { $0.key != app.id && place($0.value).map { MacApps.same($0, url) } == true }?.key
            ?? working.first { $0.key != app.id && $0.value.map { MacApps.same($0, url) } == true }?.key
        if let owner {
            let name = catalog?.app(owner)?.name ?? owner
            throw StoreError("\(app.name) would be installed as \(url.lastPathComponent), which \(name) already uses. Uninstall \(name) first.")
        }
        for old in [url, before?.app].compactMap({ $0 }) where MacApps.isRunning(old, on: machine) { throw StoreError("Quit \(app.name) first, then update.") }
        return url
    }

    private func download(_ release: Release, _ id: String, into folder: URL) async throws -> (URL, String) {
        let name = ((release.fileName ?? "") as NSString).lastPathComponent
        guard let url = release.url.flatMap(Web.link), !["", ".", "..", "/"].contains(name) else { throw StoreError("The store has no usable download for this app.") }
        guard release.sha256?.isEmpty == false else { throw StoreError("The store lists no checksum for this file, so it was not installed.") }
        let file = folder.appending(path: name), watch = watch
        try await fetch(url, file, release.size) { watch(id, .downloading($0)) }
        return (file, try Download.verify(file, release))
    }

    /// Unpacks the app into a hidden folder beside `target`, so that putting it in place is a rename.
    private func stage(_ file: URL, beside target: URL, name: String, id: String? = nil) async throws -> (app: URL, staging: URL) {
        let folder = target.deletingLastPathComponent(), staging = folder.appending(path: ".novrin-staging-\(UUID().uuidString)")
        do { try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true) } catch {
            throw StoreError("Novrin Store can't write to \(folder.path).")
        }
        do {
            let app = try await MacApps.unpack(file, into: staging)
            guard let bundle = InstalledBundle(app) else { throw StoreError("The download doesn't contain a Mac app that can be read.") }
            if let id, bundle.id != id { throw StoreError("The download isn't \(name) (it is \(bundle.id)).") }
            if let problem = bundle.problem(named: name, on: machine) { throw StoreError(problem) }
            return (app, staging)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    // MARK: Opening and removing

    public func location(of id: String) throws -> URL {
        guard let app = try installed()[id]?.app else { throw StoreError("Couldn't find the installed app. Try installing it again.") }
        return app
    }

    /// Moves the app to the Trash. Only apps the store installed.
    public func uninstall(_ id: String, trash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) async throws {
        let app = try await app(id)
        guard working[id] == nil else { throw StoreError("Already working on this app.") }
        guard let there = try installed()[id], there.isOurs, let url = there.app else { throw StoreError("Novrin Store didn't install \(app.name), so it doesn't remove it. You can move it to the Trash in Finder.") }
        if MacApps.isRunning(url, on: machine) { throw StoreError("Quit \(app.name) first, then uninstall.") }
        do { try trash(url) } catch { throw StoreError("\(app.name) couldn't be moved to the Trash: \(error.localizedDescription)") }
        var all = try known()
        all[id] = nil
        try records.save(all)
    }

    // MARK: Updates

    /// The newer version of an installed app, if there is one.
    public static func update(_ app: StoreApp, _ installed: Installed?) -> String? {
        guard let release = app.mac, release.installGuide == nil, let installed, Version.isNewer(release.version, than: installed.version) else { return nil }
        return release.version
    }

    /// Loads the catalog and, when allowed, updates what the store installed and nobody is using. The rest is only reported.
    public func checkUpdates(running version: String) async throws -> UpdateReport {
        try await update(from: try await load(), running: version)
    }
    func update(from data: Data, running version: String) async throws -> UpdateReport {
        let catalog = try use(data)
        var report = UpdateReport()
        let auto = settings().autoUpdate
        for (id, there) in try installed().sorted(by: { $0.key < $1.key }) {
            guard let app = catalog.app(id), let new = Self.update(app, there) else { continue }
            try Task.checkCancellation()
            let item = UpdateReport.Item(id: id, name: app.name, version: new)
            if auto, there.isOurs, app.mac?.kind == .macapp {
                // An app in use is left for the next check.
                if working[id] != nil || there.app.map({ MacApps.isRunning($0, on: machine) }) == true { continue }
                if (try? await install(id)) != nil { report.updated.append(item); continue }
            }
            report.waiting.append(item)
        }
        report.store = storeUpdate(version)
        return report
    }
    private func storeUpdate(_ version: String) -> String? {
        guard let new = catalog?.app(Catalog.storeID)?.mac?.version, Version.isNewer(new, than: version) else { return nil }
        return new
    }

    /// Downloads and checks a new copy of the store itself. Nil when there is none.
    public func prepareSelfUpdate(running version: String, bundle: URL, bundleID: String) async throws -> Swap? {
        try await prepareSelfUpdate(from: try await load(), running: version, bundle: bundle, bundleID: bundleID)
    }
    func prepareSelfUpdate(from data: Data, running version: String, bundle: URL, bundleID: String) async throws -> Swap? {
        let id = Catalog.storeID
        guard working[id] == nil else { throw StoreError("Already updating.") }
        working[id] = .some(nil)
        watch(id, .starting)
        defer { working[id] = nil; watch(id, nil) }
        try use(data)
        guard storeUpdate(version) != nil, let release = try await app(id).mac else { return nil }
        guard release.kind == .macapp, bundle.pathExtension == "app", !bundle.path.contains("/AppTranslocation/"), !bundle.path.hasPrefix("/Volumes/") else {
            throw StoreError("Move Novrin Store to your Applications folder, open it from there, and try again.")
        }
        let temporary = FileManager.default.temporaryDirectory.appending(path: "novrin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let (file, _) = try await download(release, id, into: temporary)
        watch(id, .installing)
        let staged = try await stage(file, beside: bundle, name: "Novrin Store", id: bundleID)
        return Swap(current: bundle, new: staged.app, staging: staged.staging)
    }
}
