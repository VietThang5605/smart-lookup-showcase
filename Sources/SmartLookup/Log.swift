import os

enum Log {
    /// Storage errors name tables and columns, never stored text.
    static func storage(_ error: any Error) {
        Logger(subsystem: "local.smartlookup.app", category: "storage")
            .error("Storage failed: \(String(describing: error), privacy: .public)")
    }
}
