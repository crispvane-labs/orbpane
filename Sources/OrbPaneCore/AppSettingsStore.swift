import Foundation

@MainActor
public final class AppSettingsStore: ObservableObject {
    public static let defaultStorageKey = "com.crispvanelabs.orbpane.appSettings.v1"

    @Published public var settings: AppSettings {
        didSet {
            if settings != oldValue {
                save()
            }
        }
    }

    private let defaults: UserDefaults
    private let storageKey: String

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = AppSettingsStore.defaultStorageKey
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.settings = Self.load(from: defaults, key: storageKey)
    }

    public func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(settings) else { return }
        defaults.set(data, forKey: storageKey)
    }

    public func resetToDefaults() {
        settings = AppSettings()
        save()
    }

    public static func load(from defaults: UserDefaults, key: String) -> AppSettings {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }
}
