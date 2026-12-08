import Foundation

/// Fixed limits for inspection. These are not safety policy.
/// `SafetyGuard` does not read them, and they never skip a mutating action
/// that the guard has allowed. A failed or truncated read is reported.
public enum MacUIDefaults {
    /// Git-derived version; stamped by scripts/version.ts --write-swift before each build.
    public static let version = MacUIGeneratedVersion.version
    /// Default depth for `macui tree` when `--depth` is omitted.
    public static let treeDepth = 6
    /// How many levels mutating commands and `find` read.
    public static let actionSearchDepth = 32
    public static let maxNodes = 8_000
    public static let waitTimeoutSeconds = 10.0
    /// Fixed poll interval for `wait`. There is no jitter.
    public static let waitPollNanoseconds: UInt64 = 200_000_000
    public static let maxOverlayMarkers = 100
}
