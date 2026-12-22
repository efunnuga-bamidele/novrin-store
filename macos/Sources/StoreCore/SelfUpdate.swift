import Foundation

/// A new copy of the store, ready to take the place of the running one.
public struct Swap: Sendable {
    public let current, new, staging: URL

    /// Waits for `pid` to end, puts the new app in place and opens it. If that fails, the old app is put back.
    private static let script = """
    pid=$1; cur=$2; new=$3; staging=$4
    while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
    old="$staging/old.app"
    if mv "$cur" "$old"; then mv "$new" "$cur" || mv "$old" "$cur"; fi
    if [ -d "$cur" ]; then rm -rf "$staging"; fi
    "$5" "$cur"
    """
    @discardableResult public func schedule(after pid: pid_t, opener: String = "/usr/bin/open") throws -> Process {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", Self.script, "sh", String(pid), current.path, new.path, staging.path, opener]
        process.standardInput = FileHandle.nullDevice; process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }
    public func discard() { try? FileManager.default.removeItem(at: staging) }
}
