import SwiftUI

@main
struct MacRemoteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()
    @State private var isAddingDevice = false

    var body: some Scene {
        Window("MacRemote", id: MainView.windowID) {
            MainView(model: model, isAddingDevice: $isAddingDevice)
        }
        .windowResizability(.contentSize)

        MenuBarExtra("MacRemote", systemImage: isConnected ? "display.and.arrow.down" : "display") {
            MenuView(model: model, isAddingDevice: $isAddingDevice)
        }
        .menuBarExtraStyle(.window)
    }

    private var isConnected: Bool {
        if case .connected = model.state { true } else { false }
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Closing the window keeps MacRemote running in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// The quick controls in the menu bar.
private struct MenuView: View {
    let model: AppModel
    @Binding var isAddingDevice: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "display")
                    .font(.title2)
                    .foregroundStyle(model.isOn ? .white : .secondary)
                    .frame(width: 40, height: 40)
                    .background(model.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("MacRemote").font(.headline)
                    Text(model.state.title).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                PowerSwitch(model: model)
            }
            Divider()
            if case .failed(let problem) = model.state { ProblemView(problem: problem) }
            ForEach(model.devices.devices) { device in
                DeviceRow(model: model, device: device)
            }
            if model.isOn {
                Button {
                    isAddingDevice = true
                    openMainWindow()
                } label: {
                    Label("Add a Device", systemImage: "plus").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
            }
            ScreenSharingReminder(model: model)
            Divider()
            HStack {
                Button("Open MacRemote", action: openMainWindow)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: 320)
        .checksScreenSharing(model)
    }

    private func openMainWindow() {
        openWindow(id: MainView.windowID)
        NSApplication.shared.activate()
    }
}
