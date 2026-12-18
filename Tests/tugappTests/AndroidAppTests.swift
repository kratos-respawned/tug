import Testing
@testable import tugapp
import TugCore

struct AndroidAppTests {
    private let settingsLauncher: [String: Any] = [
        AppLauncher.androidKey: true, AppLauncher.machineKey: "android",
        AppLauncher.desktopKey: "com.android.settings/com.android.settings.Settings",
    ]

    @Test func `an Android launcher names the app its Dock icon starts again`() {
        let app = AndroidApp(launcher: settingsLauncher)
        #expect(app == AndroidApp(instance: "android", component: "com.android.settings/com.android.settings.Settings"))
        #expect(app?.appId == "waydroid.com.android.settings")
    }

    @Test func `a Linux launcher has no Android app to start again`() {
        #expect(AndroidApp(launcher: [AppLauncher.machineKey: "alpine", AppLauncher.desktopKey: "foot"]) == nil)
        #expect(AndroidApp(launcher: [:]) == nil)
    }

    @Test func `an Android app's host quits with its last window, a Linux one stays`() {
        #expect(AndroidApp.quitsWithItsLastWindow(claim: "waydroid.com.android.settings"))
        #expect(!AndroidApp.quitsWithItsLastWindow(claim: "foot"))
        #expect(!AndroidApp.quitsWithItsLastWindow(claim: nil))
    }
}
