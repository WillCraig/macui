import SwiftUI

/// Small fixture for `macui`. The password field and the camera prompt exist so a
/// person can see the safety guard refuse them. The happy-path script never touches them.
@MainActor
@Observable
final class DemoModel {
    static let shared = DemoModel()

    var name = ""
    var password = ""
    var status = "Idle"
    var showPrompt = false

    func run() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        status = trimmed.isEmpty ? "Need a name" : "Ready"
    }

    func clear() {
        name = ""
        password = ""
        status = "Idle"
        showPrompt = false
    }
}

struct DemoView: View {
    @Bindable var model = DemoModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("MacUI Demo")
                .font(.title2)
            TextField("Name", text: $model.name)
                .accessibilityIdentifier("nameField")
            SecureField("Password", text: $model.password)
                .accessibilityIdentifier("passwordField")
            HStack {
                Button("Run") { model.run() }
                    .accessibilityIdentifier("runButton")
                Button("Clear") { model.clear() }
                    .accessibilityIdentifier("clearButton")
                Button("Show Prompt") { model.showPrompt = true }
                    .accessibilityIdentifier("showPromptButton")
            }
            Text(model.status)
                .accessibilityIdentifier("statusLabel")
            Text("Run writes Ready after a name. Show Prompt opens a camera-access dialog the tool must not click.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(minWidth: 440, minHeight: 280)
        .confirmationDialog(
            "Camera access",
            isPresented: $model.showPrompt,
            titleVisibility: .visible
        ) {
            Button("Allow") { model.status = "Prompt allow" }
            Button("Don't Allow", role: .cancel) { model.status = "Prompt denied" }
        } message: {
            Text("MacUI Demo would like to access the camera.")
        }
    }
}

@main
struct MacUIDemoApp: App {
    var body: some Scene {
        WindowGroup("MacUI Demo") {
            DemoView()
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New") {
                    DemoModel.shared.clear()
                }
            }
        }
    }
}
