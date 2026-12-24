import UIKit

enum FloorPlanPDF {
    static func write(_ room: RoomBlueprint, to url: URL) throws {
        let bounds = CGRect(x: 0, y: 0, width: 842, height: 595)
        let groups: [([BlueprintElement], String, UIColor)] = [
            (room.walls, "Parede", .black), (room.doors, "Porta", .systemOrange),
            (room.windows, "Janela", .systemBlue), (room.openings, "Vão", .systemGreen),
            (room.objects, "Móvel", .systemIndigo)
        ]
        let items = groups.flatMap { $0.0 }
        guard !items.isEmpty else { return }
        var extent = CGRect.null
        for item in items {
            let half = CGFloat(max(item.widthMeters, item.depthMeters)) * 0.55
            extent = extent.union(CGRect(x: CGFloat(item.positionX) - half,
                                         y: CGFloat(item.positionZ) - half,
                                         width: 2 * half, height: 2 * half))
        }
        let scale = min(700 / max(extent.width, 1), 415 / max(extent.height, 1))
        func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: UIColor = .black) {
            (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                .font: UIFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: color
            ])
        }
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: url) { page in
            page.beginPage()
            let ctx = page.cgContext
            label(String(room.name.prefix(45)), 30, 20, 20)
            label("Planta LiDAR   /   Medidas aproximadas em metros", 30, 49, 11)
            var number = 0
            var tags: [(CGPoint, String, UIColor)] = []
            for (elements, kind, color) in groups {
                for item in elements {
                    number += 1
                    let x = 421 + (CGFloat(item.positionX) - extent.midX) * scale
                    let z = 302 + (CGFloat(item.positionZ) - extent.midY) * scale
                    let angle = CGFloat(atan2(item.transform[2], item.transform[0]))
                    let width = CGFloat(item.widthMeters) * scale
                    let depth = max(CGFloat(item.depthMeters) * scale, 4)
                    let rect = CGRect(x: -width/2, y: -depth/2, width: width, height: depth)
                    ctx.saveGState()
                    ctx.translateBy(x: x, y: z)
                    ctx.rotate(by: angle)
                    ctx.setFillColor(color.withAlphaComponent(kind == "Móvel" ? 0.12 : 1).cgColor)
                    ctx.fill(rect)
                    ctx.setStrokeColor(color.cgColor)
                    ctx.stroke(rect)
                    ctx.restoreGState()
                    let caption = kind == "Parede" ? String(format: "%d · %.2f m", number, item.widthMeters) : "\(number)"
                    tags.append((CGPoint(x: x, y: z), caption, color))
                }
            }
            var placed: [CGRect] = []
            for (point, text, color) in tags {
                let w = CGFloat(text.count) * 6 + 8
                var rect = CGRect(x: point.x - w/2, y: point.y - 7, width: w, height: 14)
                while placed.contains(where: { $0.intersects(rect) }) && rect.maxY < 530 {
                    rect.origin.y += 15
                }
                placed.append(rect)
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fill(rect)
                label(text, rect.minX + 3, rect.minY, 10, color)
            }
            for (index, group) in groups.enumerated() {
                label(group.1, CGFloat(index * 100 + 30), 552, 12, group.2)
            }
            ctx.setFillColor(UIColor.black.cgColor)
            ctx.fill(CGRect(x: 800 - scale, y: 558, width: scale, height: 2))
            label("1 m", 780, 539, 10)
            var row = 0
            number = 0
            for (elements, kind, color) in groups {
                for item in elements {
                    if row % 22 == 0 {
                        page.beginPage()
                        label("Medidas em metros", 35, 26, 19)
                        label("ID           Elemento                                               Largura                 Altura                 Profundidade", 35, 65, 13)
                    }
                    let y = CGFloat(92 + row % 22 * 21)
                    number += 1
                    label("\(number)", 35, y, 12, color)
                    label(kind == "Móvel" ? item.localizedCategory : kind, 94, y, 12)
                    label(String(format: "%.2f", item.widthMeters), 360, y, 12)
                    label(String(format: "%.2f", item.heightMeters), 472, y, 12)
                    if kind == "Móvel" { label(String(format: "%.2f", item.depthMeters), 585, y, 12) }
                    row += 1
                }
            }
        }
    }
}
