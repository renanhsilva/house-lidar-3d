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
    var pose: CameraPose? = nil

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

            if let p = pose?.position {
                minX = min(minX, p[0])
                maxX = max(maxX, p[0])
                minZ = min(minZ, p[2])
                maxZ = max(maxZ, p[2])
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
            if let pose {
                context.translateBy(x: offsetX + CGFloat(pose.position[0] - minX) * scale,
                                    y: offsetY + CGFloat(pose.position[2] - minZ) * scale)
                context.fill(Path(ellipseIn: CGRect(x: -5, y: -5, width: 10, height: 10)), with: .color(.red))
                if let angle = pose.headingDegrees {
                    context.rotate(by: .degrees(Double(angle)))
                    var arrow = Path()
                    arrow.move(to: CGPoint(x: 0, y: -22))
                    arrow.addLine(to: CGPoint(x: -7, y: -5))
                    arrow.addLine(to: CGPoint(x: 7, y: -5))
                    arrow.closeSubpath()
                    context.fill(arrow, with: .color(.red))
                }
            }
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
                PackageButton(folder: store.folderURL(for: scan))
                    .buttonStyle(.borderedProminent)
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
                if FileManager.default.fileExists(atPath: store.usdzURL(for: scan).path) {
                    HStack {
                        Button("Abrir modelo 3D / AR") { showing3DPreview = true }
                        Spacer()
                        ShareLink(item: store.usdzURL(for: scan)) {
                            Label("USDZ", systemImage: "square.and.arrow.up")
                        }
                    }
                    .buttonStyle(.bordered)
                }
                ShareLink(item: store.jsonURL(for: scan)) {
                    Label("Exportar planta JSON", systemImage: "square.and.arrow.up")
                }

                // 2D Floorplan preview
                if let bp = blueprint {
                    VStack(alignment: .leading, spacing: 8) {
                        if bp.structureMerged == false {
                            Text("Trechos no mesmo mapa, com possível repetição de paredes na junção. Confira a planta antes de usar as medidas.")
                                .font(.footnote)
                                .foregroundColor(.orange)
                        }
                        Text("Planta baixa")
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
                                Button { selectedPhotoURL = url } label: {
                                    PhotoThumbnail(url: url)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Text("Arquivos → No Meu iPhone → House LiDAR 3D → Scans")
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
                    VStack(spacing: 8) {
                        Image(uiImage: img).resizable().scaledToFit()
                        if let bp = blueprint,
                           let pose = bp.photos.first(where: { $0.fileName == url.lastPathComponent })?.pose {
                            Floorplan2DView(blueprint: bp, pose: pose)
                                .frame(height: 170)
                            HStack {
                                if let angle = pose.headingDegrees {
                                    Text(String(format: "Direção %.1f°", angle))
                                }
                                Text(String(format: "Inclinação %.1f°", pose.elevationDegrees))
                            }
                            .font(.caption.monospacedDigit())
                        }
                    }
                    .padding()
                    .navigationTitle(url.lastPathComponent)
                    .navigationBarTitleDisplayMode(.inline)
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
