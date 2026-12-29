import Foundation

/// Represents one layer declared inside a QGIS Project (`.qgs` or `.qgz`).
struct QgisProjectLayerSpec: Identifiable, Equatable {
    let id: String
    var name: String
    var layerType: String            // "vector" or "raster"
    var provider: String             // "ogr", "gdal", "delimitedtext", "wms", etc.
    var rawDatasource: String        // Original path from user's PC/Mac QGIS
    var expectedFileName: String     // Clean filename e.g. "pit_boundary.shp" or "ortho_blokA.tif"
    var detectedFormat: GisLayerFormat
    var opacity: Double = 1.0
    var isVisible: Bool = true
    var isOnlineBasemap: Bool = false
    var linkedFileURL: URL? = nil    // Populated once user picks the real file on iPad!
}

/// Active QGIS Project import session shown inside `QgisProjectRelinkerSheet`
/// so the user gets an interactive pop-up/picker for every layer requiring its source file on iPad.
struct QgisProjectSession: Identifiable, Equatable {
    let id = UUID()
    var projectTitle: String
    var projectEpsg: Int?
    var layers: [QgisProjectLayerSpec]

    var localFileLayers: [QgisProjectLayerSpec] {
        layers.filter { !$0.isOnlineBasemap }
    }

    var linkedCount: Int {
        localFileLayers.filter { $0.linkedFileURL != nil }.count
    }
}

/// Native QGIS Project (`.qgs` XML & `.qgz` ZIP archive) parser for AMM Maps Pro iPad (v4.1).
enum QgisProjectParser {
    enum QgisError: LocalizedError {
        case invalidProject(String)
        var errorDescription: String? {
            switch self {
            case .invalidProject(let msg): return msg
            }
        }
    }

    static func parseProject(at url: URL) throws -> QgisProjectSession {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        let xmlData: Data

        if ext == "qgz" {
            let entries = try ZipArchiveHelper.readEntries(from: url)
            guard let qgsEntry = entries.first(where: { $0.name.lowercased().hasSuffix(".qgs") }) else {
                throw QgisError.invalidProject("Arsip .qgz tidak berisi file proyek .qgs di dalamnya.")
            }
            xmlData = qgsEntry.data
        } else {
            xmlData = try Data(contentsOf: url)
        }

        let delegate = QgisXmlDelegate(fallbackTitle: url.deletingPathExtension().lastPathComponent)
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        parser.parse()

        guard !delegate.layers.isEmpty else {
            throw QgisError.invalidProject("Proyek QGIS tidak memiliki daftar layer (<maplayer>) yang dapat dibaca.")
        }

        // Apply layer-tree visibility overrides from <layer-tree-layer> if found
        var finalLayers = delegate.layers
        for i in 0..<finalLayers.count {
            if let vis = delegate.treeVisibility[finalLayers[i].id] {
                finalLayers[i].isVisible = vis
            }
        }

        return QgisProjectSession(
            projectTitle: delegate.projectTitle.isEmpty ? url.deletingPathExtension().lastPathComponent : delegate.projectTitle,
            projectEpsg: delegate.projectEpsg,
            layers: finalLayers
        )
    }

    // MARK: - XMLParser Delegate

    private final class QgisXmlDelegate: NSObject, XMLParserDelegate {
        var projectTitle: String = ""
        var projectEpsg: Int? = nil
        var layers: [QgisProjectLayerSpec] = []
        var treeVisibility: [String: Bool] = [:]

        private var elementStack: [String] = []
        private var textBuf: String = ""

        // Active <maplayer> state
        private var inMapLayer = false
        private var curId = ""
        private var curName = ""
        private var curType = "vector"
        private var curProvider = "ogr"
        private var curDatasource = ""
        private var curOpacity: Double = 1.0

        init(fallbackTitle: String) {
            self.projectTitle = fallbackTitle
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            elementStack.append(elementName)
            textBuf = ""

            if elementName == "layer-tree-layer", let lid = attributeDict["id"] {
                let checked = attributeDict["checked"] ?? "Qt::Checked"
                treeVisibility[lid] = (checked != "Qt::Unchecked")
            }

            if elementName == "maplayer" {
                inMapLayer = true
                curId = UUID().uuidString
                curName = ""
                curType = attributeDict["type"] ?? "vector"
                curProvider = "ogr"
                curDatasource = ""
                if let opStr = attributeDict["layerOpacity"], let op = Double(opStr) {
                    curOpacity = min(max(op, 0.05), 1.0)
                } else {
                    curOpacity = 1.0
                }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            textBuf += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let trimmed = textBuf.trimmingCharacters(in: .whitespacesAndNewlines)

            if !inMapLayer {
                if elementName == "title" && elementStack.contains("qgis") && !trimmed.isEmpty {
                    projectTitle = trimmed
                } else if elementName == "authid" && elementStack.contains("projectCrs") && trimmed.uppercased().hasPrefix("EPSG:") {
                    if let code = Int(trimmed.dropFirst(5)) {
                        projectEpsg = code
                    }
                }
            } else {
                switch elementName {
                case "id":
                    if elementStack.count >= 2 && elementStack[elementStack.count - 2] == "maplayer" && !trimmed.isEmpty {
                        curId = trimmed
                    }
                case "layername":
                    if !trimmed.isEmpty { curName = trimmed }
                case "provider":
                    if !trimmed.isEmpty { curProvider = trimmed.lowercased() }
                case "datasource":
                    if !trimmed.isEmpty { curDatasource = trimmed }
                case "layerOpacity":
                    if let op = Double(trimmed) { curOpacity = min(max(op, 0.05), 1.0) }
                case "maplayer":
                    finalizeCurrentLayer()
                    inMapLayer = false
                default:
                    break
                }
            }

            if !elementStack.isEmpty { elementStack.removeLast() }
            textBuf = ""
        }

        private func finalizeCurrentLayer() {
            let isOnline = (curProvider == "wms" || curProvider == "xyz" || curProvider == "arcgismapserver" || curDatasource.lowercased().contains("type=xyz") || curDatasource.lowercased().contains("http://") || curDatasource.lowercased().contains("https://"))

            // Clean QGIS datasource path (strip "|layername=..." or "file:///..." or "?delimiter=...")
            var cleanedPath = curDatasource
            if let pipeIdx = cleanedPath.firstIndex(of: "|") {
                cleanedPath = String(cleanedPath[..<pipeIdx])
            }
            if let qIdx = cleanedPath.firstIndex(of: "?") {
                cleanedPath = String(cleanedPath[..<qIdx])
            }
            cleanedPath = cleanedPath
                .replacingOccurrences(of: "file:///", with: "/")
                .replacingOccurrences(of: "file://", with: "")
                .replacingOccurrences(of: "\\", with: "/")
                .removingPercentEncoding ?? cleanedPath

            let fileName = (cleanedPath as NSString).lastPathComponent
            let fmt = GisLayerFormat.detect(from: URL(fileURLWithPath: fileName.isEmpty ? "layer.kml" : fileName))

            layers.append(QgisProjectLayerSpec(
                id: curId,
                name: curName.isEmpty ? (fileName.isEmpty ? "Layer QGIS" : fileName) : curName,
                layerType: curType,
                provider: curProvider,
                rawDatasource: curDatasource,
                expectedFileName: fileName.isEmpty ? "\(curName).shp" : fileName,
                detectedFormat: fmt,
                opacity: curOpacity,
                isVisible: true,
                isOnlineBasemap: isOnline,
                linkedFileURL: nil
            ))
        }
    }
}
