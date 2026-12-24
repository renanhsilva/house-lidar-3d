import Foundation
import RoomPlan
import simd

struct BlueprintElement: Codable, Identifiable {
    let id: String
    let type: String
    let category: String
    let dimensions: [Float] // [width, height, depth] in meters
    let transform: [Float]  // 16 floats column-major (matches Three.js Matrix4.fromArray)
}

struct RoomBlueprint: Codable {
    let id: String
    let name: String
    let createdAt: String
    let walls: [BlueprintElement]
    let doors: [BlueprintElement]
    let windows: [BlueprintElement]
    let openings: [BlueprintElement]
    let objects: [BlueprintElement]

    static func from(capturedRoom: CapturedRoom, id: String, name: String) -> RoomBlueprint {
        let iso = ISO8601DateFormatter().string(from: Date())
        return RoomBlueprint(
            id: id,
            name: name,
            createdAt: iso,
            walls: capturedRoom.walls.map { mapSurface($0, type: "wall") },
            doors: capturedRoom.doors.map { mapSurface($0, type: "door") },
            windows: capturedRoom.windows.map { mapSurface($0, type: "window") },
            openings: capturedRoom.openings.map { mapSurface($0, type: "opening") },
            objects: capturedRoom.objects.map { mapObject($0) }
        )
    }

    private static func mapSurface(_ surface: CapturedRoom.Surface, type: String) -> BlueprintElement {
        BlueprintElement(
            id: surface.identifier.uuidString,
            type: type,
            category: String(describing: surface.category),
            dimensions: [surface.dimensions.x, surface.dimensions.y, max(surface.dimensions.z, 0.08)],
            transform: flattenMatrix(surface.transform)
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

    private static func flattenMatrix(_ m: simd_float4x4) -> [Float] {
        [
            m.columns.0.x, m.columns.0.y, m.columns.0.z, m.columns.0.w,
            m.columns.1.x, m.columns.1.y, m.columns.1.z, m.columns.1.w,
            m.columns.2.x, m.columns.2.y, m.columns.2.z, m.columns.2.w,
            m.columns.3.x, m.columns.3.y, m.columns.3.z, m.columns.3.w
        ]
    }
}

struct SavedScan: Identifiable, Codable {
    let id: String
    var name: String
    let createdAt: Date
    let wallCount: Int
    let objectCount: Int
    var uploaded: Bool

    var usdzFileName: String { "\(id).usdz" }
    var jsonFileName: String { "\(id).json" }
}

@MainActor
final class ScanStore: ObservableObject {
    @Published var scans: [SavedScan] = []

    private let fileManager = FileManager.default

    var scansDirectory: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Scans", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private var indexURL: URL {
        scansDirectory.appendingPathComponent("index.json")
    }

    init() {
        loadIndex()
    }

    func usdzURL(for scan: SavedScan) -> URL {
        scansDirectory.appendingPathComponent(scan.usdzFileName)
    }

    func jsonURL(for scan: SavedScan) -> URL {
        scansDirectory.appendingPathComponent(scan.jsonFileName)
    }

    func save(capturedRoom: CapturedRoom, name: String) throws -> SavedScan {
        let id = UUID().uuidString
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Comodo \(scans.count + 1)"
            : name.trimmingCharacters(in: .whitespacesAndNewlines)

        let scan = SavedScan(
            id: id,
            name: cleanName,
            createdAt: Date(),
            wallCount: capturedRoom.walls.count,
            objectCount: capturedRoom.objects.count,
            uploaded: false
        )

        // Export USDZ (native Apple 3D format)
        let usdzDestination = usdzURL(for: scan)
        try capturedRoom.export(to: usdzDestination, exportOptions: .parametric)

        // Export JSON blueprint (exact geometry + transforms for Three.js viewer)
        let blueprint = RoomBlueprint.from(capturedRoom: capturedRoom, id: id, name: cleanName)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        let jsonData = try encoder.encode(blueprint)
        try jsonData.write(to: jsonURL(for: scan), options: .atomic)

        scans.insert(scan, at: 0)
        persistIndex()
        return scan
    }

    func markUploaded(scanID: String) {
        if let idx = scans.firstIndex(where: { $0.id == scanID }) {
            scans[idx].uploaded = true
            persistIndex()
        }
    }

    func delete(scan: SavedScan) {
        try? fileManager.removeItem(at: usdzURL(for: scan))
        try? fileManager.removeItem(at: jsonURL(for: scan))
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
