import SwiftUI

// MARK: - Vulcan-Style Tool Descriptor + Visual Mini Output Preview Kinds

enum VulcanToolPreviewKind: String, CaseIterable {
    case digitizePoint
    case digitizeLine
    case digitizePolygon
    case addPin
    case measureDistance
    case stakeout
    case importData
    case exportCadGis
    case crossSection
    case cutFillEom
    case areaTonnage
    case splitCompare
    case drillhole3D
    case gridBlast
    case haulRoadGrade
    case oreBlockSummary
    case offsetBuffer
    case pitBenchShell
    case tinSurface
    case surveyController
    case siteLocalization
    case blockModelSlice
    case boreholeLog
    case bruntonCompass
    case slopeMonitor
    case cadEditor
    case layerStyling
    case photoMarkup
    case smartPaste
    case projectPackage
    case qgisPlugins
    case arStakeout
    case lidarScanner
    case snapping
    case freehandPencil
    case terrainAnalysis
    case workspaceFolder
    case aiCopilot
}

struct VulcanToolInfo {
    let id: String
    let title: String
    let category: String
    let icon: String
    let accentHex: UInt32
    let shortFunction: String
    let outputLabel: String
    let previewKind: VulcanToolPreviewKind
}

// MARK: - Vulcan-Style Icon-Only Button with Rich Cursor / Apple Pencil Hover Preview Card

/// Icon-only toolbar button styled like Maptek Vulcan / QGIS Pro:
/// Zero text clutter on the bar; when a Mouse, Trackpad, or Apple Pencil cursor hovers over the icon,
/// a crisp floating preview card smoothly reveals the tool's function AND a live vector mini-diagram
/// of what the tool outputs!
struct VulcanHoverIconButton: View {
    let info: VulcanToolInfo
    let isActive: Bool
    var size: CGFloat = 34
    var showBelow: Bool = true
    var alignTrailing: Bool = false
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: info.icon)
                .font(.system(size: 14.5, weight: .bold))
                .foregroundColor(isActive ? .white : .white.opacity(0.9))
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isActive ? Color(hex: info.accentHex) : (isHovering ? Color(hex: info.accentHex, alpha: 0.45) : Color.white.opacity(0.11)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(isHovering || isActive ? Color(hex: info.accentHex) : Color.white.opacity(0.14), lineWidth: 1)
                        )
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .overlay(alignment: showBelow ? (alignTrailing ? .topTrailing : .topLeading) : .leading) {
            if isHovering {
                VulcanHoverPreviewCard(info: info)
                    .offset(
                        x: showBelow ? (alignTrailing ? 8 : -20) : (size + 10),
                        y: showBelow ? (size + 10) : -20
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(999)
                    .allowsHitTesting(false)
            }
        }
        .zIndex(isHovering ? 999 : 0)
    }
}

/// Floating Maptek Vulcan-style preview popover shown when hovering a cursor over an icon.
struct VulcanHoverPreviewCard: View {
    let info: VulcanToolInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: info.icon)
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white)
                    .frame(width: 24, height: 24)
                    .background(Color(hex: info.accentHex))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 1) {
                    Text(info.title)
                        .font(.caption.weight(.heavy))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(info.category.uppercased())
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(Color(hex: info.accentHex))
                }
                Spacer(minLength: 0)
            }

            Text(info.shortFunction)
                .font(.system(size: 11))
                .foregroundColor(Color.white.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)

            // Live Mini Vector Diagram Output Preview
            VStack(alignment: .leading, spacing: 4) {
                Text("PREVIEW OUTPUT: \(info.outputLabel)")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundColor(Color(hex: 0x94A3B8))
                VulcanMiniOutputDiagram(kind: info.previewKind, accent: Color(hex: info.accentHex))
                    .frame(height: 66)
                    .frame(maxWidth: .infinity)
                    .background(Color(hex: 0x060B13))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
        }
        .padding(10)
        .frame(width: 236)
        .ammLiquidGlass(cornerRadius: 14, isDark: true, tint: Color(hex: 0x0B1324))
        .shadow(color: .black.opacity(0.45), radius: 14, x: 0, y: 6)
    }
}

/// Crisp SwiftUI Canvas mini-diagrams illustrating exact graphical output of every Mining & GIS tool!
struct VulcanMiniOutputDiagram: View {
    let kind: VulcanToolPreviewKind
    let accent: Color

    var body: some View {
        Canvas { ctx, sz in
            let w = sz.width, h = sz.height
            // Subtle CAD grid background
            for gx in stride(from: 14.0, to: w, by: 18.0) {
                var gp = Path(); gp.move(to: CGPoint(x: gx, y: 0)); gp.addLine(to: CGPoint(x: gx, y: h))
                ctx.stroke(gp, with: .color(.white.opacity(0.06)), lineWidth: 0.7)
            }
            for gy in stride(from: 14.0, to: h, by: 16.0) {
                var gp = Path(); gp.move(to: CGPoint(x: 0, y: gy)); gp.addLine(to: CGPoint(x: w, y: gy))
                ctx.stroke(gp, with: .color(.white.opacity(0.06)), lineWidth: 0.7)
            }

            switch kind {
            case .gridBlast:
                var poly = Path()
                poly.addRect(CGRect(x: 24, y: 10, width: w - 48, height: h - 20))
                ctx.stroke(poly, with: .color(accent), lineWidth: 1.6)
                for r in 0..<3 {
                    for c in 0..<6 {
                        let px = 38 + CGFloat(c) * ((w - 76) / 5)
                        let py = 18 + CGFloat(r) * ((h - 36) / 2)
                        ctx.fill(Path(ellipseIn: CGRect(x: px - 3, y: py - 3, width: 6, height: 6)), with: .color(Color(hex: 0xF59E0B)))
                    }
                }

            case .haulRoadGrade:
                let pts = [CGPoint(x: 16, y: h - 14), CGPoint(x: w * 0.36, y: h - 24), CGPoint(x: w * 0.66, y: 22), CGPoint(x: w - 16, y: 14)]
                let cols: [Color] = [Color(hex: 0x22C55E), Color(hex: 0xF59E0B), Color(hex: 0xEF4444)]
                for i in 0..<3 {
                    var seg = Path(); seg.move(to: pts[i]); seg.addLine(to: pts[i + 1])
                    ctx.stroke(seg, with: .color(cols[i]), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                }

            case .pitBenchShell:
                for step in 0..<4 {
                    let inset = CGFloat(step) * 7
                    var p = Path()
                    p.addRoundedRect(in: CGRect(x: 24 + inset, y: 8 + inset * 0.6, width: w - 48 - inset * 2, height: h - 16 - inset * 1.2), cornerSize: CGSize(width: 8, height: 8))
                    ctx.stroke(p, with: .color(step % 2 == 0 ? Color(hex: 0xEF4444) : Color(hex: 0x38BDF8)), lineWidth: 1.5)
                }

            case .tinSurface, .terrainAnalysis:
                let nodes = [CGPoint(x: 24, y: 48), CGPoint(x: 72, y: 14), CGPoint(x: 118, y: 44), CGPoint(x: 164, y: 16), CGPoint(x: w - 22, y: 50), CGPoint(x: 92, y: 56)]
                let edges = [(0,1),(1,2),(2,0),(1,3),(3,2),(3,4),(4,2),(0,5),(5,2),(5,4)]
                for (a, b) in edges {
                    var e = Path(); e.move(to: nodes[a]); e.addLine(to: nodes[b])
                    ctx.stroke(e, with: .color(accent.opacity(0.85)), lineWidth: 1.2)
                }
                for n in nodes {
                    ctx.fill(Path(ellipseIn: CGRect(x: n.x - 2.5, y: n.y - 2.5, width: 5, height: 5)), with: .color(.white))
                }

            case .cutFillEom, .crossSection:
                var cut = Path()
                cut.move(to: CGPoint(x: 16, y: 36))
                cut.addQuadCurve(to: CGPoint(x: w * 0.52, y: 36), control: CGPoint(x: w * 0.34, y: 8))
                cut.closeSubpath()
                ctx.fill(cut, with: .color(Color(hex: 0xEF4444).opacity(0.55)))
                var fill = Path()
                fill.move(to: CGPoint(x: w * 0.52, y: 36))
                fill.addQuadCurve(to: CGPoint(x: w - 16, y: 36), control: CGPoint(x: w * 0.74, y: h - 6))
                fill.closeSubpath()
                ctx.fill(fill, with: .color(Color(hex: 0x38BDF8).opacity(0.55)))
                var base = Path(); base.move(to: CGPoint(x: 12, y: 36)); base.addLine(to: CGPoint(x: w - 12, y: 36))
                ctx.stroke(base, with: .color(.white), lineWidth: 1.4)

            case .blockModelSlice, .oreBlockSummary:
                let colors: [Color] = [Color(hex: 0x38BDF8), Color(hex: 0x22C55E), Color(hex: 0xF59E0B), Color(hex: 0xEF4444)]
                for r in 0..<3 {
                    for c in 0..<7 {
                        let rect = CGRect(x: 20 + CGFloat(c) * 26, y: 10 + CGFloat(r) * 16, width: 24, height: 14)
                        ctx.fill(Path(rect), with: .color(colors[(r + c) % colors.count].opacity(0.85)))
                        ctx.stroke(Path(rect), with: .color(.black.opacity(0.45)), lineWidth: 0.8)
                    }
                }

            case .boreholeLog, .drillhole3D:
                let cols: [Color] = [Color(hex: 0xF59E0B), Color(hex: 0xEA580C), Color(hex: 0x22C55E), Color(hex: 0x64748B)]
                for hole in 0..<3 {
                    let x = 44 + CGFloat(hole) * 62
                    for seg in 0..<4 {
                        let rect = CGRect(x: x, y: 8 + CGFloat(seg) * 12, width: 16, height: 11)
                        ctx.fill(Path(rect), with: .color(cols[(seg + hole) % cols.count]))
                    }
                }

            case .bruntonCompass:
                let c = CGPoint(x: w * 0.5, y: h * 0.5)
                let r: CGFloat = 24
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.8)), lineWidth: 1.5)
                var arc = Path()
                arc.move(to: CGPoint(x: c.x - r * 0.8, y: c.y - r * 0.6))
                arc.addQuadCurve(to: CGPoint(x: c.x + r * 0.8, y: c.y + r * 0.6), control: CGPoint(x: c.x + 12, y: c.y - 10))
                ctx.stroke(arc, with: .color(accent), lineWidth: 2.2)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x + 5, y: c.y - 9, width: 5, height: 5)), with: .color(Color(hex: 0xEF4444)))

            case .slopeMonitor:
                var line = Path()
                line.move(to: CGPoint(x: 18, y: h - 14))
                line.addLine(to: CGPoint(x: w * 0.35, y: h - 18))
                line.addLine(to: CGPoint(x: w * 0.62, y: 30))
                line.addLine(to: CGPoint(x: w - 20, y: 12))
                ctx.stroke(line, with: .color(Color(hex: 0xEF4444)), lineWidth: 2.4)
                var thresh = Path(); thresh.move(to: CGPoint(x: 14, y: 24)); thresh.addLine(to: CGPoint(x: w - 14, y: 24))
                ctx.stroke(thresh, with: .color(Color(hex: 0xF59E0B)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))

            case .offsetBuffer:
                var p1 = Path(); p1.move(to: CGPoint(x: 20, y: 42)); p1.addLine(to: CGPoint(x: w * 0.5, y: 22)); p1.addLine(to: CGPoint(x: w - 20, y: 40))
                var p2 = Path(); p2.move(to: CGPoint(x: 20, y: 52)); p2.addLine(to: CGPoint(x: w * 0.5, y: 32)); p2.addLine(to: CGPoint(x: w - 20, y: 50))
                var p3 = Path(); p3.move(to: CGPoint(x: 20, y: 32)); p3.addLine(to: CGPoint(x: w * 0.5, y: 12)); p3.addLine(to: CGPoint(x: w - 20, y: 30))
                ctx.stroke(p1, with: .color(.white), lineWidth: 2)
                ctx.stroke(p2, with: .color(accent), style: StrokeStyle(lineWidth: 1.6, dash: [4, 3]))
                ctx.stroke(p3, with: .color(accent), style: StrokeStyle(lineWidth: 1.6, dash: [4, 3]))

            case .cadEditor:
                var l = Path(); l.addRect(CGRect(x: 34, y: 14, width: 64, height: 38))
                var r = Path(); r.addRect(CGRect(x: 106, y: 14, width: 64, height: 38))
                ctx.fill(l, with: .color(Color(hex: 0x38BDF8).opacity(0.45)))
                ctx.fill(r, with: .color(Color(hex: 0x22C55E).opacity(0.45)))
                ctx.stroke(l, with: .color(Color(hex: 0x38BDF8)), lineWidth: 1.6)
                ctx.stroke(r, with: .color(Color(hex: 0x22C55E)), lineWidth: 1.6)
                var cutLine = Path(); cutLine.move(to: CGPoint(x: 102, y: 6)); cutLine.addLine(to: CGPoint(x: 102, y: h - 6))
                ctx.stroke(cutLine, with: .color(Color(hex: 0xEF4444)), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))

            case .splitCompare:
                ctx.fill(Path(CGRect(x: 18, y: 10, width: (w - 36) * 0.5, height: h - 20)), with: .color(Color(hex: 0x0284C7).opacity(0.5)))
                ctx.fill(Path(CGRect(x: 18 + (w - 36) * 0.5, y: 10, width: (w - 36) * 0.5, height: h - 20)), with: .color(Color(hex: 0x059669).opacity(0.5)))
                var div = Path(); div.move(to: CGPoint(x: w * 0.5, y: 6)); div.addLine(to: CGPoint(x: w * 0.5, y: h - 6))
                ctx.stroke(div, with: .color(.white), lineWidth: 2.2)

            case .qgisPlugins:
                for i in 0..<3 {
                    let rx = 26 + CGFloat(i) * 58
                    let rect = CGRect(x: rx, y: 16, width: 46, height: 34)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 8), with: .color(accent.opacity(0.35)))
                    ctx.stroke(Path(roundedRect: rect, cornerRadius: 8), with: .color(accent), lineWidth: 1.6)
                }

            default:
                var poly = Path()
                poly.move(to: CGPoint(x: 28, y: 48))
                poly.addLine(to: CGPoint(x: 68, y: 16))
                poly.addLine(to: CGPoint(x: 146, y: 20))
                poly.addLine(to: CGPoint(x: w - 26, y: 48))
                poly.closeSubpath()
                ctx.fill(poly, with: .color(accent.opacity(0.3)))
                ctx.stroke(poly, with: .color(accent), lineWidth: 2)
                ctx.fill(Path(ellipseIn: CGRect(x: w * 0.5 - 5, y: h * 0.5 - 5, width: 10, height: 10)), with: .color(.white))
            }
        }
    }
}

// MARK: - Unified Vulcan + QGIS Super Toolbox Catalog

enum IPadSuperToolboxAction: String, Identifiable {
    case gridBlastPattern
    case haulRoadGradeAndFleet
    case oreBlockSummary
    case offsetAndBuffer
    case pitBenchShell
    case tinSurfaceBuilder
    case eomCutFillBeritaAcara
    case surveyControllerImport
    case siteLocalization
    case blockModelSlicer
    case boreholeLogger
    case bruntonCompass
    case slopeDisplacement
    case cadMiniEditor
    case layerSymbology
    case photoMarkup
    case smartCoordPaste
    case projectPackageAmmPack
    case workspaceFolderManager
    case qgisPluginManager
    case dronePointCloudImport
    case exportDxfAndShp
    // Existing v5.x tools also reachable inside Toolbox
    case crossSection
    case cutFillVolume
    case areaTonnage
    case splitCompare
    case drillhole3D
    case arStakeout
    case lidarScanner
    case aiCopilot

    var id: String { rawValue }
}

struct IPadSuperToolboxSheet: View {
    let isDark: Bool
    let onSelectAction: (IPadSuperToolboxAction) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var selectedCategory = "Semua"

    private let categories = ["Semua", "AI & QGIS", "Mine Design", "Survey & CAD", "Geologi & Ore", "Geoteknik", "Proyek"]

    private struct ToolboxEntry: Identifiable {
        let action: IPadSuperToolboxAction
        let info: VulcanToolInfo
        var id: String { action.id }
    }

    private var entries: [ToolboxEntry] {
        [
            ToolboxEntry(action: .aiCopilot, info: VulcanToolInfo(id: "ai", title: "AI Copilot Agentic (Gemini/GPT/Claude/Offline)", category: "AI & QGIS", icon: "sparkles", accentHex: 0xA855F7, shortFunction: "Perintah teks bebas → AI otomatis memilih & mengeksekusi tools AMM Maps (online maupun 100% offline!).", outputLabel: "Eksekusi Otomatis Multi-Tool", previewKind: .aiCopilot)),
            ToolboxEntry(action: .qgisPluginManager, info: VulcanToolInfo(id: "plug", title: "QGIS Plugin Manager", category: "AI & QGIS", icon: "puzzlepiece.extension.fill", accentHex: 0x16A34A, shortFunction: "Instal plugin QGIS (.zip / plugins.qgis.org), jalankan 22 algoritma QGIS & skrip JS.", outputLabel: "Layer & Proses QGIS", previewKind: .qgisPlugins)),
            ToolboxEntry(action: .layerSymbology, info: VulcanToolInfo(id: "sym", title: "Simbologi Layer QGIS", category: "AI & QGIS", icon: "paintpalette.fill", accentHex: 0x8B5CF6, shortFunction: "Atur warna, ketebalan garis, transparansi & warna otomatis berdasarkan Grade/Assay.", outputLabel: "Peta Tematik Warna", previewKind: .blockModelSlice)),
            ToolboxEntry(action: .offsetAndBuffer, info: VulcanToolInfo(id: "buf", title: "Offset Garis & Buffer", category: "AI & QGIS", icon: "circle.dashed", accentHex: 0x0EA5E9, shortFunction: "Buat garis sejajar (crest/berm) & poligon buffer radius meter seperti QGIS/AutoCAD.", outputLabel: "Garis Sejajar & Buffer", previewKind: .offsetBuffer)),
            ToolboxEntry(action: .cadMiniEditor, info: VulcanToolInfo(id: "cad", title: "CAD Editor (Split/Merge)", category: "Survey & CAD", icon: "scissors", accentHex: 0x0284C7, shortFunction: "Belah poligon blok jadi 2, gabungkan 2 poligon, dan sederhanakan vertex CAD.", outputLabel: "Poligon Blok Baru", previewKind: .cadEditor)),

            ToolboxEntry(action: .gridBlastPattern, info: VulcanToolInfo(id: "blast", title: "Grid Sampling & Blast Pattern", category: "Mine Design", icon: "circle.grid.3x3.fill", accentHex: 0xF59E0B, shortFunction: "Generate pola lubang bor/peledakan (Burden × Spacing + Azimuth) di dalam poligon pit.", outputLabel: "Titik BH/SM Siap Stakeout", previewKind: .gridBlast)),
            ToolboxEntry(action: .pitBenchShell, info: VulcanToolInfo(id: "pit", title: "Pit & Bench Shell Projector", category: "Mine Design", icon: "square.3.layers.3d.down.right", accentHex: 0xEF4444, shortFunction: "Proyeksi desain jenjang pit (Crest/Toe/Berm) 2D + 3D lengkap dengan estimasi BCM.", outputLabel: "Jenjang Pit 2D & 3D", previewKind: .pitBenchShell)),
            ToolboxEntry(action: .haulRoadGradeAndFleet, info: VulcanToolInfo(id: "haul", title: "Haul Road Grade & Fleet", category: "Mine Design", icon: "road.lanes", accentHex: 0x22C55E, shortFunction: "Cek grade jalan per 25m (Hijau/Kuning/Merah) + simulasi Cycle Time & jumlah DT.", outputLabel: "Peta Grade & Cycle Time", previewKind: .haulRoadGrade)),
            ToolboxEntry(action: .eomCutFillBeritaAcara, info: VulcanToolInfo(id: "eom", title: "Volume EOM + Berita Acara", category: "Mine Design", icon: "doc.text.magnifyingglass", accentHex: 0xEA580C, shortFunction: "Bandingkan 2 permukaan topo (Cut/Fill BCM) dan cetak Berita Acara PDF + CSV.", outputLabel: "Cut/Fill & PDF Resmi", previewKind: .cutFillEom)),
            ToolboxEntry(action: .areaTonnage, info: VulcanToolInfo(id: "ton", title: "Luas & Tonase Ore (BCM/MT)", category: "Mine Design", icon: "hexagon.fill", accentHex: 0x059669, shortFunction: "Hitung luas poligon (m²/Ha), volume BCM, dan tonase MT berdasarkan SG material.", outputLabel: "Tabel BCM & Metrik Ton", previewKind: .oreBlockSummary)),
            ToolboxEntry(action: .splitCompare, info: VulcanToolInfo(id: "split", title: "Split-Screen Before / After", category: "Mine Design", icon: "rectangle.split.2x1", accentHex: 0x0284C7, shortFunction: "Bandingkan 2 peta progres tambang berdampingan dengan slider geser vertikal.", outputLabel: "Slider Peta Before/After", previewKind: .splitCompare)),

            ToolboxEntry(action: .tinSurfaceBuilder, info: VulcanToolInfo(id: "tin", title: "Pembuat TIN 3D & Kontur", category: "Survey & CAD", icon: "triangle.inset.filled", accentHex: 0xD97706, shortFunction: "Buat permukaan Delaunay TIN 3D & kontur otomatis dari titik RTK/CSV + ekspor Surpac DTM/DXF.", outputLabel: "Surface 3D + Kontur", previewKind: .tinSurface)),
            ToolboxEntry(action: .dronePointCloudImport, info: VulcanToolInfo(id: "las", title: "Point Cloud Drone (.LAS/.XYZ)", category: "Survey & CAD", icon: "cloud.fill", accentHex: 0x06B6D4, shortFunction: "Buka Point Cloud hasil Agisoft/Pix4D/DJI Terra (.LAS/.XYZ/.ASC) dalam 2D & 3D.", outputLabel: "Model 3D & Footprint", previewKind: .tinSurface)),
            ToolboxEntry(action: .surveyControllerImport, info: VulcanToolInfo(id: "gsi", title: "Impor Alat Survey + Linework", category: "Survey & CAD", icon: "antenna.radiowaves.left.and.right", accentHex: 0x2563EB, shortFunction: "Baca Leica .GSI, Sokkia .SDR, Trimble/Stonex CSV + sambung garis otomatis (CREST/TOE/ROAD).", outputLabel: "Titik + Garis Otomatis", previewKind: .offsetBuffer)),
            ToolboxEntry(action: .siteLocalization, info: VulcanToolInfo(id: "loc", title: "Site Localization & TM-3°", category: "Survey & CAD", icon: "arrow.triangle.2.circlepath", accentHex: 0x7C3AED, shortFunction: "Kalibrasi Helmert 2D/3D (Local Mine Grid ↔ UTM) dan konversi TM-3° DGN95 Indonesia.", outputLabel: "Parameter Shift & RMS", previewKind: .siteLocalization)),
            ToolboxEntry(action: .exportDxfAndShp, info: VulcanToolInfo(id: "exp", title: "Ekspor DXF (UTM) & Shapefile", category: "Survey & CAD", icon: "square.and.arrow.up.on.square", accentHex: 0x10B981, shortFunction: "Ekspor seluruh titik, digitasi & TIN ke AutoCAD .DXF (UTM) dan ESRI .SHP.ZIP.", outputLabel: "File .DXF & .SHP.ZIP", previewKind: .exportCadGis)),
            ToolboxEntry(action: .smartCoordPaste, info: VulcanToolInfo(id: "paste", title: "Smart Paste Koordinat WA", category: "Survey & CAD", icon: "doc.on.clipboard.fill", accentHex: 0x0EA5E9, shortFunction: "Tempel teks koordinat bebas dari WhatsApp → otomatis fokus peta atau mulai Stakeout.", outputLabel: "Fokus / Stakeout Instan", previewKind: .stakeout)),

            ToolboxEntry(action: .blockModelSlicer, info: VulcanToolInfo(id: "bmf", title: "Block Model Slicer & Cutoff", category: "Geologi & Ore", icon: "cube.fill", accentHex: 0x9333EA, shortFunction: "Iris Block Model (.bmf/.mdl) per elevasi Bench RL dengan filter Cutoff Grade + hitung tonase.", outputLabel: "Irisan RL & Tonase Ore", previewKind: .blockModelSlice)),
            ToolboxEntry(action: .oreBlockSummary, info: VulcanToolInfo(id: "ore", title: "Rekap Grade & Assay Blok", category: "Geologi & Ore", icon: "chart.bar.doc.horizontal.fill", accentHex: 0xD97706, shortFunction: "Hitung rata-rata Assay, Min/Max, dan komposisi SAP 1/2/3/LG di dalam poligon blok.", outputLabel: "Statistik Ore Blok", previewKind: .oreBlockSummary)),
            ToolboxEntry(action: .boreholeLogger, info: VulcanToolInfo(id: "log", title: "Log Bor Digital & Strip Log", category: "Geologi & Ore", icon: "cylinder.split.1x2.fill", accentHex: 0xEA580C, shortFunction: "Catat litologi (Limonit/Saprolit/Bedrock/Coal), gambar Strip Log, & ekspor CSV Vulcan/Surpac.", outputLabel: "Grafik Strip Log + CSV", previewKind: .boreholeLog)),
            ToolboxEntry(action: .drillhole3D, info: VulcanToolInfo(id: "dh3d", title: "3D Drillhole Viewer", category: "Geologi & Ore", icon: "cylinder.fill", accentHex: 0x7C3AED, shortFunction: "Visualisasi lubang bor 3D dari tabel Collar, Survey, dan Assay CSV.", outputLabel: "Lubang Bor 3D Berwarna", previewKind: .drillhole3D)),
            ToolboxEntry(action: .crossSection, info: VulcanToolInfo(id: "xsec", title: "Cross-Section & Bench Slope", category: "Geologi & Ore", icon: "waveform.path.ecg", accentHex: 0x0284C7, shortFunction: "Profil penampang melintang elevasi + kalkulator sudut Single Bench & Overall Slope.", outputLabel: "Grafik Penampang & Sudut", previewKind: .crossSection)),

            ToolboxEntry(action: .bruntonCompass, info: VulcanToolInfo(id: "brun", title: "Kompas Geologi (Brunton)", category: "Geoteknik", icon: "safari.fill", accentHex: 0xDC2626, shortFunction: "Ukur Strike / Dip / Dip Direction kekar batuan pakai sensor iPad + plot Stereonet.", outputLabel: "Stereonet & Data Struktur", previewKind: .bruntonCompass)),
            ToolboxEntry(action: .slopeDisplacement, info: VulcanToolInfo(id: "disp", title: "Monitoring Lereng / Prisma", category: "Geoteknik", icon: "chart.line.uptrend.xyaxis", accentHex: 0xEF4444, shortFunction: "Pantau pergeseran prisma/retakan (Δmm & mm/hari) dengan grafik tren & status TARP.", outputLabel: "Grafik Geser & Status TARP", previewKind: .slopeMonitor)),
            ToolboxEntry(action: .arStakeout, info: VulcanToolInfo(id: "ar", title: "AR Stakeout (Permukaan)", category: "Geoteknik", icon: "arkit", accentHex: 0xF97316, shortFunction: "Tampilkan patok Stakeout 3D menempel langsung di permukaan tanah lewat kamera.", outputLabel: "Patok 3D AR di Tanah", previewKind: .arStakeout)),

            ToolboxEntry(action: .photoMarkup, info: VulcanToolInfo(id: "mark", title: "Anotasi Foto (Apple Pencil)", category: "Proyek", icon: "pencil.and.outline", accentHex: 0xEC4899, shortFunction: "Gambar panah, lingkaran retakan & catatan di atas foto lapangan + watermark PT AMM.", outputLabel: "Foto Markup + Watermark", previewKind: .photoMarkup)),
            ToolboxEntry(action: .projectPackageAmmPack, info: VulcanToolInfo(id: "pack", title: "Paket Proyek (.ammpack)", category: "Proyek", icon: "shippingbox.fill", accentHex: 0x059669, shortFunction: "Kemas/buka 1 file proyek lengkap (titik, foto, digitasi, zona bahaya) lintas Android/iOS.", outputLabel: "Arsip .ammpack Utuh", previewKind: .projectPackage)),
            ToolboxEntry(action: .workspaceFolderManager, info: VulcanToolInfo(id: "fold", title: "Folder Proyek & Ganti Peta", category: "Proyek", icon: "folder.fill", accentHex: 0x3B82F6, shortFunction: "Kelompokkan peta per Pit/Blok/Minggu dan pindah peta cepat tanpa keluar ke beranda.", outputLabel: "Daftar Peta Terkelompok", previewKind: .workspaceFolder))
        ]
    }

    private var filteredEntries: [ToolboxEntry] {
        entries.filter { entry in
            let info = entry.info
            let matchCat = selectedCategory == "Semua" || info.category == selectedCategory
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let matchQ = q.isEmpty || info.title.lowercased().contains(q) || info.shortFunction.lowercased().contains(q) || info.category.lowercased().contains(q)
            return matchCat && matchQ
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(categories, id: \.self) { cat in
                            Button {
                                selectedCategory = cat
                            } label: {
                                Text(cat)
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(selectedCategory == cat ? Color(hex: 0x059669) : Color.secondary.opacity(0.15))
                                    .foregroundColor(selectedCategory == cat ? .white : .primary)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 320), spacing: 12)], spacing: 12) {
                        ForEach(filteredEntries) { entry in
                            let act = entry.action
                            let info = entry.info
                            Button {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                    onSelectAction(act)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 8) {
                                        Image(systemName: info.icon)
                                            .font(.subheadline.weight(.bold))
                                            .foregroundColor(.white)
                                            .frame(width: 32, height: 32)
                                            .background(Color(hex: info.accentHex))
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(info.title)
                                                .font(.caption.weight(.heavy))
                                                .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                                                .lineLimit(1)
                                            Text(info.category)
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundColor(Color(hex: info.accentHex))
                                        }
                                        Spacer()
                                    }
                                    Text(info.shortFunction)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .multilineTextAlignment(.leading)
                                        .lineLimit(2)
                                    VulcanMiniOutputDiagram(kind: info.previewKind, accent: Color(hex: info.accentHex))
                                        .frame(height: 56)
                                        .background(Color(hex: 0x060B13))
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                .padding(12)
                                .background(AMMTheme.surface(isDark: isDark))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: info.accentHex).opacity(0.35), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }
            }
            .searchable(text: $searchText, prompt: "Cari tool QGIS, Vulcan, Surpac, CAD...")
            .navigationTitle("Toolbox GIS & Tambang")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }
}
