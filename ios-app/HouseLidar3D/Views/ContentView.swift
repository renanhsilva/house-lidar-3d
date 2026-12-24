import SwiftUI
import RoomPlan

struct ContentView: View {
    @StateObject private var store = ScanStore()
    @AppStorage("serverURL") private var serverURL = "http://192.168.1.10:3000"

    @State private var showingScanner = false
    @State private var connectionStatus: String?
    @State private var isTestingConnection = false
    @State private var uploadingScanID: String?
    @State private var alertMessage: String?

    private var lidarSupported: Bool {
        RoomCaptureSession.isSupported
    }

    var body: some View {
        NavigationStack {
            List {
                // Server configuration section
                Section {
                    HStack {
                        Image(systemName: "desktopcomputer")
                            .foregroundColor(.blue)
                        TextField("http://192.168.x.x:3000", text: $serverURL)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }

                    Button {
                        Task { await testConnection() }
                    } label: {
                        HStack {
                            if isTestingConnection {
                                ProgressView()
                                    .padding(.trailing, 4)
                            }
                            Text("Testar conexao com o PC")
                            Spacer()
                            if let status = connectionStatus {
                                Text(status)
                                    .font(.caption)
                                    .foregroundColor(status.contains("Conectado") ? .green : .red)
                            }
                        }
                    }
                } header: {
                    Text("Servidor 3D no PC (Wi-Fi)")
                } footer: {
                    Text("Abra o servidor no Windows e digite aqui o endereco IP exibido no terminal.")
                }

                // Scan trigger section
                Section {
                    if lidarSupported {
                        Button {
                            showingScanner = true
                        } label: {
                            HStack {
                                Image(systemName: "camera.metering.matrix")
                                    .font(.title2)
                                    .foregroundColor(.white)
                                    .frame(width: 40, height: 40)
                                    .background(Color.blue)
                                    .cornerRadius(10)
                                VStack(alignment: .leading) {
                                    Text("Novo Scan LiDAR")
                                        .font(.headline)
                                    Text("Escanear um comodo em 3D")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    } else {
                        Label(
                            "Este aparelho nao possui sensor LiDAR (necessario iPhone Pro 12 ou superior).",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .foregroundColor(.orange)
                        .font(.subheadline)
                    }
                }

                // Saved scans section
                Section("Comodos Escaneados (\(store.scans.count))") {
                    if store.scans.isEmpty {
                        Text("Nenhum comodo escaneado ainda. Toque em 'Novo Scan LiDAR' acima.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(store.scans) { scan in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(scan.name)
                                            .font(.headline)
                                        Text("\(scan.wallCount) paredes • \(scan.objectCount) objetos")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    if scan.uploaded {
                                        Label("Enviado", systemImage: "checkmark.circle.fill")
                                            .font(.caption)
                                            .foregroundColor(.green)
                                    }
                                }

                                HStack(spacing: 12) {
                                    Button {
                                        Task { await uploadScan(scan) }
                                    } label: {
                                        if uploadingScanID == scan.id {
                                            ProgressView()
                                                .frame(maxWidth: .infinity)
                                        } else {
                                            Label("Enviar pro PC", systemImage: "icloud.and.arrow.up")
                                                .font(.subheadline.weight(.medium))
                                                .frame(maxWidth: .infinity)
                                        }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(uploadingScanID != nil)

                                    ShareLink(item: store.usdzURL(for: scan)) {
                                        Label("USDZ", systemImage: "square.and.arrow.up")
                                            .font(.subheadline)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .padding(.vertical, 4)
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
                RoomScannerSheet { capturedRoom, name in
                    do {
                        _ = try store.save(capturedRoom: capturedRoom, name: name)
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

    private func testConnection() async {
        isTestingConnection = true
        defer { isTestingConnection = false }
        do {
            connectionStatus = try await ServerUploader.checkHealth(serverURLString: serverURL)
        } catch {
            connectionStatus = "Sem conexao"
            alertMessage = error.localizedDescription
        }
    }

    private func uploadScan(_ scan: SavedScan) async {
        uploadingScanID = scan.id
        defer { uploadingScanID = nil }
        do {
            try await ServerUploader.upload(
                scan: scan,
                jsonURL: store.jsonURL(for: scan),
                usdzURL: store.usdzURL(for: scan),
                serverURLString: serverURL
            )
            store.markUploaded(scanID: scan.id)
            alertMessage = "'\(scan.name)' enviado com sucesso! Abra o visualizador 3D no seu PC."
        } catch {
            alertMessage = "Falha ao enviar: \(error.localizedDescription)"
        }
    }
}
