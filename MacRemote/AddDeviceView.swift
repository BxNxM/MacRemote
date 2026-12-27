import CoreImage.CIFilterBuiltins
import SwiftUI

/// The two setup steps, shown as a sheet on the main window.
struct AddDeviceView: View {
    let model: AppModel
    @State private var showsCode = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showsCode {
                CodeStep(model: model, showsCode: $showsCode)
            } else {
                CertificateStep(model: model, showsCode: $showsCode)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 360)
    }
}

/// Step 1: the phone learns to trust this Mac.
private struct CertificateStep: View {
    let model: AppModel
    @Binding var showsCode: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        StepHeader(number: 1, title: "Trust this Mac")
        Text("Send this Mac's certificate to your device. It keeps the connection private.")
            .foregroundStyle(.secondary)
        Button(action: send) {
            Label("Send with AirDrop", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        VStack(alignment: .leading, spacing: 8) {
            Text("Then, in Settings on the device:")
            Text("**1.** Tap **Profile Downloaded** at the top, then **Install**.")
            Text("**2.** Go to **General > About > Certificate Trust Settings** and switch on **MacRemote**.")
        }
        .fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Spacer()
            Button("Continue") { showsCode = true }.keyboardShortcut(.defaultAction)
        }
        Text("You can skip this if the device already trusts this Mac, or if you only use Tailscale.")
            .font(.caption).foregroundStyle(.secondary)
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

/// Step 2: a code that adds one device.
private struct CodeStep: View {
    let model: AppModel
    @Binding var showsCode: Bool
    @Environment(\.dismiss) private var dismiss
    @AppStorage("externalAddress") private var externalAddress = ""
    @State private var isExternal = false
    @State private var code = ""

    var body: some View {
        StepHeader(number: 2, title: "Scan to connect")
        Picker("Network", selection: $isExternal) {
            Text("Home").tag(false)
            Text("Tailscale").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        if isExternal {
            TextField("mac.tailnet.ts.net", text: $externalAddress).textFieldStyle(.roundedBorder)
        }
        VStack(spacing: 8) {
            if !address.isEmpty, !code.isEmpty, let image = qrCode("https://\(address)/#\(code)") {
                image.interpolation(.none).resizable().scaledToFit()
                    .frame(width: 180)
                    .padding(10)
                    .background(.white, in: .rect(cornerRadius: 12))
                    .accessibilityLabel("Connection code")
                Text(address).font(.callout.monospaced()).textSelection(.enabled)
            }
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
                try? await Task.sleep(for: .seconds(300))
            }
            model.cancelCode()
        }
        HStack {
            Button("Back") { showsCode = false }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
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
    let number: Int
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Step \(number) of 2").font(.caption).foregroundStyle(.secondary)
            Text(title).font(.title3.bold())
        }
    }
}
