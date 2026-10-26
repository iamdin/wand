import AppKit
import ApplicationServices

enum Accessibility {
    static let promptedDefaultsKey = "accessibilityPromptShown"

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt once; later calls just report the current state.
    @discardableResult
    static func requestIfNeeded() -> Bool {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    }

    /// First click shows the system prompt. A later click opens Settings, so the two are not stacked.
    static func ask() {
        if isTrusted { return }
        if UserDefaults.standard.bool(forKey: promptedDefaultsKey) {
            openSettings()
        } else {
            UserDefaults.standard.set(true, forKey: promptedDefaultsKey)
            requestIfNeeded()
        }
    }

    static func openSettings() {
        SystemSettings.open(OnboardingPlan.accessibilitySettingsURL)
    }
}
