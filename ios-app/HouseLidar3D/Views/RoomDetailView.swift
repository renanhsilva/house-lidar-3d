import SwiftUI
import QuickLook

struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

struct Floorplan2DView: View {
    let blueprint: RoomBlueprint

    var body: some View {
        Canvas { context, size in
            let allItems = blueprint.walls + blueprint.doors + blueprint.windows + blueprint.openings + blueprint.objects
            guard !allItems.isEmpty else { return }

            var minX = Float.greatestFiniteMagnitude
            var maxX = -Float.greatestFiniteMagnitude
            var minZ = Float.greatestFiniteMagnitude
            var maxZ = -Float.greatestFiniteMagnitude

            for item in allItems {
                let half = max(item.widthMeters, item.depthMeters) * 0.6
                minX = min(minX, item.positionX - half)
                maxX = max(maxX, item.positionX + half)
                minZ = min(minZ, item.positionZ - half)
                maxZ = max(maxZ, item.positionZ + half)
            }

            let spanX = max(maxX - minX, 1.0)
            let spanZ = max(maxZ - minZ, 1.0)
            let padding: CGFloat = 24
            let scale = min((size.width - padding * 2) / CGFloat(spanX), (size.height - padding * 2) / CGFloat(spanZ))

            let offsetX = (size.width - CGFloat(spanX) * scale) / 2
            let offsetY = (size.height - CGFloat(spanZ) * scale) / 2

            func drawBox(_ item: BlueprintElement, color: Color, fillOpacity: Double) {
                let cx = offsetX + CGFloat(item.positionX - minX) * scale
                let cy = offsetY + CGFloat(item.positionZ - minZ) * scale
                let w = max(CGFloat(item.widthMeters) * scale, 4)
                let d = max(CGFloat(item.depthMeters) * scale, 4)

                // Extract yaw angle around Y axis from column-major 4x4 transform
                let angle: Double = item.transform.count == 16
                    ? Double(atan2(item.transform[2], item.transform[0]))
                    : 0

                var ctx = context
                ctx.translateBy(x: cx, y: cy)
                ctx.rotate(by: .radians(angle))

                let rect = CGRect(x: -w / 2, y: -d / 2, width: w, height: d)
                ctx.fill(Path(rect), with: .color(color.opacity(fillOpacity)))
                ctx.stroke(Path(rect), with: .color(color), lineWidth: 1.5)
            }

            for wall in blueprint.walls { drawBox(wall, color: .white, fillOpacity: 0.9) }
            for door in blueprint.doors { drawBox(door, color: .orange, fillOpacity: 0.85) }
            for window in blueprint.windows { drawBox(window, color: .cyan, fillOpacity: 0.75) }
            for opening in blueprint.openings { drawBox(opening, color: .green, fillOpacity: 0.85) }
            for obj in blueprint.objects { drawBox(obj, color: .indigo, fillOpacity: 0.55) }
        }
        .background(Color(red: 0.06, green: 0.09, blue: 0.16))
        .cornerRadius(14)
    }
}

struct RoomDetailView: View {
    let scan: SavedScan
    @ObservedObject var store: ScanStore

    @State private var showing3DPreview = false
    @State private var showingMesh = false
    @State private var showingPlan = false
    @State private var selectedPhotoURL: URL?

    private var blueprint: RoomBlueprint? {
        store.loadBlueprint(for: scan)
    }

    private var photoURLs: [URL] {
        store.photoURLs(for: scan)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if FileManager.default.fileExists(atPath: store.meshURL(for: scan).path) {
                    Button {
                        showingMesh = true
                    } label: {
                        Label("Explorar malha LiDAR", systemImage: "view.3d")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    ShareLink(item: store.meshURL(for: scan)) {
                        Label("Exportar malha 3D (.ply)", systemImage: "square.and.arrow.up")
                    }
                }
                if FileManager.default.fileExists(atPath: store.pdfURL(for: scan).path) {
                    HStack {
                        Button("Planta com medidas") { showingPlan = true }
                        Spacer()
                        ShareLink(item: store.pdfURL(for: scan)) {
                            Label("PDF", systemImage: "square.and.arrow.up")
                        }
                    }
                    .buttonStyle(.bordered)
                }
                // Primary 3D & Export actions
                VStack(spacing: 10) {
                    Button {
                        showing3DPreview = true
                    } label: {
                        Label("Abrir Modelo 3D / AR", systemImage: "cube.transparent.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                    }

                    HStack(spacing: 10) {
                        ShareLink(item: store.usdzURL(for: scan)) {
                            Label("Exportar .USDZ", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)

                        ShareLink(item: store.jsonURL(for: scan)) {
                            Label("Exportar Planta .JSON", systemImage: "doc.text")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                // 2D Floorplan preview
                if let bp = blueprint {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Planta Baixa 2D")
                            .font(.headline)

                        Floorplan2DView(blueprint: bp)
                            .frame(height: 240)

                        HStack(spacing: 14) {
                            Label("Paredes (\(bp.walls.count))", systemImage: "square.fill")
                                .foregroundColor(.primary)
                            Label("Portas (\(bp.doors.count))", systemImage: "square.fill")
                                .foregroundColor(.orange)
                            Label("Janelas (\(bp.windows.count))", systemImage: "square.fill")
                                .foregroundColor(.cyan)
                            Label("Moveis (\(bp.objects.count))", systemImage: "square.fill")
                                .foregroundColor(.indigo)
                        }
                        .font(.caption2)
                    }

                    // Furniture & object inventory with exact dimensions
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Moveis e Objetos Detectados (\(bp.objects.count))")
                            .font(.headline)

                        if bp.objects.isEmpty {
                            Text("Nenhum movel grande identificado neste comodo.")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(bp.objects) { obj in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(obj.localizedCategory)
                                            .font(.subheadline.weight(.semibold))
                                        Text(String(
                                            format: "L: %.2fm • P: %.2fm • A: %.2fm",
                                            obj.widthMeters, obj.depthMeters, obj.heightMeters
                                        ))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "ruler")
                                        .foregroundColor(.indigo)
                                }
                                .padding(10)
                                .background(Color(.secondarySystemBackground))
                                .cornerRadius(10)
                            }
                        }
                    }

                    // Walls dimensions summary
                    if !bp.walls.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Medidas das Paredes (\(bp.walls.count))")
                                .font(.headline)

                            ForEach(Array(bp.walls.enumerated()), id: \.element.id) { idx, wall in
                                HStack {
                                    Text("Parede \(idx + 1)")
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Text(String(
                                        format: "%.2fm larg. × %.2fm alt.",
                                        wall.widthMeters, wall.heightMeters
                                    ))
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }

                // Captured reference photos (colors & small objects)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Fotos de Referencia (\(photoURLs.count))")
                            .font(.headline)
                        Spacer()
                        if !photoURLs.isEmpty {
                            ShareLink(items: photoURLs) {
                                Label("Exportar Fotos", systemImage: "photo.on.rectangle.angled")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                    }

                    if photoURLs.isEmpty {
                        Text("Nenhuma foto capturada neste escaneamento.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                            ForEach(photoURLs, id: \.self) { url in
                                if let uiImage = UIImage(contentsOfFile: url.path) {
                                    Image(uiImage: uiImage)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(height: 100)
                                        .clipped()
                                        .cornerRadius(8)
                                        .onTapGesture {
                                            selectedPhotoURL = url
                                        }
                                }
                            }
                        }
                    }
                }

                Text("Dica: Todos os arquivos deste comodo (modelo3d.usdz, planta.json e pasta fotos/) tambem ficam acessiveis direto no app Arquivos do iPhone em 'No Meu iPhone > House LiDAR 3D > Scans'.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.top, 6)
            }
            .padding()
        }
        .navigationTitle(scan.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingPlan) {
            QuickLookPreview(url: store.pdfURL(for: scan))
        }
        .sheet(isPresented: $showingMesh) {
            MeshPreview(url: store.meshURL(for: scan))
        }
        .sheet(isPresented: $showing3DPreview) {
            QuickLookPreview(url: store.usdzURL(for: scan))
                .ignoresSafeArea()
        }
        .sheet(isPresented: Binding(
            get: { selectedPhotoURL != nil },
            set: { if !$0 { selectedPhotoURL = nil } }
        )) {
            if let url = selectedPhotoURL, let img = UIImage(contentsOfFile: url.path) {
                NavigationStack {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .padding()
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                ShareLink(item: url)
                            }
                            ToolbarItem(placement: .navigationBarTrailing) {
                                Button("Fechar") { selectedPhotoURL = nil }
                            }
                        }
                }
            }
        }
    }
}
