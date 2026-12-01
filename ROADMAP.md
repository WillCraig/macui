# Roadmap

`macui` 0.1 is a library, a CLI, a mockable safety guard, and a small demo. The live Accessibility backend exists and has not been verified on a Mac from this environment. These are the next slices, in the order they unlock real use.

## Confirm the live backend on a Mac

Build `macui` and `MacUIDemo` on macOS 14+, grant Accessibility and Screen Recording by hand, and run the steps in the README. Fix whatever the accessibility tree, menu walk, or key posting actually does. Record which System Settings panes and SecurityAgent dialogs the current catalogs catch, and which wording they miss, by extending the lists in `SafetyGuard.swift` rather than adding a second check.

## Element-numbered screenshots for a vision model

`--overlay` already asks for numbered boxes. The coordinate conversion from an accessibility frame to the captured image is an unverified assumption (`OverlayGeometry.axTopLeft`). On a Mac, capture a known window, compare each box to the control it names, and correct the origin. Cap and truncation behavior should stay explicit in the JSON so a model can tell when a number was not drawn.

## MCP wrapper

Expose the existing commands as an MCP server that a desktop agent can call: the read commands, the five mutating commands, `screenshot` with overlay numbers, and `safety-rules`. The server should pass each mutating call through `UIDriver` unchanged. A block stays exit 3 with the same stderr text. The wrapper must not add a bypass, a retry, or a second classifier.

## Recording and replay

Record a session as the same JSON `macui run` already executes: app, query or path, and the action. Replay goes through `ScriptRunner`. Recording should store the safety decision that was made, not a way to skip it. Secure field values are not recorded.

## Xcode build-button flows

Drive a normal Xcode control that is not an approval: select a scheme target in the toolbar, press the build button, and read the report navigator. The `approvalDialog` rule already refuses an Xcode sheet that asks about an agent or MCP. A build flow has to keep using that rule. It must not press an agent-approval or permission dialog to "get the build through".
