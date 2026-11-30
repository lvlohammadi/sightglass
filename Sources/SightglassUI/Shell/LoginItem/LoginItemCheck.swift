import Foundation
import ServiceManagement

/// `Sightglass --check-login-item`: registers this copy as a login item, unregisters it again,
/// and prints the system's state after each step, one line each, then exits. No window, no
/// menu bar item. It proves the round trip with the real service and leaves nothing behind;
/// it exits 1 if the copy is still registered at the end.
public enum LoginItemCheck {
    public static func run() -> Never {
        let service = SMAppService.mainApp
        func line(_ step: String, _ error: Error? = nil) {
            let status: String = switch service.status {
            case .enabled: "enabled"
            case .notRegistered: "notRegistered"
            case .requiresApproval: "requiresApproval"
            case .notFound: "notFound"
            @unknown default: "unknown"
            }
            print("\(step): \(status)" + (error.map { " (error: \($0.localizedDescription))" } ?? ""))
        }
        line("before")
        do { try service.register(); line("after register") } catch { line("after register", error) }
        do { try service.unregister(); line("after unregister") } catch { line("after unregister", error) }
        exit(service.status == .enabled || service.status == .requiresApproval ? 1 : 0)
    }
}
