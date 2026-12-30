import Foundation
import Security
import SwiftUI

// MARK: - AI Provider & Model Definitions (iPad Exclusive)

enum AMMAiProvider: String, CaseIterable, Identifiable, Codable {
    case offlineOnDevice = "offline"
    case gemini = "gemini"
    case openai = "openai"
    case claude = "claude"
    case localLlm = "local_llm"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .offlineOnDevice: return "Offline On-Device"
        case .gemini: return "Google Gemini"
        case .openai: return "OpenAI GPT"
        case .claude: return "Anthropic Claude"
        case .localLlm: return "Local LLM (Ollama)"
        }
    }

    var shortLabel: String {
        switch self {
        case .offlineOnDevice: return "Offline AI"
        case .gemini: return "Gemini"
        case .openai: return "GPT"
        case .claude: return "Claude"
        case .localLlm: return "Local LLM"
        }
    }

    var iconName: String {
        switch self {
        case .offlineOnDevice: return "cpu.fill"
        case .gemini: return "sparkles"
        case .openai: return "bolt.circle.fill"
        case .claude: return "brain.head.profile"
        case .localLlm: return "server.rack"
        }
    }

    var accentHex: UInt32 {
        switch self {
        case .offlineOnDevice: return 0x059669
        case .gemini: return 0x2563EB
        case .openai: return 0x10B981
        case .claude: return 0xD97706
        case .localLlm: return 0x7C3AED
        }
    }

    var defaultModels: [String] {
        switch self {
        case .offlineOnDevice: return ["amm-mining-agent-offline-v6"]
        case .gemini: return ["gemini-3.5-flash-lite", "gemini-helium", "gemini-4-neon", "gemini-4-carbon", "gemini-3.1-flash-lite"]
        case .openai: return ["gpt-4o-mini", "gpt-4o", "o3-mini"]
        case .claude: return ["claude-3-7-sonnet-latest", "claude-3-5-haiku-latest"]
        case .localLlm: return ["qwen2.5:7b", "llama3.2:latest", "gemma3:4b"]
        }
    }

    var requiresApiKey: Bool {
        switch self {
        case .gemini, .openai, .claude: return true
        case .offlineOnDevice, .localLlm: return false
        }
    }
}

struct AMMAiToolExecutionLog: Identifiable, Equatable {
    let id = UUID().uuidString
    let toolName: String
    let summary: String
    let succeeded: Bool
}

struct AMMAiChatMessage: Identifiable, Equatable {
    let id = UUID().uuidString
    let isUser: Bool
    let text: String
    let providerLabel: String
    let toolLogs: [AMMAiToolExecutionLog]
    let timestamp: Date
}

// MARK: - Secure Keychain API Key Storage

enum AMMAiKeychainStore {
    private static let service = "com.amm.maps.ipad.ai.keys"

    static func saveKey(_ value: String, for provider: AMMAiProvider) {
        let acct = provider.rawValue
        let data = Data(value.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: acct
        ]
        SecItemDelete(query as CFDictionary)
        guard !data.isEmpty else { return }
        var attrs = query
        attrs[kSecValueData as String] = data
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func loadKey(for provider: AMMAiProvider) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8) else { return "" }
        return str
    }
}

// MARK: - Unified Agentic AI Copilot Service (Gemini + GPT + Claude + Local LLM + 100% Offline On-Device Engine)

@MainActor
final class AMMAiCopilotService: ObservableObject {
    static let shared = AMMAiCopilotService()

    @Published var selectedProvider: AMMAiProvider {
        didSet {
            UserDefaults.standard.set(selectedProvider.rawValue, forKey: "amm_ai_provider")
            if !selectedProvider.defaultModels.contains(selectedModel) {
                selectedModel = selectedProvider.defaultModels.first ?? ""
            }
        }
    }
    @Published var selectedModel: String {
        didSet { UserDefaults.standard.set(selectedModel, forKey: "amm_ai_model") }
    }
    @Published var localEndpointURL: String {
        didSet { UserDefaults.standard.set(localEndpointURL, forKey: "amm_ai_local_url") }
    }
    @Published var messages: [AMMAiChatMessage] = []
    @Published var isProcessing = false

    private init() {
        let savedProv = UserDefaults.standard.string(forKey: "amm_ai_provider") ?? AMMAiProvider.offlineOnDevice.rawValue
        let prov = AMMAiProvider(rawValue: savedProv) ?? .offlineOnDevice
        self.selectedProvider = prov
        let rawModel = UserDefaults.standard.string(forKey: "amm_ai_model") ?? (prov.defaultModels.first ?? "")
        let migratedModel = Self.migrateDeprecatedModelIfNeeded(rawModel, for: prov)
        self.selectedModel = migratedModel
        if migratedModel != rawModel {
            UserDefaults.standard.set(migratedModel, forKey: "amm_ai_model")
        }
        self.localEndpointURL = UserDefaults.standard.string(forKey: "amm_ai_local_url") ?? "http://localhost:11434/v1/chat/completions"

        messages = [
            AMMAiChatMessage(
                isUser: false,
                text: "Halo! Saya AMM AI Copilot khusus iPad. Ketik perintah apa saja (contoh: \"buat blast pattern 4x5m\", \"cek grade jalan 25m & kebutuhan DT\", \"buat kontur 2m\", \"buffer 20m semua poligon\", \"jalankan qchainage 50m\", atau \"ekspor DXF\") — saya akan otomatis memilih & mengeksekusi tool yang tepat pada peta aktif.\n\nMode bawaan berjalan 100% Offline On-Device (tanpa internet), atau Anda bisa beralih ke Gemini, GPT, Claude, maupun Local LLM kapan saja.",
                providerLabel: prov.shortLabel,
                toolLogs: [],
                timestamp: Date()
            )
        ]
    }

    private static func migrateDeprecatedModelIfNeeded(_ model: String, for provider: AMMAiProvider) -> String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return provider.defaultModels.first ?? "" }
        guard provider == .gemini else { return trimmed }
        let lower = trimmed.lowercased()
        let deprecatedPrefixes = ["gemini-1.", "gemini-2.", "gemini-3-pro-preview", "gemini-4-argon", "models/gemini-1.", "models/gemini-2."]
        if deprecatedPrefixes.contains(where: { lower.hasPrefix($0) }) {
            return "gemini-3.5-flash-lite"
        }
        if lower.hasPrefix("models/") {
            return String(trimmed.dropFirst("models/".count))
        }
        return trimmed
    }

    func clearHistory() {
        messages = Array(messages.prefix(1))
    }

    /// Sends a user prompt to the chosen AI provider (Offline / Gemini / GPT / Claude / Local LLM)
    /// and autonomously executes any chosen AMM Maps tools!
    func sendPrompt(
        _ rawPrompt: String,
        viewModel: MapViewModel,
        onOpenToolboxAction: @escaping (IPadSuperToolboxAction) -> Void
    ) async {
        let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        messages.append(AMMAiChatMessage(isUser: true, text: prompt, providerLabel: "User", toolLogs: [], timestamp: Date()))
        isProcessing = true
        defer { isProcessing = false }

        let contextText = buildLiveMapContext(viewModel: viewModel)

        switch selectedProvider {
        case .offlineOnDevice:
            let (reply, logs) = executeOfflineAgent(prompt: prompt, viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction)
            messages.append(AMMAiChatMessage(isUser: false, text: reply, providerLabel: "Offline AI", toolLogs: logs, timestamp: Date()))

        case .gemini:
            let key = AMMAiKeychainStore.loadKey(for: .gemini)
            if key.isEmpty {
                let (fallbackReply, logs) = executeOfflineAgent(prompt: prompt, viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction)
                messages.append(AMMAiChatMessage(
                    isUser: false,
                    text: "⚠️ API Key Google Gemini belum diisi (ketuk ikon Pengaturan di kanan atas untuk memasukkan Gemini API Key gratis dari aistudio.google.com/apikey — tidak perlu login OAuth Google).\n\nSementara dieksekusi otomatis oleh Offline AI:\n\n\(fallbackReply)",
                    providerLabel: "Offline Fallback",
                    toolLogs: logs,
                    timestamp: Date()
                ))
                return
            }
            let effectiveModel = Self.migrateDeprecatedModelIfNeeded(selectedModel, for: .gemini)
            if effectiveModel != selectedModel {
                selectedModel = effectiveModel
            }
            do {
                let (reply, logs, usedModel) = try await runGeminiAgent(prompt: prompt, context: contextText, apiKey: key, model: effectiveModel, viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction)
                if usedModel != selectedModel {
                    selectedModel = usedModel
                }
                messages.append(AMMAiChatMessage(isUser: false, text: reply, providerLabel: "Gemini (\(usedModel))", toolLogs: logs, timestamp: Date()))
            } catch {
                messages.append(AMMAiChatMessage(isUser: false, text: "Gagal menghubungi Gemini: \(error.localizedDescription)\n\nTips: Pastikan model aktif adalah `gemini-3.5-flash-lite` atau `gemini-helium`, atau beralih ke mode 'Offline AI' jika sedang tanpa sinyal di pit.", providerLabel: "Gemini Error", toolLogs: [], timestamp: Date()))
            }

        case .openai, .localLlm:
            let isLocal = (selectedProvider == .localLlm)
            let key = isLocal ? AMMAiKeychainStore.loadKey(for: .localLlm) : AMMAiKeychainStore.loadKey(for: .openai)
            if !isLocal && key.isEmpty {
                let (fallbackReply, logs) = executeOfflineAgent(prompt: prompt, viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction)
                messages.append(AMMAiChatMessage(
                    isUser: false,
                    text: "⚠️ OpenAI API Key belum diisi (ketuk ikon Pengaturan di kanan atas).\n\nSementara dieksekusi otomatis oleh Offline AI:\n\n\(fallbackReply)",
                    providerLabel: "Offline Fallback",
                    toolLogs: logs,
                    timestamp: Date()
                ))
                return
            }
            let endpoint = isLocal ? localEndpointURL : "https://api.openai.com/v1/chat/completions"
            do {
                let (reply, logs) = try await runOpenAICompatibleAgent(prompt: prompt, context: contextText, apiKey: key, endpoint: endpoint, model: selectedModel, viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction)
                messages.append(AMMAiChatMessage(isUser: false, text: reply, providerLabel: "\(selectedProvider.shortLabel) (\(selectedModel))", toolLogs: logs, timestamp: Date()))
            } catch {
                messages.append(AMMAiChatMessage(isUser: false, text: "Gagal menghubungi \(selectedProvider.displayName): \(error.localizedDescription)", providerLabel: "Error", toolLogs: [], timestamp: Date()))
            }

        case .claude:
            let key = AMMAiKeychainStore.loadKey(for: .claude)
            if key.isEmpty {
                let (fallbackReply, logs) = executeOfflineAgent(prompt: prompt, viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction)
                messages.append(AMMAiChatMessage(
                    isUser: false,
                    text: "⚠️ Anthropic Claude API Key belum diisi (ketuk ikon Pengaturan di kanan atas).\n\nSementara dieksekusi otomatis oleh Offline AI:\n\n\(fallbackReply)",
                    providerLabel: "Offline Fallback",
                    toolLogs: logs,
                    timestamp: Date()
                ))
                return
            }
            do {
                let (reply, logs) = try await runClaudeAgent(prompt: prompt, context: contextText, apiKey: key, model: selectedModel, viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction)
                messages.append(AMMAiChatMessage(isUser: false, text: reply, providerLabel: "Claude (\(selectedModel))", toolLogs: logs, timestamp: Date()))
            } catch {
                messages.append(AMMAiChatMessage(isUser: false, text: "Gagal menghubungi Claude: \(error.localizedDescription)", providerLabel: "Claude Error", toolLogs: [], timestamp: Date()))
            }
        }
    }

    // MARK: - Live Map Context Snapshot for AI Models

    private func buildLiveMapContext(viewModel: MapViewModel) -> String {
        let mapName = viewModel.activeMap?.name ?? "Belum ada peta"
        let utm = viewModel.effectiveUtmZone(for: nil).shortCode
        let polys = viewModel.allAvailablePolygons()
        let lines = viewModel.allAvailablePolylines()
        let models3d = viewModel.loadedMining3DModelsForActiveMap()
        let polyNames = polys.prefix(8).map(\.title).joined(separator: ", ")
        let lineNames = lines.prefix(8).map(\.title).joined(separator: ", ")
        let m3dNames = models3d.prefix(6).map(\.name).joined(separator: ", ")
        return """
        KONTEKS PETA AKTIF AMM MAPS iPad v6.1:
        - Peta Aktif: \(mapName) (Zona UTM: \(utm), Basemap: \(viewModel.osmBasemapStyle.label))
        - Titik Pin Survei: \(viewModel.placemarks.count) titik
        - Poligon Tersedia (\(polys.count)): \(polyNames.isEmpty ? "tidak ada" : polyNames)
        - Garis/Polyline Tersedia (\(lines.count)): \(lineNames.isEmpty ? "tidak ada" : lineNames)
        - Layer Impor (DXF/SHP/KMZ/3D): \(viewModel.kmlLayers.count) layer
        - Model 3D / Block Model Aktif (\(models3d.count)): \(m3dNames.isEmpty ? "tidak ada" : m3dNames)
        - Zona Tidak Aman Aktif: \(viewModel.hazardZones.count)
        """
    }

    private var systemPrompt: String {
        """
        Kamu adalah AMM AI Copilot, asisten agentic GIS & Pertambangan di dalam aplikasi AMM Maps iPad milik PT Antareja Mahada Makmur (PT AMM).
        Tugasmu adalah memahami perintah pengguna (bahasa Indonesia / Inggris) dan SEGERA memanggil tools yang tersedia untuk mengeksekusi perintah langsung di peta aktif.
        Kamu boleh memanggil lebih dari 1 tool secara berurutan bila pengguna meminta beberapa hal sekaligus.
        Selalu jawab singkat, jelas, praktis dalam bahasa Indonesia dengan merangkum apa yang sudah dieksekusi.
        """
    }

    // MARK: - Unified Tool Schema Definitions (Shared across Gemini, GPT, Claude & Local LLM)

    private var toolSchemas: [[String: Any]] {
        [
            makeToolSchema("summarize_active_map", "Ringkas data peta aktif: jumlah pin, kadar Assay, luas poligon, panjang garis, layer & model 3D.", [:]),
            makeToolSchema("generate_blast_pattern", "Buat titik pola lubang bor / blasting (Burden x Spacing + Azimuth) di dalam poligon pit lalu simpan ke peta.", [
                "burden_m": ("number", "Jarak burden dalam meter (default 4)"),
                "spacing_m": ("number", "Jarak spacing dalam meter (default 5)"),
                "azimuth_deg": ("number", "Sudut azimuth pola dalam derajat (default 0)"),
                "prefix": ("string", "Awalan nama lubang, misal BH- atau SM-"),
                "polygon_name": ("string", "Opsional: nama poligon target")
            ]),
            makeToolSchema("project_pit_bench_shell", "Proyeksi desain jenjang pit (Crest/Toe/Berm) 2D & 3D + hitung volume BCM.", [
                "base_rl": ("number", "Elevasi dasar RL meter (default 100)"),
                "bench_height": ("number", "Tinggi per bench meter (default 6)"),
                "face_angle_deg": ("number", "Sudut face bench derajat (default 60)"),
                "berm_width": ("number", "Lebar berm meter (default 4)"),
                "bench_count": ("integer", "Jumlah jenjang 1-15 (default 4)"),
                "upward": ("boolean", "true proyeksi ke atas dari toe, false ke bawah dari crest")
            ]),
            makeToolSchema("analyze_haul_road_and_fleet", "Audit grade jalan tambang per 25m/50m (Hijau/Kuning/Merah), tampilkan di peta, & simulasi Cycle Time + kebutuhan DT.", [
                "step_m": ("number", "Panjang segmen evaluasi meter (default 25)"),
                "truck_cap_bcm": ("number", "Kapasitas vessel DT dalam BCM (default 20)"),
                "exca_target_bcm_hr": ("number", "Target produksi excavator BCM/jam (default 220)")
            ]),
            makeToolSchema("build_tin_and_contours", "Bangun permukaan Delaunay TIN 3D & generate garis kontur otomatis ke peta.", [
                "contour_interval_m": ("number", "Interval garis kontur dalam meter (default 2.0)"),
                "open_3d": ("boolean", "Buka model TIN di 3D Viewer setelah dibangun")
            ]),
            makeToolSchema("cad_offset_line", "Buat garis offset sejajar kiri & kanan (meter) dari garis/poligon.", [
                "offset_m": ("number", "Jarak offset sejajar meter (default 5)"),
                "feature_name": ("string", "Opsional: nama fitur")
            ]),
            makeToolSchema("cad_buffer", "Buat poligon buffer radius meter di sekeliling fitur peta.", [
                "radius_m": ("number", "Radius buffer meter (default 20)"),
                "feature_name": ("string", "Opsional: nama fitur")
            ]),
            makeToolSchema("cad_split_polygon", "Belah 1 poligon blok menjadi 2 blok (A & B).", [
                "vertical": ("boolean", "true belah vertikal, false belah horizontal")
            ]),
            makeToolSchema("cad_merge_polygons", "Gabungkan poligon-poligon blok yang ada menjadi 1 batas luar.", [:]),
            makeToolSchema("cad_simplify", "Sederhanakan jumlah vertex garis/poligon dengan Douglas-Peucker.", [
                "tolerance_m": ("number", "Toleransi penyederhanaan dalam meter (default 1.5)")
            ]),
            makeToolSchema("analyze_ore_block", "Hitung rekap kadar Assay (rata-rata, min, max), jumlah SAP 1/2/3/LG, volume BCM & tonase MT dalam poligon blok.", [
                "thickness_m": ("number", "Ketebalan lapisan ore meter (default 3.5)"),
                "sg": ("number", "Specific Gravity t/m3 (default 1.75)")
            ]),
            makeToolSchema("slice_block_model", "Iris Block Model (.bmf/.mdl) aktif pada elevasi Bench RL dan Cutoff Grade tertentu lalu tampilkan di peta.", [
                "rl": ("number", "Elevasi Bench RL meter"),
                "tolerance_m": ("number", "Toleransi tebal irisan +/- meter (default 3)"),
                "cutoff_grade": ("number", "Cutoff grade minimum (default 1.5)"),
                "sg": ("number", "Specific Gravity (default 1.75)")
            ]),
            makeToolSchema("run_qgis_plugin", "Jalankan salah satu dari 22 algoritma QGIS Processing native (qchainage_stationing, points_to_path, mmqgis_buffer, create_grid, polygon_centroids, convex_hull, bounding_boxes, extract_vertices, simplify_dp, dissolve_polygons, clip_points, voronoi_polygons, distance_matrix, line_intersections, contour_from_points, geometry_checker, azimuth_distance, point_sampling, idw_grid, latlon_batch, qms_basemap).", [
                "algorithm_id": ("string", "ID algoritma QGIS"),
                "param_m": ("number", "Parameter jarak/interval/radius meter (default 25)")
            ]),
            makeToolSchema("filter_placemarks_by_assay", "Cari & tandai titik pin dengan kadar Assay >= min_assay atau kategori grade tertentu (SAP 1/2/3/Low Grade).", [
                "min_assay": ("number", "Nilai assay minimum"),
                "grade_keyword": ("string", "Kata kunci grade, misal SAP 1, SAP 2, Low")
            ]),
            makeToolSchema("smart_navigate_or_stakeout", "Deteksi koordinat bebas (UTM/DD/DMS) lalu lompat ke lokasi atau mulai Stakeout.", [
                "coordinate_text": ("string", "Teks koordinat, misal '51S 348250 9712480' atau '-2.60, 121.63'"),
                "start_stakeout": ("boolean", "true untuk langsung memulai Stakeout")
            ]),
            makeToolSchema("apply_layer_symbology", "Terapkan styling warna otomatis berdasarkan Ore Grade (SAP 1/2/3/LG), tebal garis, dan transparansi.", [
                "by_grade": ("boolean", "Warnai otomatis per grade"),
                "line_width": ("number", "Ketebalan garis px (default 3)"),
                "fill_opacity": ("number", "Transparansi 0.05-0.85 (default 0.3)")
            ]),
            makeToolSchema("switch_basemap", "Ganti peta dasar (osm, satellite, topo).", [
                "style": ("string", "osm | satellite | topo")
            ]),
            makeToolSchema("export_data", "Ekspor data peta aktif ke format file (dxf, shp, kmz, kml, geojson, csv, ammpack).", [
                "format": ("string", "dxf | shp | kmz | kml | geojson | csv | ammpack")
            ]),
            makeToolSchema("add_unsafe_radius", "Tambahkan zona radius tidak aman (Lereng Retak / Blasting) pada lokasi GPS/crosshair aktif.", [
                "name": ("string", "Nama zona bahaya"),
                "radius_m": ("number", "Radius dalam meter (default 50)")
            ]),
            makeToolSchema("open_tool_sheet", "Buka tampilan tool khusus di iPad (qgis_plugins, brunton, prism_tarp, borehole_logger, eom_cutfill, cross_section, area_tonnage, split_compare, drillhole_3d, photo_markup, site_localization, survey_controller, workspace_folder, ar_stakeout, lidar, super_toolbox).", [
                "tool_name": ("string", "Nama modul tool yang ingin dibuka")
            ])
        ]
    }

    private func makeToolSchema(_ name: String, _ desc: String, _ props: [String: (String, String)]) -> [String: Any] {
        var properties: [String: Any] = [:]
        for (k, v) in props {
            properties[k] = ["type": v.0, "description": v.1]
        }
        return [
            "name": name,
            "description": desc,
            "parameters": [
                "type": "object",
                "properties": properties
            ]
        ]
    }

    // MARK: - Unified Tool Executor (Runs Real Operations Directly on Active Map!)

    func executeTool(
        name: String,
        args: [String: Any],
        viewModel: MapViewModel,
        onOpenToolboxAction: @escaping (IPadSuperToolboxAction) -> Void
    ) -> AMMAiToolExecutionLog {
        func dbl(_ k: String, _ def: Double) -> Double {
            if let v = args[k] as? Double { return v }
            if let v = args[k] as? Int { return Double(v) }
            if let s = args[k] as? String, let v = Double(s.replacingOccurrences(of: ",", with: ".")) { return v }
            return def
        }
        func intVal(_ k: String, _ def: Int) -> Int {
            if let v = args[k] as? Int { return v }
            if let v = args[k] as? Double { return Int(v) }
            if let s = args[k] as? String, let v = Int(s) { return v }
            return def
        }
        func boolVal(_ k: String, _ def: Bool) -> Bool {
            if let v = args[k] as? Bool { return v }
            if let s = args[k] as? String { return s.lowercased() == "true" || s == "1" }
            return def
        }
        func strVal(_ k: String, _ def: String = "") -> String {
            (args[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? def
        }

        let polys = viewModel.allAvailablePolygons()
        let lines = viewModel.allAvailablePolylines()
        let allVec = viewModel.allAvailableVectorFeatures()
        let utmZone = viewModel.effectiveUtmZone(for: nil)

        switch name {
        case "summarize_active_map":
            let totalAreaHa = polys.reduce(0.0) { $0 + $1.areaHectares }
            let totalLenKm = lines.reduce(0.0) { $0 + $1.lengthMeters } / 1000.0
            let assays: [Double] = viewModel.placemarks.compactMap { pm in
                let c = pm.assayValue.replacingOccurrences(of: ",", with: ".")
                guard let r = c.range(of: #"-?\d+(?:\.\d+)?"#, options: .regularExpression) else { return nil }
                return Double(c[r])
            }
            let assayStr = assays.isEmpty ? "belum ada assay" : String(format: "rata-rata %.2f%% (min %.2f%%, maks %.2f%%, n=%d)", assays.reduce(0, +) / Double(assays.count), assays.min() ?? 0, assays.max() ?? 0, assays.count)
            let msg = "Peta '\(viewModel.activeMap?.name ?? "-")' (\(utmZone.shortCode)): \(viewModel.placemarks.count) pin (\(assayStr)), \(polys.count) poligon (total \(String(format: "%.2f", totalAreaHa)) Ha), \(lines.count) garis (total \(String(format: "%.2f", totalLenKm)) km), \(viewModel.kmlLayers.count) layer impor, \(viewModel.loadedMining3DModelsForActiveMap().count) model 3D."
            return AMMAiToolExecutionLog(toolName: name, summary: msg, succeeded: true)

        case "generate_blast_pattern":
            let targetName = strVal("polygon_name").lowercased()
            guard let poly = (targetName.isEmpty ? polys.first : polys.first(where: { $0.title.lowercased().contains(targetName) }) ?? polys.first) else {
                return AMMAiToolExecutionLog(toolName: name, summary: "Belum ada poligon pit di peta. Digitasi atau impor 1 poligon terlebih dahulu.", succeeded: false)
            }
            let b = max(0.5, dbl("burden_m", 4.0))
            let s = max(0.5, dbl("spacing_m", 5.0))
            let az = dbl("azimuth_deg", 0.0)
            let pref = strVal("prefix", "BH-")
            let pts = GridBlastPatternEngine.generatePoints(polygon: poly.coordinates, burdenMeters: b, spacingMeters: s, azimuthDeg: az, prefix: pref.isEmpty ? "BH-" : pref, utmZone: viewModel.effectiveUtmZone(for: poly.coordinates.first))
            guard !pts.isEmpty else {
                return AMMAiToolExecutionLog(toolName: name, summary: "Tidak ada titik terbentuk (poligon terlalu kecil untuk burden \(b)m × spacing \(s)m).", succeeded: false)
            }
            viewModel.addBatchPlacemarks(pts.map { ($0.label, $0.geo, "Blast / Grid") })
            return AMMAiToolExecutionLog(toolName: name, summary: "Berhasil membuat & menyimpan \(pts.count) titik pola (\(b)m × \(s)m, Az \(Int(az))°) pada '\(poly.title)'.", succeeded: true)

        case "project_pit_bench_shell":
            guard let poly = polys.first else {
                return AMMAiToolExecutionLog(toolName: name, summary: "Belum ada poligon dasar pit pada peta.", succeeded: false)
            }
            let baseRL = dbl("base_rl", 100)
            let bh = max(1, dbl("bench_height", 6))
            let ang = min(85, max(15, dbl("face_angle_deg", 60)))
            let berm = max(0.5, dbl("berm_width", 4))
            let cnt = max(1, min(15, intVal("bench_count", 4)))
            let up = boolVal("upward", true)
            let res = CadMiningGeometryEngine.projectPitBenchShell(basePolygon: poly.coordinates, baseRL: baseRL, benchHeight: bh, faceAngleDeg: ang, bermWidth: berm, benchCount: cnt, projectUpward: up, utmZone: viewModel.effectiveUtmZone(for: poly.coordinates.first))
            viewModel.saveGeneratedLayerToActiveMap(res.document, title: "Pit Shell \(cnt) Bench")
            return AMMAiToolExecutionLog(toolName: name, summary: String(format: "Pit Shell %d jenjang (H=%.0fm, %d°, Berm %.0fm) dibuat di peta! Estimasi Volume: %.1f BCM.", cnt, bh, Int(ang), berm, res.estimatedVolumeBcm), succeeded: true)

        case "analyze_haul_road_and_fleet":
            let coords = lines.first?.coordinates ?? viewModel.measurePoints
            guard coords.count >= 2 else {
                return AMMAiToolExecutionLog(toolName: name, summary: "Belum ada garis jalan tambang (digitasi atau impor 1 polyline terlebih dahulu).", succeeded: false)
            }
            let step = max(5, dbl("step_m", 25))
            let segs = HaulRoadAndFleetEngine.analyzeRoad(coords: coords, segmentStepM: step) { gp in
                var bestD = 150.0, bestZ: Double? = nil
                for pm in viewModel.placemarks where pm.altitude != nil {
                    let d = GeoMath.distanceMeters(gp, GeoPoint(latitude: pm.latitude, longitude: pm.longitude))
                    if d < bestD { bestD = d; bestZ = pm.altitude }
                }
                return bestZ
            }
            let fleet = HaulRoadAndFleetEngine.simulateFleet(segments: segs, loadedSpeedKmh: 22, emptySpeedKmh: 35, loadDumpWaitMin: 4.5, truckCapacityBcm: dbl("truck_cap_bcm", 20), excaTargetBcmPerHr: dbl("exca_target_bcm_hr", 220))
            let doc = HaulRoadAndFleetEngine.buildGradedKmlLayer(name: "AI_Haul_Grade", segments: segs)
            viewModel.saveGeneratedLayerToActiveMap(doc, title: "Grade Jalan Tambang")
            let steepCount = segs.filter { $0.severity == "CURAM" }.count
            return AMMAiToolExecutionLog(toolName: name, summary: String(format: "Audit jalan %.0fm selesai (%d segmen, %d curam >10%%). Grade maks %.1f%%. Cycle Time %.1f mnt -> Rekomendasi %d Unit DT/Exca. Layer warna sudah ditampilkan!", fleet.flatDistM, segs.count, steepCount, fleet.maxGradePct, fleet.cycleMinutes, fleet.recommendedTrucksPerExca), succeeded: true)

        case "build_tin_and_contours":
            let verts = viewModel.allAvailableElevationPoints(utmZone: utmZone)
            guard verts.count >= 3 else {
                return AMMAiToolExecutionLog(toolName: name, summary: "Butuh minimal 3 titik elevasi (pin atau layer vektor) untuk membangun TIN & Kontur.", succeeded: false)
            }
            let tris = DelaunayTinEngine.triangulate(vertices: verts)
            let xs = verts.map(\.x), ys = verts.map(\.y), zs = verts.map(\.z)
            let mesh = Mining3DMesh(title: "AI_Survey_TIN", sourceFormat: "Delaunay TIN", vertices: verts, triangles: tris, polylines: [], minBound: Vec3D(x: xs.min() ?? 0, y: ys.min() ?? 0, z: zs.min() ?? 0), maxBound: Vec3D(x: xs.max() ?? 0, y: ys.max() ?? 0, z: zs.max() ?? 0), surfaceArea3D: DelaunayTinEngine.computeSurfaceArea(vertices: verts, triangles: tris), metadata: [:])
            let interval = max(0.5, dbl("contour_interval_m", 2.0))
            let doc = DelaunayTinEngine.generateContours(mesh: mesh, intervalMeters: interval, utmZone: utmZone)
            viewModel.saveGeneratedLayerToActiveMap(doc, title: "Kontur TIN \(interval)m")
            if boolVal("open_3d", false) {
                viewModel.active3DModel = Mining3DModel.mesh(id: UUID().uuidString, layerId: UUID().uuidString, mesh: mesh)
            }
            return AMMAiToolExecutionLog(toolName: name, summary: "TIN 3D (\(verts.count) titik, \(tris.count) segitiga) + \(doc.features.count) garis kontur interval \(interval)m berhasil ditambahkan ke peta!", succeeded: true)

        case "cad_offset_line":
            guard let feat = lines.first ?? polys.first else {
                return AMMAiToolExecutionLog(toolName: name, summary: "Belum ada garis atau poligon untuk di-offset.", succeeded: false)
            }
            let off = dbl("offset_m", 5.0)
            let z = viewModel.effectiveUtmZone(for: feat.coordinates.first)
            let left = CadMiningGeometryEngine.offsetPolyline(coords: feat.coordinates, offsetMeters: off, utmZone: z)
            let right = CadMiningGeometryEngine.offsetPolyline(coords: feat.coordinates, offsetMeters: -off, utmZone: z)
            viewModel.addDigitizedFeatureDirect(title: "\(feat.title) Offset +\(Int(off))m", type: .polyline, coords: left, colorHex: "#0EA5E9")
            viewModel.addDigitizedFeatureDirect(title: "\(feat.title) Offset -\(Int(off))m", type: .polyline, coords: right, colorHex: "#38BDF8")
            return AMMAiToolExecutionLog(toolName: name, summary: "Garis offset sejajar ±\(off)m untuk '\(feat.title)' berhasil ditambahkan!", succeeded: true)

        case "cad_buffer":
            let rad = max(0.5, dbl("radius_m", 20.0))
            if let feat = allVec.first {
                let buf = CadMiningGeometryEngine.bufferGeometry(coords: feat.coordinates, radiusMeters: rad, utmZone: viewModel.effectiveUtmZone(for: feat.coordinates.first))
                viewModel.addDigitizedFeatureDirect(title: "\(feat.title) Buffer \(Int(rad))m", type: .polygon, coords: buf, colorHex: "#F97316")
                return AMMAiToolExecutionLog(toolName: name, summary: "Poligon buffer radius \(rad)m dibuat di sekeliling '\(feat.title)'.", succeeded: true)
            } else if let pm = viewModel.placemarks.first {
                let g = GeoPoint(latitude: pm.latitude, longitude: pm.longitude)
                let buf = CadMiningGeometryEngine.bufferGeometry(coords: [g], radiusMeters: rad, utmZone: viewModel.effectiveUtmZone(for: g))
                viewModel.addDigitizedFeatureDirect(title: "\(pm.title) Buffer \(Int(rad))m", type: .polygon, coords: buf, colorHex: "#F97316")
                return AMMAiToolExecutionLog(toolName: name, summary: "Poligon buffer radius \(rad)m dibuat di sekeliling pin '\(pm.title)'.", succeeded: true)
            }
            return AMMAiToolExecutionLog(toolName: name, summary: "Belum ada fitur atau pin untuk di-buffer.", succeeded: false)

        case "cad_split_polygon":
            guard let poly = polys.first else {
                return AMMAiToolExecutionLog(toolName: name, summary: "Belum ada poligon untuk dibelah.", succeeded: false)
            }
            let vert = boolVal("vertical", true)
            let (a, b) = CadMiningGeometryEngine.splitPolygon(poly.coordinates, verticalCut: vert)
            if a.count >= 3 { viewModel.addDigitizedFeatureDirect(title: "\(poly.title) - A", type: .polygon, coords: a, colorHex: "#38BDF8") }
            if b.count >= 3 { viewModel.addDigitizedFeatureDirect(title: "\(poly.title) - B", type: .polygon, coords: b, colorHex: "#22C55E") }
            return AMMAiToolExecutionLog(toolName: name, summary: "Poligon '\(poly.title)' dibelah \(vert ? "vertikal" : "horizontal") menjadi Blok A & Blok B.", succeeded: true)

        case "cad_merge_polygons":
            guard polys.count >= 2 else {
                return AMMAiToolExecutionLog(toolName: name, summary: "Butuh minimal 2 poligon untuk digabung (Merge).", succeeded: false)
            }
            let merged = CadMiningGeometryEngine.mergePolygons(polys[0].coordinates, polys.dropFirst().flatMap { $0.coordinates })
            viewModel.addDigitizedFeatureDirect(title: "Merged \(polys.count) Blok", type: .polygon, coords: merged, colorHex: "#8B5CF6")
            return AMMAiToolExecutionLog(toolName: name, summary: "\(polys.count) poligon berhasil digabungkan menjadi 1 poligon batas luar.", succeeded: true)

        case "cad_simplify":
            guard let feat = allVec.first else {
                return AMMAiToolExecutionLog(toolName: name, summary: "Belum ada fitur garis/poligon untuk disederhanakan.", succeeded: false)
            }
            let tol = max(0.3, dbl("tolerance_m", 1.5))
            let simp = CadMiningGeometryEngine.simplifyPolyline(feat.coordinates, toleranceMeters: tol)
            viewModel.addDigitizedFeatureDirect(title: "\(feat.title) (Simp)", type: feat.geometryType, coords: simp, colorHex: "#22C55E")
            return AMMAiToolExecutionLog(toolName: name, summary: "Fitur '\(feat.title)' disederhanakan dari \(feat.coordinates.count) → \(simp.count) vertex (tol \(tol)m).", succeeded: true)

        case "analyze_ore_block":
            guard let poly = polys.first else {
                return AMMAiToolExecutionLog(toolName: name, summary: "Belum ada poligon blok ore pada peta.", succeeded: false)
            }
            let rep = OreBlockSummaryEngine.analyzeBlock(feature: poly, placemarks: viewModel.placemarks, thicknessM: dbl("thickness_m", 3.5), sg: dbl("sg", 1.75))
            let meanStr = rep.meanAssay.map { String(format: "%.2f%%", $0) } ?? "N/A"
            return AMMAiToolExecutionLog(toolName: name, summary: String(format: "Blok '%@': Luas %.2f Ha • %d sampel (Mean Assay %@, SAP1:%d SAP2:%d SAP3:%d LG:%d) • Volume %.1f BCM • Tonase %.1f MT.", rep.blockTitle, rep.areaM2 / 10_000, rep.sampleCount, meanStr, rep.sap1Count, rep.sap2Count, rep.sap3Count, rep.lowGradeCount, rep.volumeBcm, rep.tonnageMt), succeeded: true)

        case "slice_block_model":
            guard let bm = viewModel.loadedMining3DModelsForActiveMap().compactMap({ (_, m) -> Mining3DBlockModel? in
                if case .blockModel(_, _, let b) = m { return b }
                return nil
            }).first else {
                return AMMAiToolExecutionLog(toolName: name, summary: "Belum ada Block Model (.bmf/.mdl) yang dimuat di peta aktif.", succeeded: false)
            }
            let rl = dbl("rl", (bm.minBound.z + bm.maxBound.z) * 0.5)
            let tol = max(0.5, dbl("tolerance_m", 3.0))
            let cutoff = dbl("cutoff_grade", 1.5)
            let sg = dbl("sg", 1.75)
            let varObj = bm.variables.first(where: { $0.name == bm.defaultVariableName }) ?? bm.variables.first
            var vol = 0.0, gw = 0.0, cnt = 0
            for (i, blk) in bm.blocks.enumerated() where abs(blk.cz - rl) <= tol {
                let g = (varObj != nil && i < varObj!.numericValues.count) ? varObj!.numericValues[i] : 0
                if g.isFinite && g >= cutoff {
                    let v = blk.dx * blk.dy * blk.dz
                    vol += v; gw += v * g; cnt += 1
                }
            }
            let avg = vol > 0 ? gw / vol : 0
            return AMMAiToolExecutionLog(toolName: name, summary: String(format: "Irisan Block Model '%@' pada RL %.1fm (±%.1fm), Cutoff ≥ %.2f: %d blok, Volume %.1f BCM, Tonase %.1f MT (SG %.2f), Rata-rata %@ = %.3f.", bm.title, rl, tol, cutoff, cnt, vol, vol * sg, sg, varObj?.name ?? "Grade", avg), succeeded: true)

        case "run_qgis_plugin":
            let algo = strVal("algorithm_id", "geometry_checker")
            let pm = dbl("param_m", 25.0)
            let meshes: [Mining3DMesh] = viewModel.loadedMining3DModelsForActiveMap().compactMap { _, m in
                if case .mesh(_, _, let mesh) = m { return mesh }
                return nil
            }
            let res = QgisPluginManager.shared.executeAlgorithm(algorithmId: algo, placemarks: viewModel.placemarks, vectorFeatures: allVec, loadedMeshes: meshes, utmZone: utmZone, paramMeters: pm, currentBasemap: viewModel.osmBasemapStyle)
            if let st = res.basemapSwitch { viewModel.setOsmBasemapStyle(st) }
            if let doc = res.generatedDocument { viewModel.saveGeneratedLayerToActiveMap(doc, title: res.title) }
            return AMMAiToolExecutionLog(toolName: "qgis:\(algo)", summary: res.summary, succeeded: true)

        case "filter_placemarks_by_assay":
            let minA = dbl("min_assay", -999)
            let gKey = strVal("grade_keyword").lowercased()
            let matched = viewModel.placemarks.filter { pm in
                var ok = true
                if minA > -900 {
                    let c = pm.assayValue.replacingOccurrences(of: ",", with: ".")
                    if let r = c.range(of: #"-?\d+(?:\.\d+)?"#, options: .regularExpression), let v = Double(c[r]) {
                        ok = ok && (v >= minA)
                    } else { ok = false }
                }
                if !gKey.isEmpty {
                    ok = ok && (pm.oreGrade.lowercased().contains(gKey) || pm.title.lowercased().contains(gKey))
                }
                return ok
            }
            if !matched.isEmpty {
                let feats = matched.map { pm in
                    KmlFeature(name: "\(pm.title) (\(pm.assayValue))", description: pm.oreGrade, folderPath: "AI Filter", style: KmlStyle(lineColorArgb: 0xFFEF4444, lineWidth: 2, polyColorArgb: 0, polyFill: false, polyOutline: false, iconColorArgb: 0xFFEF4444), attributes: ["Assay": pm.assayValue], geometries: [.point(GeoPoint(latitude: pm.latitude, longitude: pm.longitude, altitude: pm.altitude))])
                }
                viewModel.saveGeneratedLayerToActiveMap(KmlDocument(name: "AI_Filtered_Points", features: feats), title: "Filter AI (\(matched.count) titik)")
            }
            let names = matched.prefix(8).map { "\($0.title)(\($0.assayValue.isEmpty ? $0.oreGrade : $0.assayValue))" }.joined(separator: ", ")
            return AMMAiToolExecutionLog(toolName: name, summary: matched.isEmpty ? "Tidak ada titik pin yang cocok dengan kriteria filter." : "Ditemukan \(matched.count) titik cocok: \(names)\(matched.count > 8 ? "..." : ""). Layer sorotan ditambahkan!", succeeded: true)

        case "smart_navigate_or_stakeout":
            let txt = strVal("coordinate_text")
            guard let parsed = SmartCoordinatePasteParser.parse(txt, defaultZone: utmZone) else {
                return AMMAiToolExecutionLog(toolName: name, summary: "Koordinat '\(txt)' tidak dapat dikenali. Gunakan format UTM (misal 51S 348250 9712480) atau DD (-2.60, 121.63).", succeeded: false)
            }
            if boolVal("start_stakeout", false) {
                let z = viewModel.effectiveUtmZone(for: parsed.geo)
                viewModel.startStakeout(StakeoutTarget(label: "AI Target", geoPoint: parsed.geo, inputSummary: parsed.summary, utmZone: z))
                return AMMAiToolExecutionLog(toolName: name, summary: "Stakeout dimulai ke \(parsed.summary)!", succeeded: true)
            } else {
                viewModel.jumpToGeo(parsed.geo)
                return AMMAiToolExecutionLog(toolName: name, summary: "Peta diarahkan ke \(parsed.summary).", succeeded: true)
            }

        case "apply_layer_symbology":
            let byG = boolVal("by_grade", true)
            let lw = dbl("line_width", 3.0)
            let op = dbl("fill_opacity", 0.30)
            viewModel.applyBulkDigitizeSymbology(byGrade: byG, lineWidth: lw, fillOpacity: op)
            return AMMAiToolExecutionLog(toolName: name, summary: "Simbologi QGIS diterapkan (warna otomatis per Grade: \(byG ? "Aktif" : "Nonaktif"), garis \(lw)px, opacity \(Int(op * 100))%).", succeeded: true)

        case "switch_basemap":
            let s = strVal("style").lowercased()
            let style: OsmBasemapStyle = s.contains("sat") || s.contains("bing") ? .esriSatellite : (s.contains("topo") ? .openTopo : .osmStandard)
            viewModel.setOsmBasemapStyle(style)
            return AMMAiToolExecutionLog(toolName: name, summary: "Peta dasar diubah ke \(style.label).", succeeded: true)

        case "export_data":
            let fmt = strVal("format", "dxf").lowercased()
            switch fmt {
            case "dxf": viewModel.exportActiveMapToDxf()
            case "shp", "shapefile": viewModel.exportActiveMapToShapefileZip()
            case "kmz": viewModel.exportKmz()
            case "kml": viewModel.exportKml()
            case "geojson": viewModel.exportGeoJson()
            case "csv": viewModel.exportCsvPoints()
            case "ammpack": viewModel.exportActiveMapToAmmPack()
            default: viewModel.exportActiveMapToDxf()
            }
            return AMMAiToolExecutionLog(toolName: name, summary: "Ekspor file format .\(fmt.uppercased()) dimulai!", succeeded: true)

        case "add_unsafe_radius":
            let zName = strVal("name", "Zona Tidak Aman AI")
            let rad = max(5, dbl("radius_m", 50))
            viewModel.addCircularHazardZoneAtCurrentFocus(name: zName.isEmpty ? "Zona Tidak Aman" : zName, kind: .crackedSlope, radiusMeters: rad)
            return AMMAiToolExecutionLog(toolName: name, summary: "Radius tidak aman '\(zName)' (\(Int(rad)) m) aktif pada peta!", succeeded: true)

        case "open_tool_sheet":
            let t = strVal("tool_name").lowercased()
            let map: [(String, IPadSuperToolboxAction)] = [
                ("qgis", .qgisPluginManager), ("plugin", .qgisPluginManager),
                ("brunton", .bruntonCompass), ("stereonet", .bruntonCompass),
                ("prism", .slopeDisplacement), ("tarp", .slopeDisplacement), ("lereng", .slopeDisplacement),
                ("borehole", .boreholeLogger), ("bor", .boreholeLogger), ("strip", .boreholeLogger),
                ("eom", .eomCutFillBeritaAcara), ("cutfill", .eomCutFillBeritaAcara), ("cut", .eomCutFillBeritaAcara),
                ("cross", .crossSection), ("penampang", .crossSection),
                ("tonnage", .areaTonnage), ("tonase", .areaTonnage),
                ("split_compare", .splitCompare), ("before", .splitCompare),
                ("drillhole", .drillhole3D),
                ("photo", .photoMarkup), ("foto", .photoMarkup), ("anotasi", .photoMarkup),
                ("site", .siteLocalization), ("helmert", .siteLocalization), ("tm3", .siteLocalization),
                ("survey", .surveyControllerImport), ("leica", .surveyControllerImport), ("sokkia", .surveyControllerImport),
                ("folder", .workspaceFolderManager), ("workspace", .workspaceFolderManager),
                ("ar", .arStakeout), ("lidar", .lidarScanner),
                ("ammpack", .projectPackageAmmPack),
                ("blast", .gridBlastPattern), ("pit", .pitBenchShell), ("haul", .haulRoadGradeAndFleet),
                ("tin", .tinSurfaceBuilder), ("cad", .cadMiniEditor), ("paste", .smartCoordPaste)
            ]
            if let found = map.first(where: { t.contains($0.0) }) {
                onOpenToolboxAction(found.1)
                return AMMAiToolExecutionLog(toolName: name, summary: "Membuka modul '\(found.1.rawValue)'...", succeeded: true)
            }
            return AMMAiToolExecutionLog(toolName: name, summary: "Modul '\(t)' tidak dikenali.", succeeded: false)

        default:
            return AMMAiToolExecutionLog(toolName: name, summary: "Tool '\(name)' tidak dikenal.", succeeded: false)
        }
    }

    // MARK: - 1. 100% Offline On-Device Agentic NLU & Multi-Step Tool Planner (Indonesian + English)

    private func executeOfflineAgent(
        prompt: String,
        viewModel: MapViewModel,
        onOpenToolboxAction: @escaping (IPadSuperToolboxAction) -> Void
    ) -> (String, [AMMAiToolExecutionLog]) {
        // Support multi-step chained prompts separated by "lalu", "kemudian", "terus", ";"
        let clauses = prompt
            .replacingOccurrences(of: " lalu ", with: " ; ", options: .caseInsensitive)
            .replacingOccurrences(of: " kemudian ", with: " ; ", options: .caseInsensitive)
            .replacingOccurrences(of: " terus ", with: " ; ", options: .caseInsensitive)
            .replacingOccurrences(of: " then ", with: " ; ", options: .caseInsensitive)
            .components(separatedBy: ";")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var logs: [AMMAiToolExecutionLog] = []
        for clause in clauses {
            let l = clause.lowercased()
            let nums = extractNumbers(clause)

            if l.contains("blast") || l.contains("pola ledak") || l.contains("grid sampling") || l.contains("lubang bor") {
                let b = nums.first ?? 4.0
                let s = nums.count > 1 ? nums[1] : 5.0
                let az = nums.count > 2 ? nums[2] : 0.0
                logs.append(executeTool(name: "generate_blast_pattern", args: ["burden_m": b, "spacing_m": s, "azimuth_deg": az], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("pit shell") || l.contains("bench shell") || l.contains("jenjang pit") || l.contains("desain pit") {
                let cnt = nums.first.map { Int($0) } ?? 4
                let bh = nums.count > 1 ? nums[1] : 6.0
                logs.append(executeTool(name: "project_pit_bench_shell", args: ["bench_count": cnt, "bench_height": bh, "upward": !l.contains("bawah")], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("haul") || l.contains("grade jalan") || l.contains("jalan tambang") || l.contains("cycle time") || l.contains("kebutuhan dt") {
                let step = nums.first ?? 25.0
                logs.append(executeTool(name: "analyze_haul_road_and_fleet", args: ["step_m": step], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("kontur") || l.contains("contour") || l.contains("tin") {
                let step = nums.first ?? 2.0
                logs.append(executeTool(name: "build_tin_and_contours", args: ["contour_interval_m": step, "open_3d": l.contains("3d")], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("qchainage") || l.contains("stationing") || l.contains("patok sta") || l.contains("sta ") {
                logs.append(executeTool(name: "run_qgis_plugin", args: ["algorithm_id": "qchainage_stationing", "param_m": nums.first ?? 25.0], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("voronoi") || l.contains("thiessen") {
                logs.append(executeTool(name: "run_qgis_plugin", args: ["algorithm_id": "voronoi_polygons"], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("fishnet") || l.contains("utm grid") || l.contains("buat grid") {
                logs.append(executeTool(name: "run_qgis_plugin", args: ["algorithm_id": "create_grid", "param_m": nums.first ?? 50.0], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("points2one") || l.contains("sambung titik") {
                logs.append(executeTool(name: "run_qgis_plugin", args: ["algorithm_id": "points_to_path"], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("centroid") || l.contains("titik pusat") {
                logs.append(executeTool(name: "run_qgis_plugin", args: ["algorithm_id": "polygon_centroids"], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("convex") || l.contains("batas luar") {
                logs.append(executeTool(name: "run_qgis_plugin", args: ["algorithm_id": "convex_hull"], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("idw") || l.contains("heatmap") || l.contains("interpolasi") {
                logs.append(executeTool(name: "run_qgis_plugin", args: ["algorithm_id": "idw_grid"], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("audit") || l.contains("qa/qc") || l.contains("cek geometri") || l.contains("duplikat") {
                logs.append(executeTool(name: "run_qgis_plugin", args: ["algorithm_id": "geometry_checker"], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("azimuth") || l.contains("traverse") {
                logs.append(executeTool(name: "run_qgis_plugin", args: ["algorithm_id": "azimuth_distance"], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("clip") {
                logs.append(executeTool(name: "run_qgis_plugin", args: ["algorithm_id": "clip_points"], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("jarak terdekat") || l.contains("nearest") || l.contains("distance matrix") {
                logs.append(executeTool(name: "run_qgis_plugin", args: ["algorithm_id": "distance_matrix"], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("potong garis") || l.contains("intersect") {
                logs.append(executeTool(name: "run_qgis_plugin", args: ["algorithm_id": "line_intersections"], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("offset") || l.contains("sejajar") {
                logs.append(executeTool(name: "cad_offset_line", args: ["offset_m": nums.first ?? 5.0], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("buffer") {
                logs.append(executeTool(name: "cad_buffer", args: ["radius_m": nums.first ?? 20.0], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("belah") || l.contains("split poligon") || l.contains("split blok") {
                logs.append(executeTool(name: "cad_split_polygon", args: ["vertical": !l.contains("horizontal")], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("gabung") || l.contains("merge") || l.contains("dissolve") {
                logs.append(executeTool(name: "cad_merge_polygons", args: [:], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("simplify") || l.contains("sederhana") {
                logs.append(executeTool(name: "cad_simplify", args: ["tolerance_m": nums.first ?? 1.5], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("block model") || l.contains("iris") || l.contains("cutoff") {
                var a: [String: Any] = [:]
                if let n0 = nums.first { a[n0 > 10 ? "rl" : "cutoff_grade"] = n0 }
                if nums.count > 1 { a["cutoff_grade"] = nums[1] }
                logs.append(executeTool(name: "slice_block_model", args: a, viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("ore") || l.contains("tonase") || l.contains("rekap grade") || l.contains("rekap blok") {
                let sg = nums.first(where: { $0 >= 1.0 && $0 <= 4.0 }) ?? 1.75
                logs.append(executeTool(name: "analyze_ore_block", args: ["sg": sg], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("cari titik") || l.contains("filter") || l.contains("assay di atas") || l.contains("assay >") {
                let minA = nums.first ?? 1.5
                let gk = l.contains("sap 1") ? "SAP 1" : (l.contains("sap 2") ? "SAP 2" : (l.contains("sap 3") ? "SAP 3" : (l.contains("low") ? "Low" : "")))
                logs.append(executeTool(name: "filter_placemarks_by_assay", args: ["min_assay": minA, "grade_keyword": gk], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("ekspor") || l.contains("export") {
                let fmt = l.contains("shp") || l.contains("shapefile") ? "shp" : (l.contains("kmz") ? "kmz" : (l.contains("geojson") ? "geojson" : (l.contains("csv") || l.contains("excel") ? "csv" : (l.contains("ammpack") ? "ammpack" : "dxf"))))
                logs.append(executeTool(name: "export_data", args: ["format": fmt], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("satelit") || l.contains("bing") || l.contains("topo") || l.contains("peta dasar") || l.contains("basemap") {
                let st = l.contains("satelit") || l.contains("bing") ? "satellite" : (l.contains("topo") ? "topo" : "osm")
                logs.append(executeTool(name: "switch_basemap", args: ["style": st], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("simbologi") || l.contains("warnai") || l.contains("warna grade") {
                logs.append(executeTool(name: "apply_layer_symbology", args: ["by_grade": true], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("radius tidak aman") || l.contains("zona bahaya") || l.contains("blasting") || l.contains("lereng retak") {
                logs.append(executeTool(name: "add_unsafe_radius", args: ["name": l.contains("blasting") ? "Zona Blasting" : "Lereng Retak", "radius_m": nums.first ?? 50.0], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("stakeout") || SmartCoordinatePasteParser.parse(clause, defaultZone: viewModel.effectiveUtmZone(for: nil)) != nil {
                logs.append(executeTool(name: "smart_navigate_or_stakeout", args: ["coordinate_text": clause, "start_stakeout": l.contains("stakeout")], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if l.contains("buka ") || l.contains("brunton") || l.contains("stereonet") || l.contains("prisma") || l.contains("tarp") || l.contains("log bor") || l.contains("eom") || l.contains("cut") || l.contains("lidar") || l.contains("ar ") || l.contains("plugin") || l.contains("anotasi") || l.contains("foto") || l.contains("helmert") || l.contains("tm-3") || l.contains("tm3") || l.contains("leica") || l.contains("sokkia") {
                logs.append(executeTool(name: "open_tool_sheet", args: ["tool_name": clause], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else {
                logs.append(executeTool(name: "summarize_active_map", args: [:], viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            }
        }

        let reply = logs.map { ($0.succeeded ? "✅ " : "⚠️ ") + $0.summary }.joined(separator: "\n\n")
        return (reply, logs)
    }

    private func extractNumbers(_ text: String) -> [Double] {
        let cleaned = text.replacingOccurrences(of: ",", with: ".")
        guard let regex = try? NSRegularExpression(pattern: #"-?\d+(?:\.\d+)?"#) else { return [] }
        let ns = cleaned as NSString
        return regex.matches(in: cleaned, range: NSRange(location: 0, length: ns.length)).compactMap {
            Double(ns.substring(with: $0.range))
        }
    }

    // MARK: - 2. Google Gemini Interactions API Agentic Function Calling (API Key OR OAuth Bearer Token)

    private func runGeminiAgent(
        prompt: String,
        context: String,
        apiKey: String,
        model: String,
        viewModel: MapViewModel,
        onOpenToolboxAction: @escaping (IPadSuperToolboxAction) -> Void
    ) async throws -> (String, [AMMAiToolExecutionLog], String) {
        let fallbackModel = "gemini-3.5-flash-lite"
        var candidates: [(endpoint: String, model: String)] = [
            ("https://generativelanguage.googleapis.com/v1/interactions", model)
        ]
        if model != fallbackModel {
            candidates.append(("https://generativelanguage.googleapis.com/v1/interactions", fallbackModel))
        }
        candidates.append(("https://generativelanguage.googleapis.com/v1beta/interactions", fallbackModel))

        var lastError: Error?
        for (idx, attempt) in candidates.enumerated() {
            do {
                let (reply, logs) = try await performGeminiInteractionCall(
                    endpoint: attempt.endpoint,
                    prompt: prompt,
                    context: context,
                    apiKey: apiKey,
                    model: attempt.model,
                    viewModel: viewModel,
                    onOpenToolboxAction: onOpenToolboxAction
                )
                return (reply, logs, attempt.model)
            } catch let err as NSError {
                lastError = err
                let canFallback = (err.code == 404 || err.code == 403 || err.code == 400) && idx < candidates.count - 1
                if !canFallback {
                    throw err
                }
            }
        }
        throw lastError ?? NSError(domain: "Gemini", code: 404, userInfo: [NSLocalizedDescriptionKey: "Model Gemini tidak tersedia untuk API Key ini."])
    }

    private func performGeminiInteractionCall(
        endpoint: String,
        prompt: String,
        context: String,
        apiKey: String,
        model: String,
        viewModel: MapViewModel,
        onOpenToolboxAction: @escaping (IPadSuperToolboxAction) -> Void
    ) async throws -> (String, [AMMAiToolExecutionLog]) {
        guard let url = URL(string: endpoint) else { throw URLError(.badURL) }

        let isOAuthBearer = apiKey.hasPrefix("ya29.")
        var req = URLRequest(url: url, timeoutInterval: 40)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("2026-05-20", forHTTPHeaderField: "Api-Revision")
        if isOAuthBearer {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        } else {
            req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        }

        let interactionTools: [[String: Any]] = toolSchemas.map { schema in
            var t = schema
            t["type"] = "function"
            return t
        }

        let body: [String: Any] = [
            "model": model,
            "system_instruction": systemPrompt + "\n\n" + context,
            "input": prompt,
            "tools": interactionTools
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        try checkHttpStatus(resp, data: data)

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "Gemini", code: 2, userInfo: [NSLocalizedDescriptionKey: "Respons Gemini tidak valid."])
        }

        var logs: [AMMAiToolExecutionLog] = []
        var textReplies: [String] = []

        // Interactions API v1/v1beta steps schema (primary) + legacy outputs schema (fallback)
        let items = (json["steps"] as? [[String: Any]]) ?? (json["outputs"] as? [[String: Any]]) ?? []
        for item in items {
            let itemType = (item["type"] as? String) ?? ""
            if itemType == "function_call", let fname = item["name"] as? String {
                let fargs = (item["arguments"] as? [String: Any]) ?? (item["args"] as? [String: Any]) ?? [:]
                logs.append(executeTool(name: fname, args: fargs, viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if itemType == "model_output", let contentArr = item["content"] as? [[String: Any]] {
                for part in contentArr {
                    if (part["type"] as? String) == "text",
                       let txt = part["text"] as? String,
                       !txt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        textReplies.append(txt.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
            } else if itemType == "text",
                      let txt = item["text"] as? String,
                      !txt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                textReplies.append(txt.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }

        if logs.isEmpty && textReplies.isEmpty,
           let directText = json["output_text"] as? String,
           !directText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            textReplies.append(directText.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let finalReply = textReplies.isEmpty
            ? logs.map { ($0.succeeded ? "✅ " : "⚠️ ") + $0.summary }.joined(separator: "\n\n")
            : textReplies.joined(separator: "\n\n")
        return (finalReply.isEmpty ? "Perintah selesai diproses oleh Gemini." : finalReply, logs)
    }

    // MARK: - 3. OpenAI GPT & Local OpenAI-Compatible LLM (Ollama / LM Studio) Function Calling

    private func runOpenAICompatibleAgent(
        prompt: String,
        context: String,
        apiKey: String,
        endpoint: String,
        model: String,
        viewModel: MapViewModel,
        onOpenToolboxAction: @escaping (IPadSuperToolboxAction) -> Void
    ) async throws -> (String, [AMMAiToolExecutionLog]) {
        guard let url = URL(string: endpoint) else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: 40)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }

        let openAiTools = toolSchemas.map { ["type": "function", "function": $0] }
        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": systemPrompt + "\n\n" + context],
                ["role": "user", "content": prompt]
            ],
            "tools": openAiTools,
            "tool_choice": "auto"
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        try checkHttpStatus(resp, data: data)

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any] else {
            throw NSError(domain: "OpenAI", code: 2, userInfo: [NSLocalizedDescriptionKey: "Respons GPT tidak valid."])
        }

        var logs: [AMMAiToolExecutionLog] = []
        if let toolCalls = msg["tool_calls"] as? [[String: Any]] {
            for tc in toolCalls {
                if let fn = tc["function"] as? [String: Any], let fname = fn["name"] as? String {
                    let argStr = (fn["arguments"] as? String) ?? "{}"
                    let fargs = (try? JSONSerialization.jsonObject(with: Data(argStr.utf8)) as? [String: Any]) ?? [:]
                    logs.append(executeTool(name: fname, args: fargs, viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
                }
            }
        }
        let contentStr = (msg["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let finalReply = !contentStr.isEmpty
            ? contentStr
            : logs.map { ($0.succeeded ? "✅ " : "⚠️ ") + $0.summary }.joined(separator: "\n\n")
        return (finalReply.isEmpty ? "Perintah selesai diproses." : finalReply, logs)
    }

    // MARK: - 4. Anthropic Claude Messages API Tool Use

    private func runClaudeAgent(
        prompt: String,
        context: String,
        apiKey: String,
        model: String,
        viewModel: MapViewModel,
        onOpenToolboxAction: @escaping (IPadSuperToolboxAction) -> Void
    ) async throws -> (String, [AMMAiToolExecutionLog]) {
        guard let url = URL(string: "https://api.anthropic.com/v1/messages") else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: 40)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let claudeTools: [[String: Any]] = toolSchemas.map { s in
            [
                "name": s["name"] ?? "",
                "description": s["description"] ?? "",
                "input_schema": s["parameters"] ?? ["type": "object", "properties": [:]]
            ]
        }
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 1024,
            "system": systemPrompt + "\n\n" + context,
            "messages": [["role": "user", "content": prompt]],
            "tools": claudeTools
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        try checkHttpStatus(resp, data: data)

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let blocks = json["content"] as? [[String: Any]] else {
            throw NSError(domain: "Claude", code: 2, userInfo: [NSLocalizedDescriptionKey: "Respons Claude tidak valid."])
        }

        var logs: [AMMAiToolExecutionLog] = []
        var texts: [String] = []
        for blk in blocks {
            let bType = blk["type"] as? String
            if bType == "tool_use", let fname = blk["name"] as? String {
                let fargs = (blk["input"] as? [String: Any]) ?? [:]
                logs.append(executeTool(name: fname, args: fargs, viewModel: viewModel, onOpenToolboxAction: onOpenToolboxAction))
            } else if bType == "text", let t = blk["text"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                texts.append(t)
            }
        }
        let finalReply = texts.isEmpty
            ? logs.map { ($0.succeeded ? "✅ " : "⚠️ ") + $0.summary }.joined(separator: "\n\n")
            : texts.joined(separator: "\n\n")
        return (finalReply.isEmpty ? "Perintah selesai diproses oleh Claude." : finalReply, logs)
    }

    private func checkHttpStatus(_ resp: URLResponse, data: Data) throws {
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let bodySnippet = String(data: data.prefix(260), encoding: .utf8) ?? ""
            throw NSError(domain: "AMMAi", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode): \(bodySnippet)"])
        }
    }
}
