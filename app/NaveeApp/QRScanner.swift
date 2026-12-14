import SwiftUI
import VisionKit
import AVFoundation
import NaveeCore

/// Full-screen camera for scanning a scooter owner's share QR code (Add a shared scooter). Uses VisionKit's
/// live scanner; only a Cruisr invite (cruisr://share…) is accepted, anything else gets a hint.
struct QRScannerSheet: View {
    var onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var hint: String?
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !DataScannerViewController.isSupported {
                message("This iPhone can't scan codes in Cruisr. Ask the owner to send you the invite link instead.")
            } else if access == .denied || access == .restricted {
                VStack(spacing: 14) {
                    message("Cruisr needs the camera to scan the code. You can allow it in Settings.")
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                }
            } else if access == .notDetermined {
                ProgressView().tint(.white)
                    .task {
                        let ok = await AVCaptureDevice.requestAccess(for: .video)
                        access = ok ? .authorized : .denied
                    }
            } else {
                QRDataScanner { payload in
                    if payload.hasPrefix("\(ScooterShare.scheme)://") {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        onCode(payload)
                    } else {
                        hint = String(localized: "That's not a Cruisr invite. Scan the code on the owner's Share screen.")
                    }
                }
                .ignoresSafeArea()
                viewfinder
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Close")
            .padding(16)
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 6) {
                Text("Scan the scooter owner's code")
                    .font(.headline)
                Text(hint ?? String(localized: "They tap Share on their scooter in Cruisr to show it."))
                    .font(.footnote)
                    .foregroundStyle(hint == nil ? Color.white.opacity(0.75) : Theme.orange)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.white)
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(16)
        }
    }

    private var viewfinder: some View {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
            .strokeBorder(Theme.accent, lineWidth: 3)
            .frame(width: 250, height: 250)
            .allowsHitTesting(false)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.body)
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(32)
    }
}

/// VisionKit's live QR scanner. Reports each new code's text once.
private struct QRDataScanner: UIViewControllerRepresentable {
    var onPayload: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPayload: onPayload) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                           qualityLevel: .balanced,
                                           recognizesMultipleItems: false,
                                           isHighFrameRateTrackingEnabled: false,
                                           isPinchToZoomEnabled: true,
                                           isGuidanceEnabled: false,
                                           isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        context.coordinator.onPayload = onPayload
        if !vc.isScanning { try? vc.startScanning() }
    }

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) {
        vc.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onPayload: (String) -> Void
        private var seen: Set<String> = []
        init(onPayload: @escaping (String) -> Void) { self.onPayload = onPayload }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            report(items)
        }

        func dataScanner(_ scanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            report([item])
        }

        private func report(_ items: [RecognizedItem]) {
            for item in items {
                guard case .barcode(let code) = item, let text = code.payloadStringValue, !seen.contains(text) else { continue }
                seen.insert(text)
                onPayload(text)
            }
        }
    }
}
