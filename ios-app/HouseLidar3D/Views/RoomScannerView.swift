import SwiftUI
import RoomPlan

struct RoomCaptureRepresentable: UIViewRepresentable {
    @Binding var isScanning: Bool
    var onFinished: (CapturedRoom) -> Void
    var onError: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> RoomCaptureView {
        let view = RoomCaptureView(frame: .zero)
        view.captureSession.delegate = context.coordinator
        view.delegate = context.coordinator
        context.coordinator.captureView = view

        let config = RoomCaptureSession.Configuration()
        view.captureSession.run(configuration: config)
        return view
    }

    func updateUIView(_ uiView: RoomCaptureView, context: Context) {
        if !isScanning && !context.coordinator.hasStopped {
            context.coordinator.hasStopped = true
            uiView.captureSession.stop()
        }
    }

    final class Coordinator: NSObject, RoomCaptureViewDelegate, RoomCaptureSessionDelegate {
        var parent: RoomCaptureRepresentable
        weak var captureView: RoomCaptureView?
        var hasStopped = false

        init(parent: RoomCaptureRepresentable) {
            self.parent = parent
            super.init()
        }

        // Required because RoomCaptureViewDelegate inherits from NSCoding
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func encode(with coder: NSCoder) {}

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
}

struct RoomScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isScanning = true
    @State private var isProcessing = false
    @State private var capturedRoom: CapturedRoom?
    @State private var roomName = ""
    @State private var errorMessage: String?

    var onSave: (CapturedRoom, String) -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                RoomCaptureRepresentable(
                    isScanning: $isScanning,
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

                VStack {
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

                    if isProcessing {
                        HStack(spacing: 12) {
                            ProgressView()
                                .tint(.white)
                            Text("Processando malha 3D...")
                                .foregroundColor(.white)
                                .fontWeight(.semibold)
                        }
                        .padding()
                        .background(.ultraThinMaterial)
                        .cornerRadius(14)
                        .padding(.bottom, 30)
                    } else if let room = capturedRoom {
                        VStack(spacing: 12) {
                            Text("Escaneamento concluido!")
                                .font(.headline)
                                .foregroundColor(.white)
                            Text("\(room.walls.count) paredes • \(room.objects.count) objetos")
                                .font(.subheadline)
                                .foregroundColor(.white.opacity(0.85))

                            TextField("Nome do comodo (ex: Sala, Quarto)", text: $roomName)
                                .textFieldStyle(.roundedBorder)
                                .padding(.horizontal)

                            Button {
                                onSave(room, roomName)
                                dismiss()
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
                            Text("Aponte o iPhone devagar para paredes, cantos e moveis")
                                .font(.caption)
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.black.opacity(0.6))
                                .cornerRadius(10)

                            Button {
                                isProcessing = true
                                isScanning = false
                            } label: {
                                Label("Finalizar Scan", systemImage: "stop.circle.fill")
                                    .font(.headline)
                                    .padding(.horizontal, 28)
                                    .padding(.vertical, 14)
                                    .background(Color.blue)
                                    .foregroundColor(.white)
                                    .cornerRadius(30)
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
                }
            }
        }
    }
}
