import SwiftUI
import SceneKit

struct MeshPreview: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var scene: SCNScene?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Group {
                if let scene {
                    SceneView(scene: scene, pointOfView: scene.rootNode.childNode(withName: "camera", recursively: false),
                              options: [.allowsCameraControl])
                } else if failed {
                    Text("Não foi possível abrir a malha.")
                } else {
                    ProgressView("Carregando malha…")
                }
            }
            .navigationTitle("Malha LiDAR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fechar") { dismiss() } }
            .task {
                let file = url
                scene = await Task.detached(priority: .userInitiated) { Self.read(file) }.value
                failed = scene == nil
            }
        }
    }

    // Only the binary layout written by LidarMesh.export is supported here.
    nonisolated private static func read(_ url: URL) -> SCNScene? {
        guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe),
              let header = bytes.prefix(2048).range(of: Data("end_header\n".utf8)),
              let text = String(data: bytes.prefix(header.upperBound), encoding: .ascii) else { return nil }
        func count(_ key: String) -> Int? {
            let line = text.split(separator: "\n").first { $0.hasPrefix("element \(key) ") }
            return line.flatMap { Int($0.dropFirst(key.count + 9)) }
        }
        guard let n = count("vertex"), let m = count("face"),
              n > 0, m > 0, n <= bytes.count / 15, m <= bytes.count / 14,
              header.upperBound + n * 15 + m * 14 == bytes.count else { return nil }
        var vertices = [SCNVector3]()
        var colors = [Float]()
        var indices = [Int32]()
        vertices.reserveCapacity(n)
        colors.reserveCapacity(n * 4)
        indices.reserveCapacity(m * 3)
        let valid = bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            var pos = header.upperBound
            for _ in 0..<n {
                let x = raw.loadUnaligned(fromByteOffset: pos, as: Float.self)
                let y = raw.loadUnaligned(fromByteOffset: pos + 4, as: Float.self)
                let z = raw.loadUnaligned(fromByteOffset: pos + 8, as: Float.self)
                guard x.isFinite, y.isFinite, z.isFinite else { return false }
                vertices.append(SCNVector3(x, y, z))
                for c in 12...14 { colors.append(Float(raw[pos + c]) / 255) }
                colors.append(1)
                pos += 15
            }
            for _ in 0..<m {
                guard raw[pos] == 3 else { return false }
                for c in 0..<3 {
                    let i = raw.loadUnaligned(fromByteOffset: pos + 1 + c * 4, as: Int32.self)
                    guard i >= 0, Int(i) < n else { return false }
                    indices.append(i)
                }
                pos += 14
            }
            return true
        }
        guard valid else { return nil }
        let rgb = SCNGeometrySource(data: colors.withUnsafeBytes { Data($0) }, semantic: .color,
                                    vectorCount: n, usesFloatComponents: true, componentsPerVector: 4,
                                    bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
        let triangles = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), rgb], elements: [triangles])
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.isDoubleSided = false
        geometry.materials = [material]
        let scene = SCNScene()
        scene.background.contents = UIColor(white: 0.08, alpha: 1)
        let model = SCNNode(geometry: geometry)
        scene.rootNode.addChildNode(model)
        let center = model.boundingSphere.center
        let radius = max(1, Float(model.boundingSphere.radius))
        let camera = SCNNode()
        camera.name = "camera"
        camera.camera = SCNCamera()
        camera.camera?.automaticallyAdjustsZRange = true
        camera.position = SCNVector3(center.x, center.y + 1.9 * radius, center.z + 1.6 * radius)
        camera.look(at: center)
        scene.rootNode.addChildNode(camera)
        return scene
    }
}
