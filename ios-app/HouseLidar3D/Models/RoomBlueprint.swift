import Foundation
import RoomPlan
import simd

struct BlueprintElement: Codable, Identifiable {
    let id: String
    let type: String
    let category: String
    let dimensions: [Float] // [width, height, depth] in meters
    let transform: [Float]  // 16 floats column-major
    var polygonCorners: [[Float]]? = nil // Optional local-plane corners (iOS 17+ floors/walls)

    var widthMeters: Float { dimensions.count > 0 ? dimensions[0] : 0 }
    var heightMeters: Float { dimensions.count > 1 ? dimensions[1] : 0 }
    var depthMeters: Float { dimensions.count > 2 ? dimensions[2] : 0 }

    var positionX: Float { transform.count == 16 ? transform[12] : 0 }
    var positionY: Float { transform.count == 16 ? transform[13] : 0 }
    var positionZ: Float { transform.count == 16 ? transform[14] : 0 }

    var localizedCategory: String {
        switch category.lowercased() {
        case "chair": return "Cadeira"
        case "table": return "Mesa"
        case "sofa": return "Sofa"
        case "bed": return "Cama"
        case "storage": return "Armario / Estante"
        case "television": return "TV"
        case "refrigerator": return "Geladeira"
        case "stove": return "Fogao"
        case "oven": return "Forno"
        case "dishwasher": return "Lava-loucas"
        case "washerdryer": return "Lavadora / Secadora"
        case "sink": return "Pia"
        case "bathtub": return "Banheira"
        case "toilet": return "Vaso Sanitario"
        case "fireplace": return "Lareira"
        case "stairs": return "Escada"
        default: return category.capitalized
        }
    }
}

struct CapturedPhotoMeta: Codable, Identifiable {
    let id: String
    let fileName: String
    let capturedAt: String
    let cameraTransform: [Float]
    var calibration: PhotoCalibration?
    var section: Int?

    var pose: CameraPose? { CameraPose(cameraTransform) }
}

struct PhotoCalibration: Codable {
    let intrinsics: [Float]
    let sensorWidth: Int
    let sensorHeight: Int
    var outputWidth: Int? = nil
    var outputHeight: Int? = nil
    let clockwiseRotationDegrees: Int
    let tracking: String
}

struct CameraPose: Codable {
    let position: [Float]
    let forward: [Float]
    let headingDegrees: Float?
    let elevationDegrees: Float

    init?(_ matrix: [Float]) {
        guard matrix.count == 16 else { return nil }
        position = Array(matrix[12...14])
        let x = -matrix[8], y = -matrix[9], z = -matrix[10]
        forward = [x, y, z]
        let horizontal = hypot(x, z)
        let angle = atan2(x, -z) * 180 / Float.pi
        headingDegrees = horizontal < 0.001 ? nil : (angle < 0 ? angle + 360 : angle)
        elevationDegrees = atan2(y, horizontal) * 180 / Float.pi
    }
}

struct RoomBlueprint: Codable {
    let id: String
    let name: String
    let createdAt: String
    let walls: [BlueprintElement]
    let doors: [BlueprintElement]
    let windows: [BlueprintElement]
    let openings: [BlueprintElement]
    var floors: [BlueprintElement]? = nil
    let objects: [BlueprintElement]
    let photos: [CapturedPhotoMeta]
    var sectionCount: Int?
    var structureMerged: Bool?

    static func from(
        capturedRoom: HouseCapture,
        id: String,
        name: String,
        photos: [CapturedPhotoMeta]
    ) -> RoomBlueprint {
        let iso = ISO8601DateFormatter().string(from: Date())
        let mappedFloors = capturedRoom.floors.map { mapSurface($0, type: "floor") }
        return RoomBlueprint(
            id: id,
            name: name,
            createdAt: iso,
            walls: capturedRoom.walls.map { mapSurface($0, type: "wall") },
            doors: capturedRoom.doors.map { mapSurface($0, type: "door") },
            windows: capturedRoom.windows.map { mapSurface($0, type: "window") },
            openings: capturedRoom.openings.map { mapSurface($0, type: "opening") },
            floors: mappedFloors.isEmpty ? nil : mappedFloors,
            objects: capturedRoom.objects.map { mapObject($0) },
            photos: photos,
            sectionCount: capturedRoom.rooms.count,
            structureMerged: capturedRoom.merged
        )
    }

    private static func mapSurface(_ surface: CapturedRoom.Surface, type: String) -> BlueprintElement {
        var corners: [[Float]]? = nil
        if #available(iOS 17.0, *), !surface.polygonCorners.isEmpty {
            corners = surface.polygonCorners.map { [$0.x, $0.y, $0.z] }
        }
        return BlueprintElement(
            id: surface.identifier.uuidString,
            type: type,
            category: String(describing: surface.category),
            dimensions: [surface.dimensions.x, surface.dimensions.y, max(surface.dimensions.z, 0.08)],
            transform: flattenMatrix(surface.transform),
            polygonCorners: corners
        )
    }

    private static func mapObject(_ object: CapturedRoom.Object) -> BlueprintElement {
        BlueprintElement(
            id: object.identifier.uuidString,
            type: "object",
            category: String(describing: object.category),
            dimensions: [object.dimensions.x, object.dimensions.y, object.dimensions.z],
            transform: flattenMatrix(object.transform)
        )
    }

    static func flattenMatrix(_ m: simd_float4x4) -> [Float] {
        [
            m.columns.0.x, m.columns.0.y, m.columns.0.z, m.columns.0.w,
            m.columns.1.x, m.columns.1.y, m.columns.1.z, m.columns.1.w,
            m.columns.2.x, m.columns.2.y, m.columns.2.z, m.columns.2.w,
            m.columns.3.x, m.columns.3.y, m.columns.3.z, m.columns.3.w
        ]
    }
}

final class PhotoBuffer {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    func store(_ jpeg: Data) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(UUID().uuidString + ".jpg")
        try jpeg.write(to: url, options: .atomic)
        return url
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}

struct CapturedPhotoDraft {
    let buffer: PhotoBuffer
    let fileURL: URL
    let cameraTransform: [Float]
    let capturedAt: Date
    let calibration: PhotoCalibration
    let section: Int
}

struct SavedScan: Identifiable, Codable, Hashable {
    let id: String
    var name: String
    let createdAt: Date
    let wallCount: Int
    let objectCount: Int
    let photoCount: Int
}

@MainActor
final class ScanStore: ObservableObject {
    @Published var scans: [SavedScan] = []

    private let fileManager = FileManager.default

    var scansRootDirectory: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Scans", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private var indexURL: URL {
        scansRootDirectory.appendingPathComponent("index.json")
    }

    init() {
        loadIndex()
    }

    func folderURL(for scan: SavedScan) -> URL {
        scansRootDirectory.appendingPathComponent(scan.id, isDirectory: true)
    }

    func usdzURL(for scan: SavedScan) -> URL {
        folderURL(for: scan).appendingPathComponent("modelo3d.usdz")
    }

    func meshURL(for scan: SavedScan) -> URL {
        folderURL(for: scan).appendingPathComponent("lidar.ply")
    }

    func pdfURL(for scan: SavedScan) -> URL {
        folderURL(for: scan).appendingPathComponent("planta.pdf")
    }

    func jsonURL(for scan: SavedScan) -> URL {
        folderURL(for: scan).appendingPathComponent("planta.json")
    }

    func photosFolderURL(for scan: SavedScan) -> URL {
        folderURL(for: scan).appendingPathComponent("fotos", isDirectory: true)
    }

    func photoURLs(for scan: SavedScan) -> [URL] {
        let dir = photosFolderURL(for: scan)
        guard let files = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        return files.filter { $0.pathExtension.lowercased() == "jpg" }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func loadBlueprint(for scan: SavedScan) -> RoomBlueprint? {
        guard let data = try? Data(contentsOf: jsonURL(for: scan)) else { return nil }
        return try? JSONDecoder().decode(RoomBlueprint.self, from: data)
    }

    func save(capturedRoom: HouseCapture, name: String, photos: [CapturedPhotoDraft], mesh: LidarMesh?) async throws {
        let id = UUID().uuidString
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Casa \(scans.count + 1)"
            : name.trimmingCharacters(in: .whitespacesAndNewlines)

        let scan = SavedScan(
            id: id,
            name: cleanName,
            createdAt: Date(),
            wallCount: capturedRoom.walls.count,
            objectCount: capturedRoom.objects.count,
            photoCount: photos.count
        )

        let scanDir = folderURL(for: scan)
        let photosDir = photosFolderURL(for: scan)
        try fileManager.createDirectory(at: photosDir, withIntermediateDirectories: true)

        var committed = false
        defer {
            if !committed { try? fileManager.removeItem(at: scanDir) }
        }
        let output = meshURL(for: scan)
        try await Task.detached(priority: .userInitiated) {
            try mesh?.export(to: output)
        }.value

        // 1. Export USDZ (native Apple 3D model)
        try capturedRoom.export(usdzURL(for: scan))
        try JSONEncoder().encode(capturedRoom.rooms).write(
            to: scanDir.appendingPathComponent("roomplan.json"), options: .atomic
        )

        // 2. Save captured photos (colors, textures, small objects context)
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var photoMetas: [CapturedPhotoMeta] = []
        for (idx, draft) in photos.enumerated() {
            let fileName = String(format: "foto_%06d.jpg", idx + 1)
            let dest = photosDir.appendingPathComponent(fileName)
            do {
                try fileManager.linkItem(at: draft.fileURL, to: dest)
            } catch {
                try fileManager.copyItem(at: draft.fileURL, to: dest)
            }
            photoMetas.append(CapturedPhotoMeta(
                id: UUID().uuidString,
                fileName: fileName,
                capturedAt: isoFormatter.string(from: draft.capturedAt),
                cameraTransform: draft.cameraTransform,
                calibration: draft.calibration,
                section: draft.section
            ))
        }

        // 3. Export JSON blueprint (walls, doors, windows, furniture dimensions + photo metadata)
        let blueprint = RoomBlueprint.from(
            capturedRoom: capturedRoom,
            id: id,
            name: cleanName,
            photos: photoMetas
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        let jsonData = try encoder.encode(blueprint)
        try jsonData.write(to: jsonURL(for: scan), options: .atomic)

        try FloorPlanPDF.write(blueprint, to: pdfURL(for: scan))
        let updated = [scan] + scans
        try JSONEncoder().encode(updated).write(to: indexURL, options: .atomic)
        scans = updated
        committed = true
    }

    func delete(scan: SavedScan) {
        try? fileManager.removeItem(at: folderURL(for: scan))
        scans.removeAll { $0.id == scan.id }
        persistIndex()
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([SavedScan].self, from: data) else {
            scans = []
            return
        }
        scans = decoded
    }

    private func persistIndex() {
        if let data = try? JSONEncoder().encode(scans) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }
}
