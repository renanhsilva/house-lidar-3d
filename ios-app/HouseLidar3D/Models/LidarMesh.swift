import ARKit
import Foundation
import simd

// Keep compact color/depth samples, never retain the camera's frame pool.
struct ColorSample {
    let view: simd_float4x4
    let intrinsics: SIMD4<Float>
    let width: Int
    let height: Int
    let pixels: [SIMD4<Float>]

    init?(frame: ARFrame) {
        guard let depth = frame.sceneDepth?.depthMap else { return nil }
        let image = frame.capturedImage
        guard CVPixelBufferGetPlaneCount(image) == 2,
              CVPixelBufferGetPixelFormatType(depth) == kCVPixelFormatType_DepthFloat32 else { return nil }
        CVPixelBufferLockBaseAddress(depth, .readOnly)
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(image, .readOnly)
            CVPixelBufferUnlockBaseAddress(depth, .readOnly)
        }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(image, 0),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(image, 1),
              let ranges = CVPixelBufferGetBaseAddress(depth) else { return nil }
        view = simd_inverse(frame.camera.transform)
        let k = frame.camera.intrinsics
        let w = CVPixelBufferGetWidth(depth)
        let h = CVPixelBufferGetHeight(depth)
        width = w
        height = h
        let sx = Float(CVPixelBufferGetWidthOfPlane(image, 0)) / Float(w)
        let sy = Float(CVPixelBufferGetHeightOfPlane(image, 0)) / Float(h)
        intrinsics = SIMD4(k[0].x / sx, k[1].y / sy, k[2].x / sx, k[2].y / sy)
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let uvStride = CVPixelBufferGetBytesPerRowOfPlane(image, 1)
        let dStride = CVPixelBufferGetBytesPerRow(depth)
        var samples = [SIMD4<Float>]()
        samples.reserveCapacity(w * h)
        for row in 0..<h {
            let y = Int((Float(row) + 0.5) * sy)
            for col in 0..<w {
                let x = Int((Float(col) + 0.5) * sx)
                let uv = y / 2 * uvStride + x / 2 * 2
                let light = Float(luma.load(fromByteOffset: y * yStride + x, as: UInt8.self))
                let cb = Float(chroma.load(fromByteOffset: uv, as: UInt8.self)) - 128
                let cr = Float(chroma.load(fromByteOffset: uv + 1, as: UInt8.self)) - 128
                let distance = ranges.load(fromByteOffset: row * dStride + col * 4, as: Float.self)
                samples.append(SIMD4(light + 1.402 * cr, light - 0.344 * cb - 0.714 * cr,
                                     light + 1.772 * cb, distance))
            }
        }
        pixels = samples
    }

    func color(at world: SIMD4<Float>, best: inout Float) -> SIMD3<Float>? {
        let local = view * world
        let distance = -local.z
        guard distance > 0.15, distance < best else { return nil }
        let x = intrinsics.x * local.x / distance + intrinsics.z
        let y = intrinsics.w - intrinsics.y * local.y / distance
        guard x >= 1, y >= 1, x < Float(width - 1), y < Float(height - 1) else { return nil }
        let sample = pixels[Int(y) * width + Int(x)]
        // Reject occluded surfaces, including walls behind furniture.
        guard abs(sample.w - distance) < 0.055 + distance * 0.025 else { return nil }
        best = distance
        return SIMD3(sample.x, sample.y, sample.z)
    }
}

struct LidarMesh {
    let anchors: [ARMeshAnchor]
    let samples: [ColorSample]

    func export(to url: URL) throws {
        let vertices = anchors.reduce(0) { $0 + $1.geometry.vertices.count }
        let faces = anchors.reduce(0) { $0 + $1.geometry.faces.count }
        guard vertices > 0, faces > 0 else { return }
        let header = """
        ply
        format binary_little_endian 1.0
        comment ARKit world space in meters, Y up
        element vertex \(vertices)
        property float x
        property float y
        property float z
        property uchar red
        property uchar green
        property uchar blue
        element face \(faces)
        property list uchar int vertex_indices
        property uchar classification
        end_header

        """
        var data = Data(header.utf8)
        data.reserveCapacity(data.count + 15 * vertices + 14 * faces)
        for anchor in anchors {
            let source = anchor.geometry.vertices
            let base = source.buffer.contents().advanced(by: source.offset)
            for index in 0..<source.count {
                let ptr = base.advanced(by: source.stride * index).assumingMemoryBound(to: Float.self)
                var point = anchor.transform * SIMD4(ptr[0], ptr[1], ptr[2], 1)
                var color = SIMD3<Float>(168, 176, 184)
                var best: Float = 6
                for sample in samples {
                    if let rgb = sample.color(at: point, best: &best) { color = rgb }
                }
                withUnsafeBytes(of: &point) { data.append(contentsOf: $0.prefix(12)) }
                for channel in 0..<3 {
                    data.append(UInt8(clamping: Int(color[channel].rounded())))
                }
            }
        }
        var offset = 0
        for anchor in anchors {
            let geometry = anchor.geometry
            let faces = geometry.faces
            let classes = geometry.classification
            let base = faces.buffer.contents()
            for face in 0..<faces.count {
                data.append(3)
                for corner in 0..<3 {
                    let address = (3 * face + corner) * faces.bytesPerIndex
                    let local = faces.bytesPerIndex == 2
                        ? UInt32(base.load(fromByteOffset: address, as: UInt16.self))
                        : base.load(fromByteOffset: address, as: UInt32.self)
                    var index = UInt32(offset) + local
                    withUnsafeBytes(of: &index) { data.append(contentsOf: $0) }
                }
                if let classes = classes {
                    let address = classes.offset + face * classes.stride
                    data.append(classes.buffer.contents().load(fromByteOffset: address, as: UInt8.self))
                } else {
                    data.append(0)
                }
            }
            offset += geometry.vertices.count
        }
        try data.write(to: url, options: .atomic)
    }
}
