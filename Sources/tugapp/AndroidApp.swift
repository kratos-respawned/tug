import TugCore

// An Android app as its launcher names it: the instance it runs in and the activity that starts it.
struct AndroidApp: Equatable {
    let instance: String
    let component: String

    init(instance: String, component: String) {
        self.instance = instance
        self.component = component
    }

    init?(launcher info: [String: Any]) {
        guard info[AppLauncher.androidKey] as? Bool == true, let instance = info[AppLauncher.machineKey] as? String,
              let component = info[AppLauncher.desktopKey] as? String
        else { return nil }
        self.init(instance: instance, component: component)
    }

    // Waydroid names each app's windows after its package.
    var appId: String { "waydroid." + component.prefix { $0 != "/" } }

    // Closing an Android app's window ends its task, so its host has nothing left to show. A Linux program may
    // open another window, so its host stays.
    static func quitsWithItsLastWindow(claim: String?) -> Bool {
        claim?.hasPrefix("waydroid.") == true
    }
}
