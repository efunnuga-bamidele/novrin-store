#if DEBUG
import AppKit
import StoreCore

/// Lets a script drive a test copy: it reads commands from the named pipe `drive` in the support folder and writes what
/// it sees to `state.json` there. Only for a made-up home, and only when the pipe exists.
@MainActor final class Driver {
    private let app: AppHost, folder: String
    private let source: any DispatchSourceRead

    init?(_ app: AppHost, _ folder: String) {
        self.app = app; self.folder = folder
        let file = open(folder + "/drive", O_RDWR | O_NONBLOCK | O_CLOEXEC)
        var info = stat()
        guard file >= 0, fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFIFO else { if file >= 0 { close(file) }; return nil }
        source = DispatchSource.makeReadSource(fileDescriptor: file, queue: .main)
        source.setEventHandler { [weak self] in
            var bytes = [UInt8](repeating: 0, count: 4096)
            let count = read(file, &bytes, bytes.count)
            guard count > 0 else { return }
            let lines = String(decoding: bytes[..<count], as: UTF8.self).split(separator: "\n").map(String.init)
            MainActor.assumeIsolated { for line in lines { self?.run(line) } }
        }
        source.resume()
    }
    private func run(_ line: String) {
        let words = line.split(separator: " ", maxSplits: 1).map(String.init), rest = words.count > 1 ? words[1] : "", m = app.model!
        let one = m.catalog?.app(rest)
        switch words.first {
        case "go": m.section = .init(rawValue: rest) ?? .discover; m.detail = nil
        case "app": m.detail = rest
        case "back": m.back()
        case "find": m.query = rest
        case "category": m.category = rest.isEmpty ? nil : rest
        case "install": if let one { m.install(one) }
        case "remove": if let one { Task { await m.uninstall(one); write() } }
        case "answer": app.window?.attachedSheet.map { app.window?.endSheet($0, returnCode: rest == "yes" ? .alertFirstButtonReturn : .alertSecondButtonReturn) }
        case "launch": if let one { Task { await m.launch(one); write() } }
        case "all": m.updateAll()
        case "check": Task { await m.check(asked: true); write() }
        case "self": m.updateStore()
        case "size": let n = rest.split(separator: " ").compactMap { Double($0) }; if n.count == 2 { app.window?.setContentSize(NSSize(width: n[0], height: n[1])) }
        case "scroll": scroll(app.window?.contentView, Double(rest) ?? 0)
        case "close": app.window?.performClose(nil)
        case "quit": NSApp.terminate(nil)
        default: break
        }
        write()
    }
    /// The first list that can scroll down
    @discardableResult private func scroll(_ view: NSView?, _ to: Double) -> Bool {
        guard let view else { return false }
        if let s = view as? NSScrollView, let page = s.documentView, page.frame.height > s.contentSize.height + 1 { page.scroll(NSPoint(x: 0, y: to)); return true }
        return view.subviews.contains { scroll($0, to) }
    }
    private func write() {
        let m = app.model!
        let state: [String: Any] = ["windowNumber": app.window?.windowNumber ?? 0, "visible": app.window?.isVisible ?? false, "asking": app.window?.attachedSheet != nil, "section": m.section.rawValue, "detail": m.detail ?? "",
            "busy": m.busy.mapValues { "\($0)" }, "toast": m.toast?.text ?? "", "problem": m.problem ?? "", "installed": m.installed.mapValues { "\($0.version) \($0.isOurs ? "ours" : "found") \($0.app?.path ?? "-")" },
            "updates": m.updates.map(\.id), "store": m.storeUpdate ?? ""]
        try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]).write(to: URL(filePath: folder + "/state.json"), options: .atomic)
    }
}
#endif
