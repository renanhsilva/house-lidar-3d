import SwiftUI
import RoomPlan

struct ContentView: View {
    @StateObject private var store = ScanStore()
    @State private var showingScanner = false
    @State private var alertMessage: String?

    private var lidarSupported: Bool {
        RoomCaptureSession.isSupported
    }

    var body: some View {
        NavigationStack {
            List {
                // Scan trigger section
                Section {
                    if lidarSupported {
                        Button {
                            showingScanner = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "camera.metering.matrix")
                                    .font(.title2)
                                    .foregroundColor(.white)
                                    .frame(width: 44, height: 44)
                                    .background(Color.blue)
                                    .cornerRadius(10)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Novo Scan LiDAR + Fotos")
                                        .font(.headline)
                                    Text("Mapeia paredes, moveis e tira fotos reais")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    } else {
                        Label(
                            "Este aparelho nao possui sensor LiDAR (necessario iPhone Pro 12 ou superior).",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .foregroundColor(.orange)
                        .font(.subheadline)
                    }
                } footer: {
                    Text("Tudo fica salvo direto no seu iPhone (3D .usdz, planta .json com medidas e fotos) — acessivel tambem pelo app Arquivos.")
                }

                // Saved scans section
                Section("Comodos da Casa (\(store.scans.count))") {
                    if store.scans.isEmpty {
                        Text("Nenhum comodo escaneado ainda. Toque em 'Novo Scan LiDAR + Fotos' acima.")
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
                            for index in offsets {
                                store.delete(scan: store.scans[index])
                            }
                        }
                    }
                }
            }
            .navigationTitle("House LiDAR 3D")
            .fullScreenCover(isPresented: $showingScanner) {
                RoomScannerSheet { capturedRoom, name, photos in
                    do {
                        _ = try store.save(capturedRoom: capturedRoom, name: name, photos: photos)
                    } catch {
                        alertMessage = "Erro ao salvar escaneamento: \(error.localizedDescription)"
                    }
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
