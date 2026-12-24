import UIKit
import Foundation

@main
struct PackageSmoke {
    static func main() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        let images = folder.appendingPathComponent("fotos")
        try fm.createDirectory(at: images, withIntermediateDirectories: true)
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 50)).jpegData(withCompressionQuality: 0.9) {
            UIColor.blue.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 30, height: 50))
        }
        let matrix: [Float] = [1,0,0,0, 0,1,0,0, 0,0,1,0, 2,1,3,1]
        let east: [Float] = [0,0,1,0, 0,1,0,0, -1,0,0,0, 4,1,3,1]
        let floorTransform: [Float] = [1,0,0,0, 0,0,1,0, 0,-1,0,0, 2,0,3,1]
        let wall = BlueprintElement(id: "wall", type: "wall", category: "wall",
                                    dimensions: [4, 2.6, 0.08], transform: matrix)
        let table = BlueprintElement(id: "table", type: "object", category: "table",
                                     dimensions: [1, 1, 2], transform: east)
        let floor = BlueprintElement(id: "floor", type: "floor", category: "floor",
                                     dimensions: [4, 4, 0.08], transform: floorTransform,
                                     polygonCorners: [[-2,-2,0],[2,-2,0],[2,2,0],[-2,2,0]])
        let calibration = PhotoCalibration(
            intrinsics: [1000,0,0, 0,1000,0, 15,25,1],
            sensorWidth: 50, sensorHeight: 30,
            outputWidth: 30, outputHeight: 50,
            clockwiseRotationDegrees: 90, tracking: "normal"
        )
        var shots: [CapturedPhotoMeta] = []
        let buffer = PhotoBuffer()
        for n in 1...81 {
            let name = String(format: "foto_%06d.jpg", n)
            let url = try buffer.store(jpeg)
            try fm.linkItem(at: url, to: images.appendingPathComponent(name))
            shots.append(CapturedPhotoMeta(id: String(n), fileName: name, capturedAt: "test",
                                           cameraTransform: n <= 40 ? matrix : east,
                                           calibration: calibration, section: n <= 40 ? 1 : 2))
        }
        let room = RoomBlueprint(id: "test", name: "Casa", createdAt: "test", walls: [wall],
                                 doors: [], windows: [], openings: [], floors: [floor],
                                 objects: [table], photos: shots,
                                 sectionCount: 2, structureMerged: true)
        try JSONEncoder().encode(room).write(to: folder.appendingPathComponent("planta.json"))
        let zip = try ScanPackage.build(folder: folder)
        try fm.copyItem(at: zip, to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
}
