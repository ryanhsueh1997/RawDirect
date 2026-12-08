import Foundation

/// Lightweight localization helper backed by native iOS `.lproj/Localizable.strings`
/// (automatically follows the user's iPhone system language / per-app iOS Settings language).
nonisolated func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}

nonisolated func LF(_ key: String, _ args: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), locale: Locale.current, arguments: args)
}
