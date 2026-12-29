import CoreImage.CIFilterBuiltins
import SwiftUI

/// The guided setup, shown as a sheet on the main window. One job per step.
struct AddDeviceView: View {
    enum Step: Int { case send = 1, trust, scan }

    let model: AppModel
    @State private var step = Step.send

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch step {
            case .send: SendStep(model: model, step: $step)
            case .trust: TrustStep(step: $step)
            case .scan: ScanStep(model: model, step: $step)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 380)
    }
}

private struct SendStep: View {
    let model: AppModel
    @Binding var step: AddDeviceView.Step
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        StepHeader(step: .send, title: "Send the certificate")
        Text("Your iPhone or iPad uses it to recognise this Mac and keep the connection private. You do this once per device.")
            .foregroundStyle(.secondary)
        Button(action: send) {
            Label("Send with AirDrop", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        Button("Already done, or only using Tailscale? Skip to the code") { step = .scan }
            .buttonStyle(.link)
        HStack {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Spacer()
            Button("Continue") { step = .trust }.keyboardShortcut(.defaultAction)
        }
    }

    private func send() {
        guard let file = model.identity?.authorityFile else { return }
        if let airDrop = NSSharingService(named: .sendViaAirDrop), airDrop.canPerform(withItems: [file]) {
            airDrop.perform(withItems: [file])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        }
    }
}

private struct TrustStep: View {
    @Binding var step: AddDeviceView.Step

    var body: some View {
        StepHeader(step: .trust, title: "Trust this Mac")
        Text("Open Settings on your iPhone or iPad:").foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 12) {
            Label("Tap **Profile Downloaded**, then **Install**.", systemImage: "1.circle.fill")
            Label("Go to **General > About > Certificate Trust Settings**.", systemImage: "2.circle.fill")
            Label("Switch on **MacRemote**.", systemImage: "3.circle.fill")
        }
        .fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("Back") { step = .send }
            Spacer()
            Button("Continue") { step = .scan }.keyboardShortcut(.defaultAction)
        }
    }
}

/// Shows a one-time code. The sheet closes by itself when the device connects.
private struct ScanStep: View {
    let model: AppModel
    @Binding var step: AddDeviceView.Step
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""

    var body: some View {
        StepHeader(step: .scan, title: "Scan to connect")
        VStack(spacing: 8) {
            if !code.isEmpty { AddressCode(model: model, secret: "#" + code) }
            Text("Scan with the device's camera, then log in with your Mac user name and password.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text("The code works once and changes every 5 minutes.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .task {
            while !Task.isCancelled {
                code = model.makeCode()
                try? await Task.sleep(for: .seconds(DeviceList.codeLifetime))
            }
            model.cancelCode()
        }
        HStack {
            Button("Back") { step = .trust }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        }
    }
}

/// For a device that was added before: the address alone is enough, so it can be shown at any time.
struct ReconnectView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Text("Reconnect").font(.title3.bold())
            AddressCode(model: model)
            Text("Scan with a device that you added before, then log in with your Mac user name and password.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 380)
    }
}

/// The address of this Mac as a QR code, at home or through Tailscale.
private struct AddressCode: View {
    let model: AppModel
    /// Only in the code, never in the visible address.
    var secret = ""
    @AppStorage("externalAddress") private var externalAddress = ""
    @State private var isExternal = false
    @State private var copied = false

    var body: some View {
        VStack(spacing: 8) {
            Picker("Network", selection: $isExternal) {
                Text("Home").tag(false)
                Text("Tailscale").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if isExternal {
                TextField("mac.tailnet.ts.net", text: $externalAddress).textFieldStyle(.roundedBorder)
            }
            if !address.isEmpty, let image = qrCode("https://\(address)/\(secret)") {
                image.interpolation(.none).resizable().scaledToFit()
                    .frame(width: 180)
                    .padding(10)
                    .background(.white, in: .rect(cornerRadius: 12))
                    .accessibilityLabel("Connection code")
                Text(verbatim: "https://" + address).font(.callout.monospaced()).textSelection(.enabled)
                if !secret.isEmpty {
                    Button(copied ? "Pairing Link Copied" : "Copy Pairing Link") {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        copied = pasteboard.setString("https://\(address)/\(secret)", forType: .string)
                    }
                    .onChange(of: address) { copied = false }
                    .onChange(of: secret) { copied = false }
                    Text("For the Home Screen web app. Keep this one-time link private.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var address: String {
        isExternal ? externalAddress : model.identity.map { "\($0.host):\(AppModel.port)" } ?? ""
    }

    private func qrCode(_ text: String) -> Image? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return Image(decorative: image, scale: 1)
    }
}

private struct StepHeader: View {
    let step: AddDeviceView.Step
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Step \(step.rawValue) of 3").font(.caption).foregroundStyle(.secondary)
            Text(title).font(.title3.bold())
        }
    }
}
