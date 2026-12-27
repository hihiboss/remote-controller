import LocalAuthentication

/// Asks for Face ID, or the passcode when Face ID is not possible.
enum OwnerCheck {
    /// `false` on an iPhone without a passcode.
    static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    static func confirm(_ reason: String) async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
