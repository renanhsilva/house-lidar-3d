import Foundation
import UIKit
import ImageIO

enum ScanPackage {
    struct Shot: Encodable {
        let id: String
        let file: String
        let capturedAt: String
        let pose: CameraPose?
        let cameraTransform: [Float]
        let calibration: PhotoCalibration?
        let section: Int?
    }

    struct PlanItem: Encodable {
        let id: String
        let type: String
        let category: String
        let dimensions: [Float]
        let center: [Float]
        let axisEndpointsXZ: [[Float]]
        let footprintXZ: [[Float]]

        init(_ item: BlueprintElement) throws {
            let m = item.transform
            guard m.count == 16 else { throw CocoaError(.fileReadCorruptFile) }
            id = item.id
            type = item.type
            category = item.category
            dimensions = item.dimensions
            center = Array(m[12...14])
            func point3(_ x: Float, _ y: Float, _ z: Float) -> [Float] {
                [m[12] + x * m[0] + y * m[4] + z * m[8],
                 m[14] + x * m[2] + y * m[6] + z * m[10]]
            }
            if item.type == "floor" {
                if let corners = item.polygonCorners, corners.count >= 3 {
                    footprintXZ = corners.map { point3($0[0], $0[1], $0[2]) }
                } else {
                    let hw = item.widthMeters / 2
                    let hh = item.heightMeters / 2
                    footprintXZ = [point3(-hw, -hh, 0), point3(hw, -hh, 0), point3(hw, hh, 0), point3(-hw, hh, 0)]
                }
                axisEndpointsXZ = [point3(-item.widthMeters / 2, 0, 0), point3(item.widthMeters / 2, 0, 0)]
            } else {
                let w = item.widthMeters / 2
                let d = item.depthMeters / 2
                axisEndpointsXZ = [point3(-w, 0, 0), point3(w, 0, 0)]
                footprintXZ = [point3(-w, 0, -d), point3(w, 0, -d), point3(w, 0, d), point3(-w, 0, d)]
            }
        }
    }

    static let guide = """
    House LiDAR 3D • Guia para reconstrução
    Uma planta para o percurso inteiro. Todos os trechos usam a mesma origem local e unidade.
    section indica o trecho da foto. roomplan.json guarda dados nativos de cada trecho quando disponíveis.
    Se structureMerged for false, confira superfícies coincidentes nas passagens antes de desenhar.
    Comece por planta.json (nome, dimensões, pisos/floors e matrizes) e geometria.json (projeção em planta).
    Quando disponível (iOS 17+), floors em planta.json e geometria.json traz polygonCorners com o contorno real do piso.
    Trace as paredes por axisEndpointsXZ e posicione portas, janelas e vãos nos trechos correspondentes.
    Use footprintXZ para os móveis e confira forma, cor e posição nas fotos. Os volumes são aproximados.
    Medidas em metros. Eixos locais do scan, Y para cima. No desenho, +X para a direita e +Z para baixo.
    dimensions = [largura, altura, profundidade]. Para paredes, profundidade é gráfica, sem valor estrutural.
    Matrizes 4x4 por colunas, do elemento ou câmera para o mundo. Translação nos índices 12, 13 e 14.
    cameras.json traz id, file, capturedAt, pose (position, forward, headingDegrees, elevationDegrees), cameraTransform, calibration e section.
    calibration inclui intrinsics, sensorWidth, sensorHeight, outputWidth, outputHeight, clockwiseRotationDegrees e tracking.
    headingDegrees parte de -Z (topo da planta) no sentido horário, 90 aponta para +X. Sem rumo na vertical.
    elevationDegrees é positivo olhando para cima. O eixo óptico local é -Z. Sem referência ao norte geográfico.
    Se presente, intrinsics é a matriz 3x3 por colunas em pixels no sensor antes da rotação do JPEG.
    clockwiseRotationDegrees descreve a rotação do sensor para a foto exibida. Respeite a orientação EXIF uma vez.
    mapa_fotos.pdf traz na página 1 o mapa geral com a posição e direção de todas as fotos, seguido das folhas detalhadas por foto.
    LiDAR e objetos podem ter lacunas ou erros de classificação.
    Quando disponíveis, modelo3d.usdz contém o modelo paramétrico e lidar.ply a malha com cores.
    A propriedade classification das faces em lidar.ply segue ARMeshClassification da Apple: 0=none, 1=wall, 2=floor, 3=ceiling, 4=table, 5=seat, 6=window, 7=door.
    """

    static func build(folder: URL) throws -> URL {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = temp.appendingPathComponent("HouseLidar3D")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        try guide.write(to: root.appendingPathComponent("LEIA-ME.txt"), atomically: true, encoding: .utf8)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
        let room = try JSONDecoder().decode(RoomBlueprint.self,
            from: Data(contentsOf: folder.appendingPathComponent("planta.json")))
        let output = root
        let photos = output.appendingPathComponent("fotos")
        try fm.createDirectory(at: photos, withIntermediateDirectories: true)
        func include(_ relative: String) throws {
            let from = folder.appendingPathComponent(relative)
            let to = output.appendingPathComponent(relative)
            do { try fm.linkItem(at: from, to: to) }
            catch { try fm.copyItem(at: from, to: to) }
        }
        try include("planta.json")
        for file in ["modelo3d.usdz", "lidar.ply", "roomplan.json"] where fm.fileExists(atPath: folder.appendingPathComponent(file).path) {
            try include(file)
        }
        let elements = (room.floors ?? []) + room.walls + room.doors + room.windows + room.openings + room.objects
        let geometry = try elements.map(PlanItem.init)
        try encoder.encode(geometry).write(to: output.appendingPathComponent("geometria.json"))
        if fm.fileExists(atPath: folder.appendingPathComponent("planta.pdf").path) {
            try include("planta.pdf")
        } else {
            try FloorPlanPDF.write(room, to: output.appendingPathComponent("planta.pdf"))
        }
        let shots = try room.photos.map { photo -> Shot in
            guard photo.fileName == (photo.fileName as NSString).lastPathComponent,
                  photo.fileName.lowercased().hasSuffix(".jpg") else { throw CocoaError(.fileReadInvalidFileName) }
            let path = "fotos/" + photo.fileName
            try include(path)
            return Shot(id: photo.id, file: path, capturedAt: photo.capturedAt, pose: photo.pose,
                        cameraTransform: photo.cameraTransform, calibration: photo.calibration, section: photo.section)
        }
        try encoder.encode(shots).write(to: output.appendingPathComponent("cameras.json"))
        if !shots.isEmpty {
            try PhotoMap.write(folder: output, items: geometry, shots: shots)
        }
        let zip = fm.temporaryDirectory.appendingPathComponent("HouseLidar3D-\(UUID().uuidString.prefix(8)).zip")
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(readingItemAt: root, options: .forUploading,
                                        error: &coordinationError) { archive in
            result = Result { try fm.copyItem(at: archive, to: zip) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        try result.get()
        return zip
    }
}

enum PhotoMap {
    static func thumbnail(_ url: URL, size: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    static func write(folder: URL, items: [ScanPackage.PlanItem], shots: [ScanPackage.Shot]) throws {
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let points = items.flatMap(\.footprintXZ) + shots.compactMap { shot -> [Float]? in
            guard let p = shot.pose?.position else { return nil }
            return [p[0], p[2]]
        }
        let xs = points.map { CGFloat($0[0]) }
        let zs = points.map { CGFloat($0[1]) }
        let x0 = xs.min() ?? 0, z0 = zs.min() ?? 0
        let dx = max((xs.max() ?? 1) - x0, 0.5)
        let dz = max((zs.max() ?? 1) - z0, 0.5)
        let scale = min(212 / dx, 117 / dz)
        func point(_ x: Float, _ z: Float) -> CGPoint {
            CGPoint(x: 310 + (CGFloat(x) - x0 - dx/2) * scale,
                    y: 87 + (CGFloat(z) - z0 - dz/2) * scale)
        }
        let pdf = UIGraphicsPDFRenderer(bounds: bounds)
        try pdf.writePDF(to: folder.appendingPathComponent("mapa_fotos.pdf")) { page in
            // Page 1: Full-house overview with all photo positions and directional arrows
            page.beginPage()
            let overviewRect = CGRect(x: 36, y: 64, width: 540, height: 680)
            let overviewScale = min((overviewRect.width - 40) / dx, (overviewRect.height - 40) / dz)
            func overviewPoint(_ x: Float, _ z: Float) -> CGPoint {
                CGPoint(x: overviewRect.midX + (CGFloat(x) - x0 - dx/2) * overviewScale,
                        y: overviewRect.midY + (CGFloat(z) - z0 - dz/2) * overviewScale)
            }
            let title = "Mapa Geral das Fotos — \(shots.count) fotos"
            (title as NSString).draw(at: CGPoint(x: 36, y: 24),
                withAttributes: [.font: UIFont.systemFont(ofSize: 18, weight: .semibold), .foregroundColor: UIColor.black])
            let overviewCtx = page.cgContext
            overviewCtx.saveGState()
            overviewCtx.setStrokeColor(UIColor(white: 0.85, alpha: 1).cgColor)
            overviewCtx.stroke(overviewRect)
            let overviewColors: [String: UIColor] = [
                "floor": UIColor(white: 0.93, alpha: 1),
                "wall": .black,
                "window": .systemBlue,
                "door": .systemOrange,
                "opening": .systemGreen,
                "object": UIColor.systemIndigo.withAlphaComponent(0.22)
            ]
            for element in items {
                let shape = element.footprintXZ.map { overviewPoint($0[0], $0[1]) }
                guard shape.count >= 2 else { continue }
                overviewCtx.addLines(between: shape)
                overviewCtx.closePath()
                overviewCtx.setFillColor((overviewColors[element.type] ?? UIColor.lightGray).cgColor)
                overviewCtx.fillPath()
            }
            var placedLabels: [CGRect] = []
            for (index, shot) in shots.enumerated() {
                guard let pose = shot.pose else { continue }
                let origin = overviewPoint(pose.position[0], pose.position[2])
                overviewCtx.saveGState()
                overviewCtx.translateBy(x: origin.x, y: origin.y)
                overviewCtx.setFillColor(UIColor.systemRed.cgColor)
                overviewCtx.fillEllipse(in: CGRect(x: -3, y: -3, width: 6, height: 6))
                if let angle = pose.headingDegrees {
                    overviewCtx.rotate(by: CGFloat(angle) * .pi / 180)
                    overviewCtx.addLines(between: [CGPoint(x: 0, y: -14), CGPoint(x: 4.5, y: -3.5), CGPoint(x: -4.5, y: -3.5)])
                    overviewCtx.fillPath()
                }
                overviewCtx.restoreGState()
                let labelText = "\(index + 1)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedSystemFont(ofSize: 7.5, weight: .semibold),
                    .foregroundColor: UIColor.systemRed
                ]
                let labelSize = labelText.size(withAttributes: attrs)
                let labelRect = CGRect(x: origin.x + 5, y: origin.y - 4, width: labelSize.width, height: labelSize.height)
                if !placedLabels.contains(where: { $0.intersects(labelRect) }) && overviewRect.contains(labelRect) {
                    placedLabels.append(labelRect)
                    labelText.draw(at: labelRect.origin, withAttributes: attrs)
                }
            }
            overviewCtx.restoreGState()
            let legend = "Piso (cinza) · Paredes (preto) · Portas (laranja) · Janelas (azul) · Vãos (verde) · Móveis (índigo) · Fotos (setas vermelhas)"
            (legend as NSString).draw(at: CGPoint(x: 36, y: 754),
                withAttributes: [.font: UIFont.systemFont(ofSize: 8.5, weight: .regular), .foregroundColor: UIColor.darkGray])

            // Pages 2+: 4-per-page detailed reference sheets
            for (index, shot) in shots.enumerated() {
                if index % 4 == 0 { page.beginPage() }
                autoreleasepool {
                    let ctx = page.cgContext
                    ctx.saveGState()
                    defer { ctx.restoreGState() }
                    ctx.translateBy(x: 0, y: CGFloat(12 + index % 4 * 192))
                    if let image = thumbnail(folder.appendingPathComponent(shot.file), size: 480) {
                        let factor = min(172 / image.size.width, 164 / image.size.height)
                        let w = image.size.width * factor, h = image.size.height * factor
                        image.draw(in: CGRect(x: 106 - w/2, y: 87 - h/2, width: w, height: h))
                    }
                    for element in items {
                        let shape = element.footprintXZ.map { point($0[0], $0[1]) }
                        ctx.addLines(between: shape)
                        ctx.closePath()
                        let colors: [String: UIColor] = ["floor": UIColor(white: 0.92, alpha: 1),
                            "wall": .black, "window": .systemBlue,
                            "door": .systemOrange, "opening": .systemGreen]
                        ctx.setFillColor((colors[element.type] ?? UIColor.lightGray).cgColor)
                        ctx.fillPath()
                    }
                    let name = (shot.file as NSString).lastPathComponent
                    var text = name
                    if let section = shot.section { text += "\nTrecho \(section)" }
                    if let pose = shot.pose {
                        let p = pose.position
                        text += String(format: "\nX %.2f  Y %.2f\nZ %.2f m", p[0], p[1], p[2])
                        text += String(format: "\nInclinação %.1f°", pose.elevationDegrees)
                        let origin = point(p[0], p[2])
                        ctx.saveGState()
                        ctx.translateBy(x: origin.x, y: origin.y)
                        ctx.setFillColor(UIColor.systemRed.cgColor)
                        ctx.fillEllipse(in: CGRect(x: -4, y: -4, width: 8, height: 8))
                        if let angle = pose.headingDegrees {
                            text += String(format: "\nDireção %.1f°", angle)
                            ctx.rotate(by: CGFloat(angle) * .pi / 180)
                            ctx.addLines(between: [CGPoint(x: 0, y: -19), CGPoint(x: 6, y: -5), CGPoint(x: -6, y: -5)])
                            ctx.fillPath()
                        }
                        ctx.restoreGState()
                    }
                    (text as NSString).draw(in: CGRect(x: 448, y: 24, width: 158, height: 140),
                        withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                                         .foregroundColor: UIColor.black])
                }
            }
        }
    }
}
