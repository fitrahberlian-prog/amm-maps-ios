import Foundation

/// QGIS-compatible GeoJSON importer/exporter & CSV Points exporter (WGS84 + Indonesia UTM).
enum GeoJsonAndCsvIO {
    // MARK: - GeoJSON Importer

    static func parseGeoJson(at url: URL, fallbackName: String) throws -> KmlDocument {
        let data = try Data(contentsOf: url)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return KmlDocument(name: fallbackName, features: [])
        }

        let rawFeatures: [[String: Any]]
        if let list = root["features"] as? [[String: Any]] {
            rawFeatures = list
        } else if (root["type"] as? String) == "Feature" {
            rawFeatures = [root]
        } else {
            rawFeatures = []
        }

        let style = KmlStyle(
            lineColorArgb: 0xFF16A34A,
            lineWidth: 2.5,
            polyColorArgb: 0x3816A34A,
            polyFill: true,
            polyOutline: true,
            iconColorArgb: 0xFF16A34A
        )

        var out: [KmlFeature] = []
        for (idx, item) in rawFeatures.enumerated() {
            guard let geomDict = item["geometry"] as? [String: Any] else { continue }
            let geoms = decodeGeometry(geomDict)
            guard !geoms.isEmpty else { continue }

            var attrs: [String: String] = ["_format": "GEOJSON"]
            var title = ""
            if let props = item["properties"] as? [String: Any] {
                for (k, v) in props {
                    let s = "\(v)"
                    if !s.isEmpty && s != "<null>" {
                        attrs[k] = s
                        let low = k.lowercased()
                        if title.isEmpty && (low == "name" || low == "title" || low == "nama" || low == "label" || low == "id") {
                            title = s
                        }
                    }
                }
            }
            if title.isEmpty { title = "\(fallbackName) #\(idx + 1)" }

            let featureStyle: KmlStyle
            if let isIndexStr = attrs["_isIndexContour"] {
                let isIdx = isIndexStr == "true"
                let col: UInt32 = isIdx ? 0xFFB45309 : 0xCC92400E
                featureStyle = KmlStyle(
                    lineColorArgb: col,
                    lineWidth: isIdx ? 2.4 : 1.2,
                    polyColorArgb: 0x00000000,
                    polyFill: false,
                    polyOutline: true,
                    iconColorArgb: col
                )
            } else {
                featureStyle = style
            }

            out.append(KmlFeature(
                name: title,
                description: attrs["description"] ?? "GeoJSON Feature",
                folderPath: fallbackName,
                style: featureStyle,
                attributes: attrs,
                geometries: geoms
            ))
        }
        return KmlDocument(name: fallbackName, features: out)
    }

    private static func decodeGeometry(_ dict: [String: Any]) -> [KmlGeometry] {
        guard let gType = dict["type"] as? String else { return [] }
        switch gType {
        case "Point":
            if let c = dict["coordinates"] as? [Any], let p = toGeoPoint(c) { return [.point(p)] }
        case "MultiPoint":
            if let list = dict["coordinates"] as? [[Any]] { return list.compactMap(toGeoPoint).map { .point($0) } }
        case "LineString":
            if let list = dict["coordinates"] as? [[Any]] {
                let pts = list.compactMap(toGeoPoint)
                return pts.count >= 2 ? [.lineString(pts)] : []
            }
        case "MultiLineString":
            if let lines = dict["coordinates"] as? [[[Any]]] {
                return lines.compactMap { l in
                    let pts = l.compactMap(toGeoPoint)
                    return pts.count >= 2 ? KmlGeometry.lineString(pts) : nil
                }
            }
        case "Polygon":
            if let rings = dict["coordinates"] as? [[[Any]]] {
                let parsed = rings.map { $0.compactMap(toGeoPoint) }.filter { $0.count >= 3 }
                if let outer = parsed.first {
                    return [.polygon(outer: outer, inner: Array(parsed.dropFirst()))]
                }
            }
        case "MultiPolygon":
            if let polys = dict["coordinates"] as? [[[[Any]]]] {
                var res: [KmlGeometry] = []
                for rings in polys {
                    let parsed = rings.map { $0.compactMap(toGeoPoint) }.filter { $0.count >= 3 }
                    if let outer = parsed.first {
                        res.append(.polygon(outer: outer, inner: Array(parsed.dropFirst())))
                    }
                }
                return res
            }
        default:
            break
        }
        return []
    }

    private static func toGeoPoint(_ arr: [Any]) -> GeoPoint? {
        guard arr.count >= 2,
              let lon = (arr[0] as? NSNumber)?.doubleValue,
              let lat = (arr[1] as? NSNumber)?.doubleValue else { return nil }
        let alt = arr.count >= 3 ? (arr[2] as? NSNumber)?.doubleValue : nil
        return GeoPoint(latitude: lat, longitude: lon, altitude: alt)
    }

    // MARK: - GeoJSON Exporter (QGIS 100% Native Compatible)

    static func exportGeoJson(
        mapName: String,
        placemarks: [UserPlacemark],
        digitizedFeatures: [DigitizedFeature],
        to outURL: URL
    ) throws {
        var featuresJson: [[String: Any]] = []

        for pm in placemarks {
            var props: [String: Any] = [
                "name": pm.title,
                "description": pm.description,
                "category": pm.category,
                "symbol": pm.symbolId,
                "grade": pm.oreGrade,
                "selektivitas": pm.miningMethod,
                "assay": pm.assayValue,
                "source": "AMM Maps Placemark"
            ]
            if let alt = pm.altitude { props["elevation_m"] = alt }
            for (k, v) in pm.attributes { props[k] = v }

            var coord: [Double] = [pm.longitude, pm.latitude]
            if let alt = pm.altitude { coord.append(alt) }

            featuresJson.append([
                "type": "Feature",
                "properties": props,
                "geometry": [
                    "type": "Point",
                    "coordinates": coord
                ]
            ])
        }

        for df in digitizedFeatures {
            var props: [String: Any] = [
                "name": df.title,
                "layer": df.layerName,
                "description": df.description,
                "geometry_kind": df.geometryType.rawValue,
                "stroke": df.strokeColorHex,
                "fill": df.fillColorHex,
                "grade": df.oreGrade,
                "selektivitas": df.miningMethod,
                "assay": df.assayValue,
                "length_m": df.lengthMeters,
                "area_m2": df.areaSquareMeters,
                "area_ha": df.areaHectares
            ]
            for (k, v) in df.attributes { props[k] = v }

            let geomDict: [String: Any]
            switch df.geometryType {
            case .point:
                guard let p = df.coordinates.first else { continue }
                var c = [p.longitude, p.latitude]
                if let alt = p.altitude { c.append(alt) }
                geomDict = ["type": "Point", "coordinates": c]
            case .polyline:
                guard df.coordinates.count >= 2 else { continue }
                let coords = df.coordinates.map { p -> [Double] in
                    p.altitude != nil ? [p.longitude, p.latitude, p.altitude!] : [p.longitude, p.latitude]
                }
                geomDict = ["type": "LineString", "coordinates": coords]
            case .polygon:
                guard df.coordinates.count >= 3 else { continue }
                var ring = df.coordinates
                if ring.first != ring.last, let first = ring.first { ring.append(first) }
                let coords = ring.map { p -> [Double] in
                    p.altitude != nil ? [p.longitude, p.latitude, p.altitude!] : [p.longitude, p.latitude]
                }
                geomDict = ["type": "Polygon", "coordinates": [coords]]
            }

            featuresJson.append([
                "type": "Feature",
                "properties": props,
                "geometry": geomDict
            ])
        }

        let fc: [String: Any] = [
            "type": "FeatureCollection",
            "name": mapName,
            "features": featuresJson
        ]
        let data = try JSONSerialization.data(withJSONObject: fc, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: outURL, options: .atomic)
    }

    // MARK: - CSV Points Exporter (Lat/Lon + Indonesia UTM + Mining Fields)

    static func exportCsvPoints(
        placemarks: [UserPlacemark],
        digitizedFeatures: [DigitizedFeature],
        utmZonePref: IndonesiaUtmZone,
        to outURL: URL
    ) throws {
        var lines: [String] = [
            "Name,Type,Layer,Latitude,Longitude,UTM_Zone,UTM_Easting,UTM_Northing,Elevation_m,Grade,Selektivitas,Assay,Length_m,Area_Ha,Description"
        ]

        func esc(_ s: String) -> String {
            let clean = s.replacingOccurrences(of: "\"", with: "\"\"").replacingOccurrences(of: "\n", with: " ")
            return "\"\(clean)\""
        }

        for pm in placemarks {
            let utm = ProjectionMath.wgs84ToUtm(
                latDeg: pm.latitude,
                lonDeg: pm.longitude,
                forcedZone: utmZonePref.zone,
                forcedSouthern: utmZonePref.isSouthern
            )
            let zCode = "\(utm.zone)\(utm.isSouthern ? "S" : "N")"
            let elev = pm.altitude.map { String(format: "%.2f", $0) } ?? ""
            lines.append([
                esc(pm.title),
                "POINT",
                esc(pm.category),
                String(format: "%.7f", pm.latitude),
                String(format: "%.7f", pm.longitude),
                zCode,
                String(format: "%.2f", utm.easting),
                String(format: "%.2f", utm.northing),
                elev,
                esc(pm.oreGrade),
                esc(pm.miningMethod),
                esc(pm.assayValue),
                "",
                "",
                esc(pm.description)
            ].joined(separator: ","))
        }

        for df in digitizedFeatures {
            guard let pt = df.primaryGeoPoint else { continue }
            let utm = ProjectionMath.wgs84ToUtm(
                latDeg: pt.latitude,
                lonDeg: pt.longitude,
                forcedZone: utmZonePref.zone,
                forcedSouthern: utmZonePref.isSouthern
            )
            let zCode = "\(utm.zone)\(utm.isSouthern ? "S" : "N")"
            let elev = pt.altitude.map { String(format: "%.2f", $0) } ?? ""
            lines.append([
                esc(df.title),
                df.geometryType.rawValue,
                esc(df.layerName),
                String(format: "%.7f", pt.latitude),
                String(format: "%.7f", pt.longitude),
                zCode,
                String(format: "%.2f", utm.easting),
                String(format: "%.2f", utm.northing),
                elev,
                esc(df.oreGrade),
                esc(df.miningMethod),
                esc(df.assayValue),
                df.lengthMeters > 0 ? String(format: "%.2f", df.lengthMeters) : "",
                df.areaHectares > 0 ? String(format: "%.4f", df.areaHectares) : "",
                esc(df.description)
            ].joined(separator: ","))
        }

        let csv = lines.joined(separator: "\n")
        try csv.write(to: outURL, atomically: true, encoding: .utf8)
    }
}
