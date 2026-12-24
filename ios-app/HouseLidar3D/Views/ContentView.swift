import SwiftUI
import RoomPlan
import AVFoundation

struct ContentView: View {
    @StateObject private var store = ScanStore()
    @State private var showingScanner = false
    @State private var alertMessage: String?

    private func startScan() {
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                alertMessage = "Permita o acesso à câmera nos Ajustes do iPhone para usar o LiDAR."
                return
            }
            if RoomCaptureSession.isSupported {
                showingScanner = true
            } else {
                alertMessage = "O RoomPlan requer um aparelho com LiDAR."
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                // Scan trigger section
                Section {
                    Button(action: startScan) {
                        HStack(spacing: 12) {
                            Image(systemName: "camera.metering.matrix")
                                .font(.title2)
                                .foregroundColor(.white)
                                .frame(width: 44, height: 44)
                                .background(Color.blue)
                                .cornerRadius(10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Escanear em 3D")
                                    .font(.headline)
                                Text("Malha LiDAR, fotos e planta com medidas")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 6)
                    }

                } footer: {
                    Text("Escaneie um cômodo por vez. Para registrar as cores da malha, mantenha a captura automática de fotos ligada.")
                }

                // Saved scans section
                Section("Cômodos da casa (\(store.scans.count))") {
                    if store.scans.isEmpty {
                        Text("Toque em Escanear em 3D para começar.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(store.scans) { scan in
                            NavigationLink(destination: RoomDetailView(scan: scan, store: store)) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(scan.name)
                                        .font(.headline)
                                    Text("\(scan.wallCount) paredes • \(scan.objectCount) moveis • \(scan.photoCount) fotos")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                .padding(.vertical, 4)
                            }
                        }
                        .onDelete { offsets in
                            for index in offsets.reversed() {
                                store.delete(scan: store.scans[index])
                            }
                        }
                    }
                }
            }
            .navigationTitle("House LiDAR 3D")
            .fullScreenCover(isPresented: $showingScanner) {
                RoomScannerSheet { room, name, photos, mesh in
                    try await store.save(capturedRoom: room, name: name, photos: photos, mesh: mesh)
                }
            }
            .alert("Aviso", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }
}
