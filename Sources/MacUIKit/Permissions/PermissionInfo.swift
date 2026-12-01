import Foundation

public enum PermissionInstructions {
    public static let text = """
    macui never prompts for permission and never changes TCC. \
    Grant both capabilities to the program that launches macui before you inspect or drive UI.

    Accessibility (required for apps, tree, find, press, set-value, focus, menu, key, and wait):
    1. Open System Settings → Privacy & Security → Accessibility.
    2. Turn on Terminal.app, or the macui binary if you run it outside Terminal. \
    Use the + button if it is missing. `swift build --show-bin-path` prints the directory that contains the binary.
    3. Quit and reopen Terminal so the grant applies.

    Screen Recording (required for screenshot):
    1. Open System Settings → Privacy & Security → Screen Recording.
    2. Turn on the same Terminal.app or macui binary.
    3. Quit and reopen Terminal.

    If macOS itself shows an approval dialog, leave it for a person. macui will refuse to click it.
    """
}
