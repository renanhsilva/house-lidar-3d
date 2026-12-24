import Foundation
import RoomPlan
import simd

// Every section in a walk is captured in the same, continuously tracked AR world.
struct HouseCapture {
    typealias Surface = CapturedRoom.Surface
    let walls: [Surface]
    let doors: [Surface]
    let windows: [Surface]
    let openings: [Surface]
    let floors: [Surface]
    let objects: [CapturedRoom.Object]
    let rooms: [CapturedRoom]
    let merged: Bool
    let export: (URL) throws -> Void

    static func assemble(_ parts: [CapturedRoom]) async -> HouseCapture {
        if #available(iOS 17.0, *), parts.count > 1,
           let house = try? await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: parts),
           !house.walls.isEmpty, house.rooms.count == parts.count {
            return HouseCapture(walls: house.walls, doors: house.doors, windows: house.windows,
                                openings: house.openings, floors: house.floors,
                                objects: house.objects, rooms: parts,
                                merged: true, export: { url in
                try house.export(to: url, exportOptions: .parametric)
            })
        }
        let collectedFloors: [Surface]
        if #available(iOS 17.0, *) {
            collectedFloors = parts.flatMap(\.floors)
        } else {
            collectedFloors = []
        }
        // Keep the common coordinates even if RoomPlan cannot merge a particular doorway.
        return HouseCapture(walls: parts.flatMap(\.walls), doors: parts.flatMap(\.doors),
                            windows: parts.flatMap(\.windows), openings: parts.flatMap(\.openings),
                            floors: collectedFloors,
                            objects: parts.flatMap(\.objects), rooms: parts, merged: parts.count == 1,
                            export: { url in
            if let room = parts.first, parts.count == 1 {
                try room.export(to: url, exportOptions: .parametric)
            }
        })
    }
}

struct DoorCrossing {
    private var previous: SIMD4<Float>?
    private var started = Date()
    private var side: [UUID: Float] = [:]

    mutating func crossed(room: CapturedRoom, camera: SIMD4<Float>) -> Bool {
        defer { previous = camera }
        guard let previous, room.walls.count >= 2,
              Date().timeIntervalSince(started) > 5 else { return false }
        guard simd_distance(previous, camera) < 1.5 else {
            side.removeAll()
            return false
        }
        for portal in room.doors + room.openings {
            let local = simd_inverse(portal.transform) * camera
            let halfWidth = portal.dimensions.x / 2
            if abs(local.x) > halfWidth + 0.1 || abs(local.y) > portal.dimensions.y / 2 + 0.15 {
                side[portal.identifier] = nil
                continue
            }
            guard abs(local.z) > 0.12 else { continue }
            let before = side.updateValue(local.z, forKey: portal.identifier)
            if let before, before * local.z < 0, abs(local.z) < 0.9 { return true }
        }
        return false
    }
}
