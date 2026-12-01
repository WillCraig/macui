#if os(macOS)
import ApplicationServices
import CoreGraphics
import Foundation

enum PermissionProbe {
    /// Reads the current grants. Does not prompt and does not write TCC.
    /// `AXIsProcessTrusted` is the no-prompt check. `CGPreflightScreenCaptureAccess`
    /// is the no-prompt screen-recording check.
    static func report() -> PermissionReport {
        let accessibility: PermissionState = AXIsProcessTrusted() ? .granted : .notGranted
        let screen: PermissionState = CGPreflightScreenCaptureAccess() ? .granted : .notGranted
        return PermissionReport(
            accessibility: accessibility,
            screenRecording: screen,
            instructions: PermissionInstructions.text,
            promptsOrModifiesTCC: false,
            probe: "AXIsProcessTrusted + CGPreflightScreenCaptureAccess"
        )
    }
}
#endif
