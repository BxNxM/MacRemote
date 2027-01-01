import SwiftUI

/// The main window: the switch, the devices and the setup of a new one.
struct MainView: View {
    static let windowID = "main"

    @Bindable var model: AppModel
    @Binding var sheet: Sheet?

    enum Sheet: Identifiable {
        case addDevice, reconnect
        var id: Self { self }
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(20)
            Divider()
            displaySettings.padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            if case .failed(let problem) = model.state {
                ProblemView(problem: problem)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                Divider()
            }
            devices.frame(height: 260)
            Divider()
            footer.padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(width: 460)
        .checksScreenSharing(model)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .addDevice: AddDeviceView(model: model)
            case .reconnect: ReconnectView(model: model)
            }
        }
        .onChange(of: model.state) {
            // The device is connected, or connecting is no longer possible.
            if model.state != .ready { sheet = nil }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("MacRemote").font(.title2.bold())
                Text(model.state.title).foregroundStyle(.secondary)
            }
            Spacer()
            PowerSwitch(model: model).controlSize(.large)
        }
    }

    private var displaySettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Display", selection: $model.displayMode) {
                Text("Mirror Mac").tag(AppModel.DisplayMode.mirror)
                Text("Extended Desktop").tag(AppModel.DisplayMode.extended)
            }
            .pickerStyle(.segmented)
            if model.displayUnavailable {
                HStack {
                    Label("Using Mirror Mac. The extra display is unavailable.", systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button("Retry", action: model.applyDisplayMode)
                }
                .font(.caption)
            } else {
                Text(model.displayMode == .extended
                     ? "Keeps a second display between sessions. Turning MacRemote off removes it and may rearrange windows."
                     : "Shares the existing Mac desktop. Your device scales the picture to fit its screen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(model.isBusy)
    }

    @ViewBuilder private var devices: some View {
        if model.devices.devices.isEmpty {
            ContentUnavailableView(
                "No Devices",
                systemImage: "ipad.and.iphone",
                description: Text(model.isOn
                    ? "Add an iPhone, iPad or another Mac to get started."
                    : "Switch on to connect from an iPhone, iPad or another Mac."))
        } else {
            List(model.devices.devices) { device in
                DeviceRow(model: model, device: device).padding(.vertical, 4)
            }
        }
    }

    private var footer: some View {
        HStack {
            ScreenSharingStatus(model: model)
            Spacer()
            if model.canReconnect {
                Button("Reconnect", systemImage: "qrcode") { sheet = .reconnect }
            }
            Button("Add a Device", systemImage: "plus") { sheet = .addDevice }
                .buttonStyle(.borderedProminent)
                .disabled(!model.isOn)
        }
    }
}

// MARK: - Shared with the menu bar

struct PowerSwitch: View {
    let model: AppModel

    var body: some View {
        Toggle("MacRemote", isOn: Binding(
            get: { model.isOn },
            set: { on in Task { await model.setOn(on) } }))
            .toggleStyle(.switch)
            .labelsHidden()
            .disabled(model.isBusy)
    }
}

/// Screen Sharing is a separate way in, so this shows whether it is open to other devices.
struct ScreenSharingStatus: View {
    let model: AppModel
    @State private var showsProtection = false

    var body: some View {
        if model.isScreenSharingOn {
            VStack(alignment: .leading, spacing: 4) {
                if !model.isOn {
                    Text("Screen Sharing is still on.").foregroundStyle(.secondary)
                    Link(sharingSettings.title, destination: sharingSettings.url)
                }
                HStack(spacing: 4) {
                    Image(systemName: protection.icon)
                        .foregroundStyle(protection.color)
                        .accessibilityHidden(true)
                    Button("VNC Protection: \(protection.title)…") { showsProtection = true }
                        .buttonStyle(.link)
                }
                .popover(isPresented: $showsProtection) { VNCProtectionView(model: model) }
            }
            .font(.caption)
        }
    }

    private var protection: (title: String, icon: String, color: Color) {
        switch model.isVNCProtected {
        case true?: ("On", "checkmark.shield.fill", .green)
        case false?: ("Off", "exclamationmark.shield.fill", .orange)
        case nil: ("Unknown", "questionmark.circle", .secondary)
        }
    }
}

/// Offers the command that changes the protection, because the sandboxed app may not run it.
private struct VNCProtectionView: View {
    let model: AppModel
    @State private var copied: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("VNC Protection").font(.headline)
            Text("When on, other devices cannot connect to Screen Sharing directly. MacRemote keeps working.")
            // Both commands if the current setting is unknown.
            ForEach([true, false].filter { $0 != model.isVNCProtected }, id: \.self) { on in
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: command(on))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary, in: .rect(cornerRadius: 6))
                    Button(copied == on ? "Copied" : on ? "Copy Turn On Command" : "Copy Turn Off Command") {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        copied = pasteboard.setString(command(on), forType: .string) ? on : nil
                    }
                }
            }
            Text("Run it in Terminal with an administrator password, then come back here.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: 340)
        .task { await model.checkScreenSharing() }
    }

    private func command(_ on: Bool) -> String {
        "sudo defaults write /Library/Preferences/com.apple.RemoteManagement.plist VNCOnlyLocalConnections -bool \(on ? "yes" : "no")"
    }
}

extension View {
    /// Checks again when the state changes and when the user comes back from Settings.
    func checksScreenSharing(_ model: AppModel) -> some View {
        task(id: model.state) { await model.checkScreenSharing() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await model.checkScreenSharing() }
            }
    }
}

private let sharingSettings = (
    title: "Open Sharing Settings…",
    url: URL(string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension")!)

extension AppModel.State {
    var title: String {
        switch self {
        case .off: "Off"
        case .ready: "On"
        case .connected: "In use"
        case .failed: "Needs attention"
        }
    }
}

/// Says what is wrong and offers the one thing that fixes it.
struct ProblemView: View {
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
        case .screenSharingOff: sharingSettings
        case .listenerStopped, .other: nil
        }
    }
}

struct DeviceRow: View {
    let model: AppModel
    let device: Device
    @State private var renaming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            deviceControls
            if isConnected, let sample = model.stream {
                let latency = sample.roundTripMS.map { "\($0) ms" } ?? "— ms"
                Text("\(latency) · \(sample.report.bandwidth) · \(sample.report.fps) fps")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .padding(.leading, 38)
            }
        }
    }

    private var deviceControls: some View {
        HStack(spacing: 10) {
            Image(systemName: device.symbolName)
                .font(.title2)
                .frame(width: 28)
                .foregroundStyle(isConnected ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.displayName).lineLimit(1).help(device.displayName)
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
                Button("Rename…") { renaming = true }
                Divider()
                // A submenu, so that one stray click cannot remove a device.
                Menu("Remove") {
                    Button("Remove \(device.displayName)", role: .destructive) {
                        Task { await model.remove(device) }
                    }
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .popover(isPresented: $renaming) {
                RenameDeviceView(model: model, device: device)
            }
        }
    }

    private var isConnected: Bool { model.state == .connected(device.id) }
}

private struct RenameDeviceView: View {
    let model: AppModel
    let device: Device
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var errorMessage: String?
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename Device").font(.headline)
            TextField("Device name", text: $name)
                .focused($editing)
                .onChange(of: name) { errorMessage = nil }
            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Rename") {
                    do {
                        try model.rename(device.id, to: name)
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                        editing = true
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 280)
        .onAppear {
            name = device.displayName
            editing = true
        }
    }
}
