import Foundation

/// What the store asks of the Mac. Tests swap the parts that depend on the machine.
public struct Machine: Sendable {
    /// The folders of every running program.
    public var running: @Sendable () -> [String]
    public var isAppleSilicon: Bool
    public var system: OperatingSystemVersion

    public init(running: @escaping @Sendable () -> [String], isAppleSilicon: Bool, system: OperatingSystemVersion) {
        self.running = running; self.isAppleSilicon = isAppleSilicon; self.system = system
    }
    public static var live: Machine {
        var arm: Int32 = 0, size = MemoryLayout<Int32>.size
        sysctlbyname("hw.optional.arm64", &arm, &size, nil, 0)
        return Machine(running: runningPaths, isAppleSilicon: arm == 1, system: ProcessInfo.processInfo.operatingSystemVersion)
    }
    private static func runningPaths() -> [String] {
        var pids = [pid_t](repeating: 0, count: 256 + Int(proc_listallpids(nil, 0)))
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return pids.prefix(Int(max(0, count))).compactMap { pid in
            proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } : nil
        }
    }
}

/// An app bundle on disk.
public struct InstalledBundle: Sendable, Equatable {
    public let id, version, minimum: String
    /// CPU families: `arm64`, `x86_64`.
    public let families: Set<String>

    public init?(_ app: URL) {
        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = info["CFBundleIdentifier"] as? String, let program = info["CFBundleExecutable"] as? String else { return nil }
        self.id = id
        version = info["CFBundleShortVersionString"] as? String ?? ""
        minimum = info["LSMinimumSystemVersion"] as? String ?? ""
        let file = app.appending(path: "Contents/MacOS").appending(path: (program as NSString).lastPathComponent)
        let types = CFBundleCopyExecutableArchitecturesForURL(file as CFURL) as? [Int] ?? []
        families = Set(types.compactMap { $0 == Int(CPU_TYPE_ARM64) ? "arm64" : $0 == Int(CPU_TYPE_X86_64) ? "x86_64" : nil })
    }

    /// Says why this Mac can't run it, or nothing.
    public func problem(named name: String, on machine: Machine) -> String? {
        if !families.contains(machine.isAppleSilicon ? "arm64" : "x86_64") {
            guard let only = families.first else { return "This version of \(name) doesn't run on this Mac." }
            return "This version of \(name) is for \(only == "arm64" ? "Apple Silicon" : "Intel") Macs only."
        }
        let now = "\(machine.system.majorVersion).\(machine.system.minorVersion).\(machine.system.patchVersion)"
        return Version.isNewer(minimum, than: now) ? "\(name) needs macOS \(minimum) or later." : nil
    }
}

/// Gets apps out of downloads and into place.
enum MacApps {
    /// Runs a tool to its end; it can't be asked questions.
    static func run(_ tool: String, _ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (answer: CheckedContinuation<Void, any Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(filePath: tool)
                process.arguments = arguments
                process.standardInput = FileHandle.nullDevice // an image with a licence to accept fails instead of waiting
                process.standardOutput = FileHandle.nullDevice
                process.standardError = pipe
                let ended = DispatchSemaphore(value: 0) // waitUntilExit can miss the end of a program
                process.terminationHandler = { _ in ended.signal() }
                do {
                    try process.run()
                    let said = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    ended.wait()
                    guard process.terminationStatus == 0 else { throw StoreError("The download couldn't be opened. \(said)") }
                    answer.resume()
                } catch { answer.resume(throwing: error) }
            }
        }
    }

    /// The one .app at the top of `folder`, or inside its only folder.
    static func find(in folder: URL) throws -> URL {
        func folders(_ url: URL) throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]).filter {
                let v = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return v?.isDirectory == true && v?.isSymbolicLink != true && !$0.lastPathComponent.hasPrefix(".") && $0.lastPathComponent != "__MACOSX"
            }
        }
        let top = try folders(folder)
        var apps = top.filter { $0.pathExtension == "app" }
        if apps.isEmpty, top.count == 1 { apps = try folders(top[0]).filter { $0.pathExtension == "app" } }
        guard apps.count == 1 else {
            throw StoreError(apps.isEmpty ? "The download doesn't contain a Mac app." : "The download holds \(apps.count) apps; expected one.")
        }
        return apps[0]
    }

    /// Copies the app out of a .dmg or .zip into `folder`.
    static func unpack(_ file: URL, into folder: URL) async throws -> URL {
        if file.pathExtension.lowercased() == "zip" {
            try await run("/usr/bin/ditto", ["-x", "-k", file.path, folder.path])
            return try find(in: folder)
        }
        let mount = FileManager.default.temporaryDirectory.appending(path: "novrin-image-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { rmdir(mount.path) } // only when empty: never into an image that is still open
        try await run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, file.path])
        do {
            let source = try find(in: mount), copy = folder.appending(path: source.lastPathComponent)
            try await run("/usr/bin/ditto", [source.path, copy.path])
            try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
            return copy
        } catch {
            try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
            throw error
        }
    }

    /// Puts `new` at `place`. A copy already there ends up where `new` was; there is always a whole app at `place`.
    static func put(_ new: URL, at place: URL) throws {
        guard exists(place) else { return try move(new, place) }
        if renamex_np(new.path, place.path, UInt32(RENAME_SWAP)) == 0 { return }
        guard errno == ENOTSUP || errno == EINVAL else { throw refused(place, errno) }
        let old = new.deletingLastPathComponent().appending(path: "old.app")
        try move(place, old)
        do { try move(new, place) } catch { try? move(old, place); throw error }
    }
    private static func move(_ a: URL, _ b: URL) throws { if rename(a.path, b.path) != 0 { throw refused(b, errno) } }

    static func refused(_ place: URL, _ code: Int32) -> StoreError {
        let name = place.deletingPathExtension().lastPathComponent
        return StoreError(code == EPERM || code == EACCES
            ? "macOS didn't let Novrin Store change \(name). Allow it in System Settings › Privacy & Security › App Management, then try again."
            : "\(name) couldn't be put in place: \(String(cString: strerror(code))).")
    }

    static func exists(_ url: URL) -> Bool { var s = stat(); return lstat(url.path, &s) == 0 }

    /// Two spellings of the same file count as one.
    static func same(_ a: URL, _ b: URL) -> Bool {
        var x = stat(), y = stat()
        if stat(a.path, &x) == 0, stat(b.path, &y) == 0 { return x.st_ino == y.st_ino && x.st_dev == y.st_dev }
        return key(a) == key(b)
    }
    private static func key(_ url: URL) -> String {
        url.deletingLastPathComponent().resolvingSymlinksInPath().appending(path: url.lastPathComponent).path.lowercased()
    }

    /// Whether a program inside the bundle is running.
    static func isRunning(_ app: URL, on machine: Machine) -> Bool {
        guard let real = realpath(app.path, nil) else { return false }
        defer { free(real) }
        let prefix = (String(cString: real) + "/").lowercased() // a false yes only delays an update
        return machine.running().contains { $0.lowercased().hasPrefix(prefix) }
    }

    /// An app's name as a file name. The Electron store used the same rule, so its installs are found again.
    static func fileName(_ name: String) -> String {
        let kept = name.unicodeScalars.filter { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || "_ .()-".unicodeScalars.contains($0)) }
        let text = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces)
        return (text.isEmpty || text.allSatisfy { $0 == "." } ? "App" : text) + ".app"
    }
}
