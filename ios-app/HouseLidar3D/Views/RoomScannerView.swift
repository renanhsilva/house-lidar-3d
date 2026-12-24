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
    private let photoBuffer = PhotoBuffer()
    private var depthFrames = 0
    private var rooms: [CapturedRoom] = []
    private var latest: CapturedRoom?
    private var crossing = DoorCrossing()
    private var switching = false
    private var previousMarker = 0
    private weak var timer: Timer?

    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        DispatchQueue.main.async {
            if !self.switching && !self.hasStopped { self.latest = room }
        }
    }

    func observeDoors() {
        guard #available(iOS 17.0, *) else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: true) { [weak self] timer in
            guard let self, let view = self.captureView, !self.hasStopped else {
                timer.invalidate()
                return
            }
            guard !self.switching, let room = self.latest,
                  let frame = view.captureSession.arSession.currentFrame,
                  case .normal = frame.camera.trackingState else { return }
            if self.crossing.crossed(room: room, camera: frame.camera.transform.columns.3) {
                self.advance(view)
            }
        }
    }

    func markSection(_ marker: Int, in view: RoomCaptureView) {
        guard previousMarker != marker else { return }
        previousMarker = marker
        advance(view)
    }

    private func advance(_ view: RoomCaptureView) {
        guard #available(iOS 17.0, *), !switching, !hasStopped else { return }
        switching = true
        DispatchQueue.main.async { self.parent.onSection(self.rooms.count + 1, true) }
        view.captureSession.stop(pauseARSession: false)
    }

    @MainActor private func resume(_ data: CapturedRoomData, error: Error?) async {
        var part = latest
        if error == nil,
           let processed = try? await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data),
           !processed.walls.isEmpty { part = processed }
        guard let view = captureView, !hasStopped else { return }
        if let part, !part.walls.isEmpty {
            rooms.append(part)
        } else {
            parent.onError("Trecho sem paredes suficientes. Volte alguns passos para cobrir a passagem.")
        }
        latest = nil
        crossing = DoorCrossing()
        switching = false
        view.captureSession.run(configuration: RoomCaptureSession.Configuration())
        parent.onSection(rooms.count + 1, false)
    }

    func dismantle() {
        timer?.invalidate()
        if !hasStopped { captureView?.captureSession.arSession.pause() }
        hasStopped = true
    }
    private var samples: [ColorSample] = []

    func finish(_ view: RoomCaptureView) {
        guard !switching else { return }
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
        guard let frame = captureView?.captureSession.arSession.currentFrame else { return }
        let pixelBuffer = frame.capturedImage
        let transform = RoomBlueprint.flattenMatrix(frame.camera.transform)

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = ciImage.extent
        guard let cgImage = ciContext.createCGImage(ciImage, from: extent) else { return }

        let orientation: UIImage.Orientation
        let rotation: Int
        switch captureView?.window?.windowScene?.interfaceOrientation {
        case .landscapeLeft: orientation = .down; rotation = 180
        case .landscapeRight: orientation = .up; rotation = 0
        case .portraitUpsideDown: orientation = .left; rotation = 270
        default: orientation = .right; rotation = 90
        }
        let photo = UIImage(cgImage: cgImage, scale: 1, orientation: orientation)
        guard let jpeg = photo.jpegData(compressionQuality: 0.85) else { return }
        let fileURL: URL
        do {
            fileURL = try photoBuffer.store(jpeg)
        } catch {
            DispatchQueue.main.async {
                self.parent.onPhotoError("Falha ao gravar foto. Confira o espaço livre e tente novamente.")
            }
            return
        }

        // Reservoir sampling bounds only the color cache used for the mesh.
        if let sample = ColorSample(frame: frame) {
            depthFrames += 1
            if samples.count < 64 {
                samples.append(sample)
            } else {
                let slot = Int.random(in: 0..<depthFrames)
                if slot < samples.count { samples[slot] = sample }
            }
        }
        let k = frame.camera.intrinsics
        let calibration = PhotoCalibration(
            intrinsics: [k[0].x, k[0].y, k[0].z, k[1].x, k[1].y, k[1].z, k[2].x, k[2].y, k[2].z],
            sensorWidth: cgImage.width, sensorHeight: cgImage.height,
            clockwiseRotationDegrees: rotation, tracking: String(describing: frame.camera.trackingState)
        )
        let draft = CapturedPhotoDraft(
            buffer: photoBuffer, fileURL: fileURL, cameraTransform: transform,
            capturedAt: Date().addingTimeInterval(frame.timestamp - ProcessInfo.processInfo.systemUptime),
            calibration: calibration, section: rooms.count + 1
        )
        DispatchQueue.main.async {
            self.parent.onPhotoCaptured(draft)
        }
    }

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        if switching {
            Task { @MainActor in await self.resume(roomDataForProcessing, error: error) }
            return false
        }
        if let error {
            Task { @MainActor in await self.complete(self.latest, error: error) }
            return false
        }
        return true
    }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        Task { @MainActor in await self.complete(processedResult, error: error) }
    }

    @MainActor private func complete(_ last: CapturedRoom?, error: Error?) async {
        if let last, !last.walls.isEmpty { rooms.append(last) }
        guard !rooms.isEmpty else {
            parent.onError(error?.localizedDescription ?? "Não encontrei paredes. Inicie outra captura.")
            return
        }
        let result = await HouseCapture.assemble(rooms)
        parent.onFinished(result)
        if error != nil || last?.walls.isEmpty != false {
            parent.onError("Confira o último trecho. O RoomPlan não conseguiu processá-lo por completo.")
        }
    }
}

struct RoomCaptureRepresentable: UIViewRepresentable {
    @Binding var isScanning: Bool
    @Binding var photoTrigger: Int
    let marker: Int
    var onSection: (Int, Bool) -> Void
    var onMesh: (LidarMesh) -> Void
    var onPhotoError: (String) -> Void
    var onPhotoCaptured: (CapturedPhotoDraft) -> Void
    var onFinished: (HouseCapture) -> Void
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
        context.coordinator.observeDoors()
        return view
    }

    static func dismantleUIView(_ view: RoomCaptureView, coordinator: RoomCaptureCoordinator) {
        coordinator.dismantle()
    }

    func updateUIView(_ uiView: RoomCaptureView, context: Context) {
        context.coordinator.markSection(marker, in: uiView)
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
    @State private var capturedRoom: HouseCapture?
    @State private var marker = 0
    @State private var section = 1
    @State private var switching = false
    @State private var capturedPhotos: [CapturedPhotoDraft] = []
    @State private var autoPhotoEnabled = true
    @State private var photoTrigger = 0
    @State private var roomName = ""
    @State private var errorMessage: String?

    private let autoPhotoTimer = Timer.publish(every: 1.2, on: .main, in: .common).autoconnect()

    var onSave: (HouseCapture, String, [CapturedPhotoDraft], LidarMesh?) async throws -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                RoomCaptureRepresentable(
                    isScanning: $isScanning,
                    photoTrigger: $photoTrigger,
                    marker: marker,
                    onSection: { number, changing in
                        section = number
                        switching = changing
                    },
                    onMesh: { mesh = $0 },
                    onPhotoError: { message in
                        autoPhotoEnabled = false
                        errorMessage = message
                    },
                    onPhotoCaptured: { draft in
                        capturedPhotos.append(draft)
                        errorMessage = nil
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
                    if isScanning && autoPhotoEnabled && !isProcessing && !switching {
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
                            Text(saving ? "Salvando malha e planta…" : "Processando a casa…")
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

                            TextField("Nome da planta (ex.: Casa, térreo)", text: $roomName)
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
                                Label("Salvar planta da casa", systemImage: "checkmark.circle.fill")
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
                            if #available(iOS 17.0, *) {
                                Button {
                                    marker += 1
                                } label: {
                                    Text(switching ? "Unindo trecho… aguarde" : "Trecho \(section)  ·  Marcar passagem")
                                        .font(.subheadline.bold())
                                        .padding(10)
                                        .background(.black.opacity(0.7), in: Capsule())
                                        .foregroundColor(.white)
                                }
                            }
                            Text("Atravesse as portas devagar. Marque se o trecho não mudar.")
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


                                Button {
                                    isProcessing = true
                                    isScanning = false
                                } label: {
                                    Label("Finalizar casa", systemImage: "stop.circle.fill")
                                        .font(.headline)
                                        .padding(.horizontal, 24)
                                        .padding(.vertical, 14)
                                        .background(Color.blue)
                                        .foregroundColor(.white)
                                        .cornerRadius(30)
                                }
                            }
                        }
                        .disabled(switching || !isScanning)
                        .padding(.bottom, 30)
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancelar") {
                        dismiss()
                    }
                    .foregroundColor(.white)
                    .disabled(saving)
                }
            }
        }
    }
}
