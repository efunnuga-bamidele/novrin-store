import AppKit

/// Questions with a safe answer: Return and Escape both mean Cancel.
@MainActor enum Ask {
    static func alert(_ message: String, _ detail: String, _ button: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = message; alert.informativeText = detail; alert.alertStyle = .warning
        alert.addButton(withTitle: button).keyEquivalent = ""
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        return alert
    }
    static func confirm(_ message: String, _ detail: String, _ button: String, on window: NSWindow?) async -> Bool {
        guard let window else { return false }
        let alert = alert(message, detail, button)
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53, event.window === alert.window else { return event }
            alert.buttons[1].performClick(nil)
            return nil
        }
        defer { if let escape { NSEvent.removeMonitor(escape) } }
        window.deminiaturize(nil)
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }
}
