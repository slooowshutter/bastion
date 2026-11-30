import Foundation

// Card A944. Where the stores of the Settings pages keep their values: the person's defaults in the real app, and
// memory only anywhere else, as the command bar's memory does (`PaletteController.appDefaults`). A test, `swift run`,
// the fixture and a try with `--root` then write nothing to the person's settings and leave no file in
// ~/Library/Preferences.

enum SettingsDefaults {
    /// The app's defaults when this is the app bundle run as itself; else defaults in memory, new at each call.
    static func app(arguments: [String] = CommandLine.arguments, bundlePath: String = Bundle.main.bundlePath) -> UserDefaults {
        let real = bundlePath.hasSuffix(".app") && !arguments.contains("--fixture") && !arguments.contains("--root")
        return real ? .standard : MemoryDefaults()
    }
}

/// Defaults that live in this object only: read and written as `UserDefaults`, never saved and never read from
/// another domain. Every read and write a page's store makes goes through these methods.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]

    override func object(forKey defaultName: String) -> Any? {
        values[defaultName]
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        values[defaultName] = value
    }

    override func set(_ value: Bool, forKey defaultName: String) {
        set(value as Any, forKey: defaultName)
    }

    override func removeObject(forKey defaultName: String) {
        set(nil as Any?, forKey: defaultName)
    }

    override func string(forKey defaultName: String) -> String? {
        object(forKey: defaultName) as? String
    }

    override func bool(forKey defaultName: String) -> Bool {
        object(forKey: defaultName) as? Bool ?? false
    }
}
