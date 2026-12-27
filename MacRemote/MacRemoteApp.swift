import SwiftUI

@main
struct MacRemoteApp: App {
    @State private var model = AppModel()
    // Kept here, so that closing the menu does not lose the place in the setup.
    @State private var page = MenuPage.devices

    var body: some Scene {
        MenuBarExtra("MacRemote", systemImage: isConnected ? "display.and.arrow.down" : "display") {
            MenuView(model: model, page: $page)
        }
        .menuBarExtraStyle(.window)
    }

    private var isConnected: Bool {
        if case .connected = model.state { true } else { false }
    }
}

enum MenuPage {
    case devices, certificate, code
}

private struct MenuView: View {
    let model: AppModel
    @Binding var page: MenuPage

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Divider()
            if case .failed(let problem) = model.state { ProblemView(problem: problem) }
            switch page {
            case .devices: DevicesView(model: model, page: $page)
            case .certificate: CertificateStep(model: model, page: $page)
            case .code: CodeStep(model: model, page: $page)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: 320)
        .onChange(of: model.state) {
            // Finished, or no longer possible.
            if model.state != .ready { page = .devices }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "display")
                .font(.title2)
                .foregroundStyle(model.isOn ? .white : .secondary)
                .frame(width: 40, height: 40)
                .background(model.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("MacRemote").font(.headline)
                Text(status).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Toggle("MacRemote", isOn: Binding(
                get: { model.isOn },
                set: { on in Task { await model.setOn(on) } }))
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(model.isBusy)
        }
    }

    private var status: String {
        switch model.state {
        case .off: "Off"
        case .ready: "On"
        case .connected: "In use"
        case .failed: "Needs attention"
        }
    }
}

/// Says what is wrong and offers the one thing that fixes it.
private struct ProblemView: View {
    let problem: AppModel.Problem

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            if let settings {
                Link(settings.title, destination: settings.url)
            }
        }
    }

    private var message: String {
        switch problem {
        case .outdatedSystem: "This macOS version has a Screen Sharing security flaw. Update macOS first."
        case .screenSharingOff: "Turn on Screen Sharing, then switch MacRemote on again."
        case .listenerStopped: "MacRemote stopped unexpectedly. Switch it on again."
        case .other(let text): text
        }
    }

    private var settings: (title: String, url: URL)? {
        switch problem {
        case .outdatedSystem:
            ("Open Software Update…",
             URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")!)
        case .screenSharingOff:
            ("Open Sharing Settings…",
             URL(string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension")!)
        case .listenerStopped, .other: nil
        }
    }
}

// MARK: - Devices

private struct DevicesView: View {
    let model: AppModel
    @Binding var page: MenuPage

    var body: some View {
        if model.devices.devices.isEmpty {
            Text(model.isOn
                ? "Add your iPhone or iPad to use this Mac from it."
                : "Switch on to use this Mac from your iPhone or iPad.")
                .foregroundStyle(.secondary)
        }
        ForEach(model.devices.devices) { device in
            DeviceRow(model: model, device: device)
        }
        if model.isOn {
            Button { page = .certificate } label: {
                Label("Add a Device", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
        }
        Divider()
        HStack {
            Text("Screen Sharing stays on when MacRemote is off.")
                .font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("Quit") { NSApplication.shared.terminate(nil) }
        }
    }
}

private struct DeviceRow: View {
    let model: AppModel
    let device: Device

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.name.hasPrefix("iPad") ? "ipad" : "iphone")
                .font(.title2)
                .frame(width: 28)
                .foregroundStyle(isConnected ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                if isConnected {
                    Text("Connected").font(.caption).foregroundStyle(.green)
                } else {
                    Text("Last used \(device.lastUsed, format: .relative(presentation: .named))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if isConnected {
                Button("Disconnect") { Task { await model.disconnect() } }
            }
            Menu {
                // A submenu, so that one stray click cannot remove a device.
                Menu("Remove") {
                    Button("Remove \(device.name)", role: .destructive) {
                        Task { await model.remove(device) }
                    }
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private var isConnected: Bool { model.state == .connected(device.id) }
}
