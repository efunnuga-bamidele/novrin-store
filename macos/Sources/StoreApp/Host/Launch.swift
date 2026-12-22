import AppKit
import NovrinKit
import StoreCore

/// Which home folder and which store the app works with.
struct Launch: Sendable {
    static let bundleID = "org.novrin.store.desktop"
    let places: Places, site: URL
    /// A test copy on a made-up home: it changes nothing outside that folder. Debug builds only.
    let isTrial: Bool

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        var home = URL(filePath: NSHomeDirectory()), applications = URL(filePath: "/Applications"), site = URL(string: "https://efunnuga-bamidele.github.io/novrin-store/")!
        var support = URL.applicationSupportDirectory.appending(path: "Novrin Store"), temporary = FileManager.default.temporaryDirectory.appending(path: "novrin-store"), isTrial = false
        #if DEBUG
        // `build-app.sh` looks for this name: a release build has none of it.
        if let made = environment["NOVRIN_STORE_TRIAL_HOME"], !made.isEmpty {
            home = URL(filePath: made); applications = home.appending(path: "System Applications"); support = home.appending(path: "Support"); temporary = home.appending(path: "Temporary"); isTrial = true
        }
        if let other = environment["NOVRIN_STORE_TRIAL_SITE"].flatMap(URL.init) { site = other }
        #endif
        places = Places(home: home, applications: applications, support: AppFolder(url: support), temporary: temporary)
        self.site = site; self.isTrial = isTrial
    }

    /// Whether macOS opened the app at login rather than a person. Ask while the app is starting.
    static func wasAtLogin(_ event: NSAppleEventDescriptor?) -> Bool {
        event?.eventID == kAEOpenApplication && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}

/// One copy of the app per support folder. The lock goes when the process does, however it ends.
struct InstanceLock {
    static let show = Notification.Name("org.novrin.store.show")
    private let file: Int32
    /// Nil when another copy has it.
    init?(_ folder: AppFolder) {
        try? folder.create()
        file = open(folder.file("instance.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        // A folder that cannot be written must not keep the app from opening.
        if file >= 0, flock(file, LOCK_EX | LOCK_NB) != 0, errno == EWOULDBLOCK { close(file); return nil }
    }
}
