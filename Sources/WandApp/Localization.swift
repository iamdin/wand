import Foundation

/// Looks up a UI string. English is the source language (the key itself); translations live in
/// Packaging/Localization/<lang>.lproj/Localizable.strings and are copied into the app bundle.
func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}
