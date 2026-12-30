import SwiftUI

// MARK: - iPad Exclusive Agentic AI Copilot Sheet (Offline AI + Gemini + GPT + Claude + Local LLM)

struct IPadAiCopilotSheet: View {
    @ObservedObject var viewModel: MapViewModel
    @ObservedObject private var ai = AMMAiCopilotService.shared
    let isDark: Bool
    let onOpenToolboxAction: (IPadSuperToolboxAction) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var inputText = ""
    @State private var showSettings = false

    init(
        viewModel: MapViewModel,
        isDark: Bool,
        onOpenToolboxAction: @escaping (IPadSuperToolboxAction) -> Void
    ) {
        self.viewModel = viewModel
        self.isDark = isDark
        self.onOpenToolboxAction = onOpenToolboxAction
    }

    private let quickPrompts: [(String, String)] = [
        ("Ringkas Peta", "Ringkas data peta aktif, kadar assay, luas poligon, dan model 3D"),
        ("Blast 4×5m", "Buat blast pattern 4x5m azimuth 0 lalu simpan ke peta"),
        ("Grade Jalan & DT", "Analisis grade jalan tambang 25m dan hitung kebutuhan DT"),
        ("Kontur TIN 2m", "Bangun permukaan TIN dan buat garis kontur 2m"),
        ("Pit Shell 4 Bench", "Proyeksikan pit bench shell 4 jenjang tinggi 6m"),
        ("Buffer 20m", "Buat buffer 20m di sekeliling fitur utama"),
        ("QChainage STA 25m", "Jalankan plugin qchainage 25m"),
        ("Audit QA/QC", "Jalankan audit geometri duplikat dan sliver"),
        ("Rekap Ore Blok", "Hitung rekap grade assay dan tonase ore blok SG 1.75"),
        ("Ekspor DXF", "Ekspor peta aktif ke AutoCAD DXF UTM"),
        ("Satelit Bing", "Ganti peta dasar ke satelit Bing"),
        ("Buka Brunton", "Buka kompas geologi brunton dan stereonet")
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                providerBar
                Divider()
                chatScrollView
                Divider()
                quickPromptStrip
                inputBar
            }
            .background(AMMTheme.background(isDark: isDark))
            .navigationTitle("AMM AI Copilot (iPad)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Label("Model & API", systemImage: "slider.horizontal.3")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            ai.clearHistory()
                        } label: {
                            Image(systemName: "trash")
                        }
                        Button("Tutup") { dismiss() }
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                AMMAiProviderSettingsSheet(isDark: isDark)
            }
        }
    }

    private var providerBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AMMAiProvider.allCases) { prov in
                    let active = ai.selectedProvider == prov
                    Button {
                        ai.selectedProvider = prov
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: prov.iconName)
                                .font(.caption2.weight(.bold))
                            Text(prov.shortLabel)
                                .font(.caption.weight(.bold))
                            if prov.requiresApiKey && !AMMAiKeychainStore.loadKey(for: prov).isEmpty {
                                Circle().fill(Color.green).frame(width: 6, height: 6)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(active ? Color(hex: prov.accentHex) : Color.secondary.opacity(0.14))
                        .foregroundColor(active ? .white : AMMTheme.onSurface(isDark: isDark))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if ai.selectedProvider != .offlineOnDevice {
                    Menu {
                        ForEach(ai.selectedProvider.defaultModels, id: \.self) { m in
                            Button(m) { ai.selectedModel = m }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(ai.selectedModel)
                                .font(.caption2.monospaced().weight(.semibold))
                            Image(systemName: "chevron.down").font(.system(size: 9))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.secondary.opacity(0.14))
                        .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private var chatScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(ai.messages) { msg in
                        messageBubble(msg)
                            .id(msg.id)
                    }
                    if ai.isProcessing {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("AI sedang memilih & menjalankan tool pada peta...")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(12)
                        .background(AMMTheme.surface(isDark: isDark))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(14)
            }
            .onChange(of: ai.messages.count) { _ in
                if let last = ai.messages.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    private func messageBubble(_ msg: AMMAiChatMessage) -> some View {
        HStack {
            if msg.isUser { Spacer(minLength: 80) }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: msg.isUser ? "person.fill" : "sparkles")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(msg.isUser ? .white.opacity(0.9) : Color(hex: 0xA855F7))
                    Text(msg.isUser ? "Anda" : msg.providerLabel)
                        .font(.caption2.weight(.heavy))
                        .foregroundColor(msg.isUser ? .white.opacity(0.85) : .secondary)
                }

                if !msg.toolLogs.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(msg.toolLogs) { log in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: log.succeeded ? "bolt.fill" : "exclamationmark.triangle.fill")
                                    .font(.caption2)
                                    .foregroundColor(log.succeeded ? Color(hex: 0x10B981) : Color(hex: 0xF59E0B))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(log.toolName)
                                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                                        .foregroundColor(log.succeeded ? Color(hex: 0x10B981) : Color(hex: 0xF59E0B))
                                    Text(log.summary)
                                        .font(.caption2)
                                        .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.secondary.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }

                Text(msg.text)
                    .font(.subheadline)
                    .foregroundColor(msg.isUser ? .white : AMMTheme.onSurface(isDark: isDark))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(msg.isUser ? Color(hex: 0x2563EB) : AMMTheme.surface(isDark: isDark))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(msg.isUser ? Color.clear : Color.secondary.opacity(0.22), lineWidth: 1)
            )
            if !msg.isUser { Spacer(minLength: 60) }
        }
    }

    private var quickPromptStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(0..<quickPrompts.count, id: \.self) { idx in
                    let item = quickPrompts[idx]
                    Button {
                        send(item.1)
                    } label: {
                        Text(item.0)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(hex: 0xA855F7).opacity(0.14))
                            .foregroundColor(Color(hex: 0xA855F7))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(ai.isProcessing)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            TextField("Perintahkan AI (misal: buat blast pattern 4x5m lalu ekspor DXF)...", text: $inputText)
                .textFieldStyle(.roundedBorder)
                .onSubmit { send(inputText) }
            Button {
                send(inputText)
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .foregroundColor(inputText.trimmingCharacters(in: .whitespaces).isEmpty || ai.isProcessing ? .gray : Color(hex: 0xA855F7))
            }
            .disabled(inputText.trimmingCharacters(in: .whitespaces).isEmpty || ai.isProcessing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AMMTheme.surface(isDark: isDark))
    }

    private func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !ai.isProcessing else { return }
        inputText = ""
        Task {
            await ai.sendPrompt(trimmed, viewModel: viewModel) { action in
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    onOpenToolboxAction(action)
                }
            }
        }
    }
}

// MARK: - AI Provider & API Key Settings Sheet (Keychain Secured)

private struct AMMAiProviderSettingsSheet: View {
    @ObservedObject private var ai = AMMAiCopilotService.shared
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var geminiKey = ""
    @State private var openaiKey = ""
    @State private var claudeKey = ""
    @State private var localUrl = ""
    @State private var customModelId = ""
    @State private var savedNote: String? = nil

    init(isDark: Bool) {
        self.isDark = isDark
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Mode AI Offline (Bawaan — 100% Tanpa Internet)") {
                    Text("Mode 'Offline AI' bekerja langsung di iPad tanpa sinyal, tanpa kuota, dan tanpa API Key. Mendukung perintah berantai bahasa Indonesia untuk mengeksekusi 20+ tools AMM Maps & 22 plugin QGIS.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                if ai.selectedProvider != .offlineOnDevice {
                    Section("Model ID Aktif (\(ai.selectedProvider.shortLabel))") {
                        TextField("Contoh: gemini-3.5-flash-lite / gemini-helium", text: $customModelId)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .font(.caption.monospaced())
                        Text("Bisa memilih dari daftar cepat atau ketik langsung Model ID terbaru.")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }

                Section("Google Gemini (Interactions API — Tanpa Login OAuth)") {
                    Text("Mendukung Gemini 3.5 Flash-Lite (bawaan gratis), Gemini Helium, Gemini 4 Neon & Carbon. Masukkan API Key gratis dari Google AI Studio (aistudio.google.com/apikey) atau OAuth Bearer token (ya29...).")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    SecureField("AIzaSy... (Gemini API Key)", text: $geminiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    if let url = URL(string: "https://aistudio.google.com/apikey") {
                        Link("Buat / Ambil Gemini API Key Gratis →", destination: url)
                            .font(.caption.weight(.bold))
                    }
                }

                Section("OpenAI GPT (gpt-4o / gpt-4o-mini / o3-mini)") {
                    SecureField("sk-... (OpenAI API Key)", text: $openaiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                }

                Section("Anthropic Claude (Claude 3.7 Sonnet / 3.5 Haiku)") {
                    SecureField("sk-ant-... (Anthropic API Key)", text: $claudeKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                }

                Section("Local LLM On-Device / Server Camp (Ollama / LM Studio)") {
                    TextField("http://localhost:11434/v1/chat/completions", text: $localUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .font(.caption.monospaced())
                }

                Section {
                    Button {
                        AMMAiKeychainStore.saveKey(geminiKey, for: .gemini)
                        AMMAiKeychainStore.saveKey(openaiKey, for: .openai)
                        AMMAiKeychainStore.saveKey(claudeKey, for: .claude)
                        ai.localEndpointURL = localUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                        let trimmedModel = customModelId.trimmingCharacters(in: .whitespacesAndNewlines)
                        if ai.selectedProvider != .offlineOnDevice && !trimmedModel.isEmpty {
                            ai.selectedModel = trimmedModel
                        }
                        savedNote = "Semua kredensial & model tersimpan aman di iPad Keychain!"
                    } label: {
                        Label("Simpan Pengaturan ke Keychain", systemImage: "lock.shield.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0x059669))

                    if let note = savedNote {
                        Text(note).font(.caption).foregroundColor(Color(hex: 0x059669))
                    }
                }
            }
            .navigationTitle("Pengaturan Model AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Selesai") { dismiss() } }
            }
            .onAppear {
                geminiKey = AMMAiKeychainStore.loadKey(for: .gemini)
                openaiKey = AMMAiKeychainStore.loadKey(for: .openai)
                claudeKey = AMMAiKeychainStore.loadKey(for: .claude)
                localUrl = ai.localEndpointURL
                customModelId = ai.selectedModel
            }
        }
    }
}
