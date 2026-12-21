import AppKit
import LocalAuthentication

/// Asks for Touch ID (or the Mac password) before Jockey uses a saved password.
/// One approval is reused for `window` seconds; sleep or screen lock clears it.
/// This gate is enforced by Jockey: the Keychain item itself is unchanged.
@MainActor
final class PasswordGate {
    static let shared = PasswordGate()
    nonisolated static let settingKey = "security.touchID"
    nonisolated static let window: TimeInterval = 5 * 60

    /// On unless the person turned it off in Settings.
    static var enabled: Bool {
        UserDefaults.standard.object(forKey:settingKey) as? Bool ?? true
    }

    private var approvedAt: Date?
    private var inFlight: Task<Bool,Never>?
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(center.addObserver(forName:name,object:nil,queue:.main) { _ in
                MainActor.assumeIsolated { PasswordGate.shared.forget() }
            })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName:NSNotification.Name("com.apple.screenIsLocked"),object:nil,queue:.main) { _ in
            MainActor.assumeIsolated { PasswordGate.shared.forget() }
        })
    }

    /// True when an approval at `approvedAt` still covers `now`.
    nonisolated static func isFresh(approvedAt: Date?, now: Date, window: TimeInterval = PasswordGate.window) -> Bool {
        guard let approvedAt else { return false }
        let age = now.timeIntervalSince(approvedAt)
        return age >= 0 && age < window
    }

    func forget() { approvedAt = nil }

    /// Returns true when the person approves, or when the gate is off or still fresh.
    /// Concurrent callers share one prompt.
    func authorize(_ reason: String) async -> Bool {
        guard Self.enabled else { return true }
        if Self.isFresh(approvedAt:approvedAt,now:Date()) { return true }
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
        if approved { approvedAt = Date() }
        return approved
    }
}
