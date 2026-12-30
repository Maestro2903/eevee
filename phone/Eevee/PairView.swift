import AVFoundation
import SwiftUI

struct PairView: View {
    let model: PhoneModel
    @State private var scanning = false
    @State private var wrong = false
    @State private var refused = false

    var body: some View {
        Tall { VStack(spacing: 0) {
            Spacer(minLength: 12)
            Orb(phase: .listening, audio: model.audio, resting: true).frame(width: 168, height: 168)
            Text("Eevee, wherever you are").font(.ui(30, .semibold)).multilineTextAlignment(.center).padding(.top, 26)
            Text("Eevee on your Mac does the work, with the keys you gave it there. Nothing to type here, just one code to scan.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(3).padding(.top, 10).frame(maxWidth: 330)
            VStack(alignment: .leading, spacing: 18) {
                step(1, "Open Eevee on your Mac")
                step(2, "Go to Settings, then iPhone")
                step(3, "Scan the code it shows")
            }
            .padding(.top, 34)
            Spacer(minLength: 24)
            Button("Scan the code") { Task { if await AVCaptureDevice.requestAccess(for: .video) { scanning = true } else { refused = true } } }
                .buttonStyle(InkButton()).padding(.bottom, 14)
            SwiftUI.Link("Get Eevee for your Mac", destination: URL(string: "https://github.com/Maestro2903/eevee")!).font(.ui(15, .medium)).foregroundStyle(.secondary).frame(minHeight: 44).padding(.bottom, 10)
        }
        .padding(.horizontal, 24).frame(maxWidth: .infinity) }
        .fullScreenCover(isPresented: $scanning) {
            ZStack {
                Scanner { code in
                    guard !wrong else { return }
                    if model.pair(code) { scanning = false } else { wrong = true }
                }
                .ignoresSafeArea()
                VStack {
                    HStack { Spacer(); RoundButton("dismiss", "Close") { scanning = false } }
                    Spacer()
                    Text(wrong ? "That isn’t Eevee’s code. It’s in Eevee’s Settings on your Mac, under iPhone." : "Point it at the code on your Mac")
                        .font(.ui(16, .medium)).multilineTextAlignment(.center).padding(.horizontal, 20).padding(.vertical, 14).floating(.rect(cornerRadius: 22))
                }
                .padding(20)
            }
            .task(id: wrong) { if wrong { try? await Task.sleep(for: .seconds(2.5)); wrong = false } }
        }
        .alert("Eevee can’t use the camera", isPresented: $refused) {
            Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
            Button("Not now", role: .cancel) {}
        } message: { Text("It’s only needed to scan the code on your Mac.") }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(spacing: 14) {
            Text("\(n)").font(.ui(15, .semibold)).frame(width: 32, height: 32).background(Color.primary.opacity(0.08), in: .circle)
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Scanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> Camera { let c = Camera(); c.found = found; return c }
    func updateUIViewController(_ c: Camera, context: Context) { c.found = found }

    final class Camera: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var found: ((String) -> Void)?
        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "eevee.camera")
        private var layer: AVCaptureVideoPreviewLayer?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return }
            session.addInput(input)
            let codes = AVCaptureMetadataOutput()
            session.addOutput(codes)
            codes.setMetadataObjectsDelegate(self, queue: .main)
            codes.metadataObjectTypes = [.qr]
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            view.layer.addSublayer(layer)
            self.layer = layer
            nonisolated(unsafe) let session = session
            queue.async { session.startRunning() }
        }

        override func viewDidLayoutSubviews() { layer?.frame = view.bounds }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            nonisolated(unsafe) let session = session
            queue.async { session.stopRunning() }
        }

        nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard let code = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
            MainActor.assumeIsolated { found?(code) }
        }
    }
}
