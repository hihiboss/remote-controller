import LocalAuthentication

/// Asks for Face ID, or the passcode when Face ID is not possible.
enum OwnerCheck {
    /// `false` on an iPhone without a passcode.
    static var isAvailable: Bool {
        #if DEBUG
        // The simulator always acts as if it had one.
        if UserDefaults.standard.bool(forKey: "hasNoPasscode") { return false }
        #endif
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    static func confirm(_ reason: String) async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
