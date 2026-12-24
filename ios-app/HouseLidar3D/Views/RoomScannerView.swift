import SwiftUI
import RoomPlan
import ARKit
import CoreImage

@objc(RoomCaptureCoordinator)
final class RoomCaptureCoordinator: NSObject, RoomCaptureViewDelegate, RoomCaptureSessionDelegate {
    var parent: RoomCaptureRepresentable
    weak var captureView: RoomCaptureView?
    var hasStopped = false
    private let ciContext = CIContext()
    private var lastHandledTrigger = 0
    private var samples: [ColorSample] = []

    func finish(_ view: RoomCaptureView) {
        hasStopped = true
        let anchors = view.captureSession.arSession.currentFrame?.anchors.compactMap { $0 as? ARMeshAnchor } ?? []
        let mesh = LidarMesh(anchors: anchors, samples: samples)
        DispatchQueue.main.async { self.parent.onMesh(mesh) }
        view.captureSession.stop()
    }

    init(parent: RoomCaptureRepresentable) {
        self.parent = parent
        super.init()
    }

    // Required because RoomCaptureViewDelegate inherits from NSCoding
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func encode(with coder: NSCoder) {}

    func handlePhotoTrigger(_ trigger: Int) {
        guard trigger != lastHandledTrigger, !hasStopped else { return }
        lastHandledTrigger = trigger
        snapCurrentARFrame()
    }

    private func snapCurrentARFrame() {
        guard samples.count < 40, let frame = captureView?.captureSession.arSession.currentFrame else { return }
        let pixelBuffer = frame.capturedImage
        let transform = RoomBlueprint.flattenMatrix(frame.camera.transform)

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = ciImage.extent
        guard let cgImage = ciContext.createCGImage(ciImage, from: extent) else { return }

        // ARKit camera buffer is landscape-right; rotate to portrait for natural viewing
        let uiImage = UIImage(cgImage: cgImage, scale: 1.0, orientation: .right)
        guard let jpegData = uiImage.jpegData(compressionQuality: 0.78) else { return }

        if let sample = ColorSample(frame: frame) { samples.append(sample) }
        let draft = CapturedPhotoDraft(
            jpegData: jpegData,
            cameraTransform: transform,
            capturedAt: Date()
        )
        DispatchQueue.main.async {
            self.parent.onPhotoCaptured(draft)
        }
    }

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        if let error = error {
            DispatchQueue.main.async {
                self.parent.onError(error.localizedDescription)
            }
            return false
        }
        return true
    }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        DispatchQueue.main.async {
            if let error = error {
                self.parent.onError(error.localizedDescription)
            } else {
                self.parent.onFinished(processedResult)
            }
        }
    }
}

struct RoomCaptureRepresentable: UIViewRepresentable {
    @Binding var isScanning: Bool
    @Binding var photoTrigger: Int
    var onMesh: (LidarMesh) -> Void
    var onPhotoCaptured: (CapturedPhotoDraft) -> Void
    var onFinished: (CapturedRoom) -> Void
    var onError: (String) -> Void

    func makeCoordinator() -> RoomCaptureCoordinator {
        RoomCaptureCoordinator(parent: self)
    }

    func makeUIView(context: Context) -> RoomCaptureView {
        let view: RoomCaptureView
        if #available(iOS 17.0, *), ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            let session = ARSession()
            let tracking = ARWorldTrackingConfiguration()
            tracking.sceneReconstruction = ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification)
                ? .meshWithClassification : .mesh
            if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
                tracking.frameSemantics.insert(.sceneDepth)
            }
            session.run(tracking)
            view = RoomCaptureView(frame: .zero, arSession: session)
        } else {
            view = RoomCaptureView(frame: .zero)
        }
        view.captureSession.delegate = context.coordinator
        view.delegate = context.coordinator
        context.coordinator.captureView = view

        let config = RoomCaptureSession.Configuration()
        view.captureSession.run(configuration: config)
        return view
    }

    func updateUIView(_ uiView: RoomCaptureView, context: Context) {
        context.coordinator.handlePhotoTrigger(photoTrigger)

        if !isScanning && !context.coordinator.hasStopped {
            context.coordinator.finish(uiView)
        }
    }
}

struct RoomScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isScanning = true
    @State private var isProcessing = false
    @State private var mesh: LidarMesh?
    @State private var saving = false
    @State private var capturedRoom: CapturedRoom?
    @State private var capturedPhotos: [CapturedPhotoDraft] = []
    @State private var autoPhotoEnabled = true
    @State private var photoTrigger = 0
    @State private var roomName = ""
    @State private var errorMessage: String?

    private let autoPhotoTimer = Timer.publish(every: 1.8, on: .main, in: .common).autoconnect()

    var onSave: (CapturedRoom, String, [CapturedPhotoDraft], LidarMesh?) async throws -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                RoomCaptureRepresentable(
                    isScanning: $isScanning,
                    photoTrigger: $photoTrigger,
                    onMesh: { mesh = $0 },
                    onPhotoCaptured: { draft in
                        // Cap at 40 photos per room to keep storage lightweight
                        if capturedPhotos.count < 40 {
                            capturedPhotos.append(draft)
                        }
                    },
                    onFinished: { room in
                        self.capturedRoom = room
                        self.isProcessing = false
                    },
                    onError: { err in
                        self.errorMessage = err
                        self.isProcessing = false
                    }
                )
                .ignoresSafeArea()
                .onReceive(autoPhotoTimer) { _ in
                    if isScanning && autoPhotoEnabled && !isProcessing && capturedPhotos.count < 40 {
                        photoTrigger += 1
                    }
                }

                VStack {
                    if isScanning && !isProcessing {
                        HStack {
                            Label("\(capturedPhotos.count) fotos", systemImage: "photo.stack")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.black.opacity(0.65))
                                .cornerRadius(20)

                            Spacer()

                            Button {
                                autoPhotoEnabled.toggle()
                            } label: {
                                Label(
                                    autoPhotoEnabled ? "Foto Auto: ON" : "Foto Auto: OFF",
                                    systemImage: autoPhotoEnabled ? "camera.metering.center.weighted" : "camera.slash"
                                )
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(autoPhotoEnabled ? Color.green.opacity(0.8) : Color.gray.opacity(0.75))
                                .cornerRadius(20)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.top, 8)
                    }

                    Spacer()

                    if let error = errorMessage {
                        Text(error)
                            .font(.footnote)
                            .foregroundColor(.white)
                            .padding()
                            .background(Color.red.opacity(0.85))
                            .cornerRadius(12)
                            .padding()
                    }

                    if isProcessing || saving {
                        HStack(spacing: 12) {
                            ProgressView()
                                .tint(.white)
                            Text(saving ? "Salvando malha e planta…" : "Processando cômodo…")
                                .foregroundColor(.white)
                                .fontWeight(.semibold)
                        }
                        .padding()
                        .background(.ultraThinMaterial)
                        .cornerRadius(14)
                        .padding(.bottom, 30)
                    } else if let room = capturedRoom {
                        VStack(spacing: 12) {
                            Text(mesh?.anchors.isEmpty == false ? "Malha LiDAR e planta capturadas" : "Planta capturada sem malha")
                                .font(.headline)
                                .foregroundColor(.white)
                            Text("\(room.walls.count) paredes • \(room.objects.count) moveis • \(capturedPhotos.count) fotos")
                                .font(.subheadline)
                                .foregroundColor(.white.opacity(0.85))

                            TextField("Nome do comodo (ex: Sala, Quarto, Cozinha)", text: $roomName)
                                .textFieldStyle(.roundedBorder)
                                .padding(.horizontal)

                            Button {
                                saving = true
                                errorMessage = nil
                                Task {
                                    do {
                                        try await onSave(room, roomName, capturedPhotos, mesh)
                                        dismiss()
                                    } catch {
                                        saving = false
                                        errorMessage = error.localizedDescription
                                    }
                                }
                            } label: {
                                Label("Salvar Comodo 3D", systemImage: "checkmark.circle.fill")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding()
                                    .background(Color.green)
                                    .foregroundColor(.white)
                                    .cornerRadius(12)
                            }
                            .padding(.horizontal)
                        }
                        .padding(.vertical, 16)
                        .background(.ultraThinMaterial)
                        .cornerRadius(18)
                        .padding()
                    } else {
                        VStack(spacing: 10) {
                            Text("Passe devagar pelas paredes, piso, teto e móveis")
                                .font(.caption)
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.black.opacity(0.6))
                                .cornerRadius(10)

                            HStack(spacing: 16) {
                                Button {
                                    photoTrigger += 1
                                } label: {
                                    Label("Foto", systemImage: "camera.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 14)
                                        .background(Color.white.opacity(0.25))
                                        .foregroundColor(.white)
                                        .cornerRadius(30)
                                }

                                .disabled(capturedPhotos.count >= 40)

                                Button {
                                    isProcessing = true
                                    isScanning = false
                                } label: {
                                    Label("Finalizar Scan", systemImage: "stop.circle.fill")
                                        .font(.headline)
                                        .padding(.horizontal, 24)
                                        .padding(.vertical, 14)
                                        .background(Color.blue)
                                        .foregroundColor(.white)
                                        .cornerRadius(30)
                                }
                            }
                        }
                        .padding(.bottom, 30)
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancelar") {
                        isScanning = false
                        dismiss()
                    }
                    .foregroundColor(.white)
                    .disabled(saving)
                }
            }
        }
    }
}
