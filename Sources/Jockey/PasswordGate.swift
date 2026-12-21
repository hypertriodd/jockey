import AppKit
import LocalAuthentication

/// Asks for Touch ID (or the Mac password) every time Jockey is about to use a saved
/// password. Requests made while a prompt is already open share that prompt, because
/// macOS shows one authentication dialog at a time.
/// This gate is enforced by Jockey: the Keychain item itself is unchanged.
@MainActor
final class PasswordGate {
    static let shared = PasswordGate()
    nonisolated static let settingKey = "security.touchID"

    /// On unless the person turned it off in Settings.
    static var enabled: Bool {
        UserDefaults.standard.object(forKey:settingKey) as? Bool ?? true
    }

    private var inFlight: Task<Bool,Never>?

    /// Returns true when the person approves, or when the gate is off.
    func authorize(_ reason: String) async -> Bool {
        guard Self.enabled else { return true }
        if let inFlight { return await inFlight.value }
        let task = Task { @MainActor () -> Bool in
            let context = LAContext()
            context.localizedFallbackTitle = "Use Password"
            var error: NSError?
            // deviceOwnerAuthentication: Touch ID when available, otherwise the Mac password.
            guard context.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error) else { return false }
            do { return try await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:reason) }
            catch { return false }
        }
        inFlight = task
        let approved = await task.value
        inFlight = nil
        return approved
    }
}
