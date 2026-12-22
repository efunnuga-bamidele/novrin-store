import CryptoKit
import Foundation
import NovrinKit
@testable import StoreCore

/// A made-up Mac in a temporary folder: a home, an Applications folder, and downloads that are files here.
final class Fixture: @unchecked Sendable {
    let root: URL, home: URL, applications: URL
    private let lock = NSLock()
    private var served: [String: URL] = [:], open: [String] = [], stages: [String] = []
    /// Runs once, while the next download is under way.
    var meanwhile: (@Sendable () async throws -> Void)?
    private(set) var service: StoreService!

    init(silicon: Bool = true, fetch: StoreService.Fetch? = nil) throws {
        root = URL(filePath: String(cString: realpath(FileManager.default.temporaryDirectory.path, nil))).appending(path: "store-test-\(UUID().uuidString)")
        home = root.appending(path: "home"); applications = root.appending(path: "Applications")
        for folder in [home, applications, root.appending(path: "made")] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let machine = Machine(running: { [weak self] in self?.locked { $0.open } ?? [] }, isAppleSilicon: silicon, system: .init(majorVersion: 15, minorVersion: 2, patchVersion: 0))
        service = StoreService(places: places, machine: machine, site: URL(string: "https://store.example/")!, fetch: fetch ?? { [weak self] url, file, _, progress in
            guard let from = self?.locked({ $0.served[url.lastPathComponent] }) else { throw StoreError("Download failed (HTTP 404).") }
            progress(50)
            let step = self?.locked { f in defer { f.meanwhile = nil }; return f.meanwhile }
            try await step?()
            try FileManager.default.copyItem(at: from, to: file)
        }, watch: { [weak self] id, stage in self?.locked { $0.stages.append("\(id) \(stage.map { "\($0)" } ?? "done")") } })
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    var places: Places { Places(home: home, applications: applications, support: AppFolder(url: root.appending(path: "support")), temporary: root.appending(path: "temporary")) }
    var folder: URL { places.apps }
    func locked<T>(_ body: (Fixture) -> T) -> T { lock.withLock { body(self) } }
    func run(_ program: String?) { lock.withLock { open = program.map { [$0] } ?? [] } }
    var seen: [String] { locked { $0.stages } }

    @discardableResult func makeApp(_ name: String, at folder: URL, id: String, version: String, minimum: String = "14.0", only family: String? = nil) throws -> URL {
        let app = folder.appending(path: name + ".app"), programs = app.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "Main", "CFBundleShortVersionString": version, "LSMinimumSystemVersion": minimum]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
        let main = programs.appending(path: "Main")
        if let family { try tool("/usr/bin/lipo", "/usr/bin/true", "-thin", family, "-output", main.path) } else { try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: main) }
        return app
    }
    func tool(_ path: String, _ arguments: String...) throws {
        let p = Process()
        p.executableURL = URL(filePath: path); p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in ended.signal() }
        try p.run(); ended.wait()
        if p.terminationStatus != 0 { throw StoreError("\(path) failed") }
    }

    /// Packs an app and "publishes" it. Returns its catalog entry.
    func publish(_ id: String, _ name: String, _ version: String, bundle: String? = nil, minimum: String = "14.0", only family: String? = nil, dmg: Bool = false, extra: [String: Any] = [:]) throws -> [String: Any] {
        let made = root.appending(path: "made/\(UUID().uuidString)")
        let app = try makeApp(name, at: made, id: bundle ?? "org.novrin.\(id)", version: version, minimum: minimum, only: family)
        let file = root.appending(path: "made/\(id)-\(version)-\(UUID().uuidString.prefix(6)).\(dmg ? "dmg" : "zip")")
        if dmg {
            try FileManager.default.createSymbolicLink(at: made.appending(path: "Applications"), withDestinationURL: URL(filePath: "/Applications"))
            // Not "create": it attaches a disk to fill it, and on a busy Mac leaves it attached.
            try tool("/usr/bin/hdiutil", "makehybrid", "-hfs", "-o", file.path, made.path)
        } else { try tool("/usr/bin/ditto", "-c", "-k", "--keepParent", app.path, file.path) }
        return try publish(id, name, version, file: file, extra: extra)
    }
    func publish(_ id: String, _ name: String, _ version: String, file: URL, extra: [String: Any] = [:]) throws -> [String: Any] {
        lock.withLock { served[file.lastPathComponent] = file }
        let data = try Data(contentsOf: file)
        let sum = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let release: [String: Any] = ["fileName": file.lastPathComponent, "url": "https://files.example/\(file.lastPathComponent)", "versionName": version, "size": data.count, "sha256": sum]
        return ["id": id, "name": name, "releases": ["macos": release.merging(extra) { $1 }]]
    }
    func use(_ apps: [String: Any]...) async throws {
        try await service.use(JSONSerialization.data(withJSONObject: ["apps": apps]))
    }
    func version(_ app: URL) -> String? { InstalledBundle(app)?.version }
    func names(_ folder: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
}
