import notify

/// Controls Face ID in the simulator, like the Features menu of the Simulator app.
enum SimulatedFaceID {
    static func setEnrolled(_ isEnrolled: Bool) {
        let name = "com.apple.BiometricKit.enrollmentChanged"
        var token: Int32 = 0
        notify_register_check(name, &token)
        notify_set_state(token, isEnrolled ? 1 : 0)
        notify_post(name)
        notify_cancel(token)
    }

    static func present(matching: Bool) {
        notify_post("com.apple.BiometricKit_Sim.pearl." + (matching ? "match" : "nomatch"))
    }
}
