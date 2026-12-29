import SwiftUI

@main
struct MacRemoteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()
    @State private var sheet: MainView.Sheet?

    var body: some Scene {
        Window("MacRemote", id: MainView.windowID) {
            MainView(model: model, sheet: $sheet)
        }
        .windowResizability(.contentSize)

        MenuBarExtra("MacRemote", systemImage: isConnected ? "display.and.arrow.down" : "display") {
            MenuView(model: model, sheet: $sheet)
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
    @Binding var sheet: MainView.Sheet?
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
            if model.displayUnavailable {
                Label("Using Mirror Mac. Retry Extended Desktop in the main window.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
            }
            if model.isOn {
                if model.canReconnect { sheetButton("Reconnect", icon: "qrcode", opens: .reconnect) }
                sheetButton("Add a Device", icon: "plus", opens: .addDevice)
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

    private func sheetButton(_ title: String, icon: String, opens newSheet: MainView.Sheet) -> some View {
        Button {
            sheet = newSheet
            openMainWindow()
        } label: {
            Label(title, systemImage: icon).frame(maxWidth: .infinity)
        }
        .controlSize(.large)
    }

    private func openMainWindow() {
        openWindow(id: MainView.windowID)
        NSApplication.shared.activate()
    }
}
