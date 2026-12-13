import Foundation

/// CoreWidgets Pro status, written by the app and read by the widget extension through the App Group.
enum ProShare {
    private static var defaults: UserDefaults? { CoreSnapshot.groupID.flatMap { UserDefaults(suiteName: $0) } }
    static func write(_ value: Bool) { defaults?.set(value, forKey: "core-pro") }
    static func read() -> Bool {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["CORE_PRO"] {
        case "1": return true
        case "0": return false
        default: break
        }
        #endif
        return defaults?.bool(forKey: "core-pro") ?? false
    }
}
