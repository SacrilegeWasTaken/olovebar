import AppKit

@MainActor
final class AccessoryActivation {
    static let shared = AccessoryActivation()

    private var leases = 0
    private var restoresProhibited = false

    private init() {}

    func acquire() {
        if leases == 0, NSApp.activationPolicy() == .prohibited {
            restoresProhibited = NSApp.setActivationPolicy(.accessory)
        }
        leases += 1
    }

    func release() {
        guard leases > 0 else { return }
        leases -= 1
        guard leases == 0 else { return }
        if restoresProhibited, NSApp.activationPolicy() == .accessory {
            NSApp.setActivationPolicy(.prohibited)
        }
        restoresProhibited = false
    }
}
