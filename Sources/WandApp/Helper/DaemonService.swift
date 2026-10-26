import Foundation
import ServiceManagement

/// The root helper, registered from the app bundle via SMAppService. Contract with the helper
/// session: label dev.vibest.wand.helper, plist Contents/Library/LaunchDaemons/dev.vibest.wand.helper.plist,
/// BundleProgram Contents/MacOS/wand-helper. Verified under ad-hoc signing on macOS 26.3:
/// the first register() returns "Operation not permitted" and status becomes requiresApproval
/// until the user enables the app under Login Items & Extensions.
enum DaemonService {
    static let plistName = "dev.vibest.wand.helper.plist"
    private static var service: SMAppService { .daemon(plistName: plistName) }

    static var status: SMAppService.Status { service.status }

    static var statusText: String {
        switch status {
        case .enabled: return "已启用"
        case .requiresApproval: return "等待批准（登录项与扩展）"
        case .notRegistered: return "未注册"
        case .notFound: return "应用包内缺少服务文件"
        @unknown default: return "未知"
        }
    }

    /// Registers and, when the system wants the user's approval, opens the Login Items pane.
    static func register() {
        do {
            try service.register()
            AppLog.write("daemon register ok status=\(status.rawValue)")
        } catch {
            AppLog.write("daemon register error=\(error) status=\(status.rawValue)")
        }
        if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    static func openSettings() { SMAppService.openSystemSettingsLoginItems() }

    static func unregister() {
        do {
            try service.unregister()
            AppLog.write("daemon unregister ok")
        } catch {
            AppLog.write("daemon unregister error=\(error)")
        }
    }

    /// launchd keeps the plist it loaded at registration; after the bundle changes, re-register.
    static func reregister() {
        unregister()
        register()
    }

    private static var lastAttempt = Date.distantPast
    private static var lastRetryError = ""

    /// Called from the status refresh loop. Registers (at most every 5 s) while the daemon is not
    /// enabled, so the app recovers by itself once the user approves it in Login Items.
    static func registerIfNeeded() {
        guard status != .enabled, Date().timeIntervalSince(lastAttempt) > 5 else { return }
        lastAttempt = Date()
        do {
            try service.register()
            AppLog.write("daemon register ok status=\(status.rawValue)")
        } catch {
            // Expected every 5 s until the user approves in Login Items; log each distinct error once.
            let text = "\(error) status=\(status.rawValue)"
            if text != lastRetryError {
                lastRetryError = text
                AppLog.write("daemon register retry error=" + text)
            }
        }
    }
}
