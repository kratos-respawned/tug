import Foundation

enum StubAndroid {
    static let instances: [AndroidInstance] = [
        AndroidInstance(name: "android", state: .running, adbPort: 15565, memory: 1_352 << 20),
        AndroidInstance(name: "pixel-test", state: .frozen, adbPort: 15566, memory: 88 << 20),
        AndroidInstance(name: "clean", state: .stopped, adbPort: 15567),
    ]

    static let apps: [AndroidApp] = [
        app("Files", in: "android"), app("Settings", in: "android"), app("Camera", in: "android"), app("Kiosk", in: "android"),
        app("GMS test", in: "android"), app("Settings", in: "pixel-test"), app("Files", in: "pixel-test"), app("Chat", in: "pixel-test"),
    ]

    static let worstCaseInstances: [AndroidInstance] = [
        AndroidInstance(name: "an-android-named-thirty-one-char", state: .running, adbPort: 65_535, memory: 14_900 << 20),
        AndroidInstance(name: "a", state: .thawing, adbPort: 0),
        AndroidInstance(name: "no-adb", state: .frozen, adbPort: 0, memory: 1 << 20),
    ]

    static let worstCaseApps: [AndroidApp] = (1...40).map { number in
        let names = [1: "An app whose label is far too long to fit under any icon in a grid", 2: "設定", 3: "🎮 Games", 4: "W"]
        return app(names[number] ?? "App \(number)", in: "an-android-named-thirty-one-char")
    }

    static func defaultApps(in instance: AndroidInstance.ID) -> [AndroidApp] {
        [app("Files", in: instance), app("Settings", in: instance)]
    }

    static func app(_ name: String, in instance: AndroidInstance.ID) -> AndroidApp {
        AndroidApp(name: name, instance: instance, launcher: URL.homeDirectory.appending(path: "Applications/Tug Apps/\(instance) \(name).app"))
    }
}
