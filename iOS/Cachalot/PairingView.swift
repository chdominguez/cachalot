import SwiftUI
import VisionKit

/// First run: connect to an Orca server with a pairing link (QR code or pasted).
struct PairingView: View {
    @ObservedObject var model: PhoneModel
    @State private var link = ""
    @State private var scanning = false
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Image("Logo").resizable().frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 16))
                        Text("Talk to your Orca agents").font(.title2.bold())
                        Text("On the computer that runs your Orca server, run this and scan the code it shows:")
                            .foregroundStyle(.secondary)
                        Text("orca pair --mobile --address <its Tailscale IP>")
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                            .padding(8)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .padding(.vertical, 6)
                }
                Section {
                    if DataScannerViewController.isSupported {
                        Button { scanning = true } label: { Label("Scan QR code", systemImage: "qrcode.viewfinder") }
                    }
                    TextField("or paste the orca://pair link", text: $link, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())
                    Button {
                        Task { working = true; await model.pair(link: link); working = false }
                    } label: {
                        HStack { Text("Connect"); if working { Spacer(); ProgressView() } }
                    }
                    .disabled(link.isEmpty || working)
                }
                if let error = model.connectionError {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Cachalot")
            .sheet(isPresented: $scanning) {
                QRScanner { code in
                    scanning = false
                    link = code
                    Task { working = true; await model.pair(link: code); working = false }
                }
                .ignoresSafeArea()
            }
        }
    }
}

/// Live camera QR scanner (VisionKit).
struct QRScanner: UIViewControllerRepresentable {
    var onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                           qualityLevel: .balanced, isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        private var done = false
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in items {
                guard !done, let value = code.payloadStringValue, value.contains("pair") || value.count > 40 else { continue }
                done = true
                scanner.stopScanning()
                onCode(value)
            }
        }
    }
}
