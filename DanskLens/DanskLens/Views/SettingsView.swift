import SwiftUI
import Translation

struct SettingsView: View {
    @State private var settings = AppSettings.shared
    @State private var engine = AppleTranslationEngine.shared
    @State private var apiKeyDraft = ""
    @State private var cachedPhrases = 0
    @State private var showsClearCacheConfirmation = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            loggingSection
            translationSection
            fallbackSection
            overlaySection
            sheetSection
            diagnosticsSection
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
            }
        }
        .task {
            await engine.refreshAvailability()
            cachedPhrases = await TranslationCoordinator.shared.cachedPhraseCount()
            apiKeyDraft = KeychainStore.get(settings.fallbackProvider.keychainAccount) ?? ""
        }
        .onChange(of: settings.fallbackProvider) { _, provider in
            apiKeyDraft = KeychainStore.get(provider.keychainAccount) ?? ""
        }
        .confirmationDialog(
            "Clear the translation cache?",
            isPresented: $showsClearCacheConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear cache", role: .destructive) {
                Task {
                    await TranslationCoordinator.shared.clearCache()
                    cachedPhrases = await TranslationCoordinator.shared.cachedPhraseCount()
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Saved words stay in the sheet. Previously translated phrases will simply be translated again next time.")
        }
    }

    // MARK: - Sections

    private var loggingSection: some View {
        Section {
            Picker("Mode", selection: $settings.loggingMode) {
                ForEach(LoggingMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Text(settings.loggingMode.subtitle)
                .font(.footnote)
                .foregroundStyle(.secondary)

            if settings.loggingMode == .smartAuto {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Hold steady for")
                        Spacer()
                        Text("\(settings.stabilitySeconds, specifier: "%.1f") s")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.stabilitySeconds, in: 0.5...4.0, step: 0.1)
                }
            }

            Stepper(
                "Ignore text under \(settings.minimumCharacters) characters",
                value: $settings.minimumCharacters,
                in: 1...8
            )

            TextField("Location / Store (optional)", text: $settings.storeName)
                .textInputAutocapitalization(.words)

            Toggle("Auto-fill category", isOn: $settings.autoCategorise)
            Toggle("Haptic feedback on save", isOn: $settings.hapticsEnabled)
        } header: {
            Text("Logging")
        } footer: {
            Text("New rows are de-duplicated: scanning a word you already have bumps its Times Scanned counter and Last Seen date instead of adding a second row.")
        }
    }

    private var translationSection: some View {
        Section {
            LabeledContent("On-device Danish → English") {
                Text(offlineStatusText)
                    .foregroundStyle(offlineStatusColor)
            }

            if engine.modelState != .installed {
                Button {
                    engine.downloadOfflineModels()
                } label: {
                    Label("Download Danish language pack", systemImage: "arrow.down.circle")
                }
                .disabled(engine.modelState == .unsupported)
            }

            LabeledContent("Danish text recognition") {
                Text(OCRService.supportsDanish ? "Supported" : "Not supported")
                    .foregroundStyle(OCRService.supportsDanish ? .green : .orange)
            }
        } header: {
            Text("Translation engine")
        } footer: {
            Text("Apple's Translation framework runs fully offline once the Danish pack is downloaded — no network, no API cost. The Simulator cannot download language packs, so test on device.")
        }
    }

    private var fallbackSection: some View {
        Section {
            Picker("Fallback API", selection: $settings.fallbackProvider) {
                ForEach(RemoteTranslationProvider.allCases) { provider in
                    Text(provider.title).tag(provider)
                }
            }

            if settings.fallbackProvider != .none {
                SecureField(settings.fallbackProvider.keyHint, text: $apiKeyDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Button("Save key to Keychain") {
                    KeychainStore.set(apiKeyDraft, for: settings.fallbackProvider.keychainAccount)
                    Haptics.logged(isNew: true)
                }
                .disabled(apiKeyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("Network fallback")
        } footer: {
            Text("Used only when on-device translation is unavailable on this OS version or times out. The key is stored in the Keychain, never in the spreadsheet or a log.")
        }
    }

    private var overlaySection: some View {
        Section {
            Stepper("Show up to \(settings.maxOverlays) labels", value: $settings.maxOverlays, in: 3...30)
        } header: {
            Text("Overlay")
        } footer: {
            Text("Lower this on dense ingredient lists so the biggest text stays readable.")
        }
    }

    private var sheetSection: some View {
        Section {
            LabeledContent("Workbook", value: ExcelExporter.workbookName)
            LabeledContent("Folder", value: ExcelExporter.isUsingICloud ? "iCloud Drive › DanskLens" : "On My iPhone › DanskLens")
            Toggle("Mirror every save to CSV", isOn: $settings.mirrorToCSV)
        } header: {
            Text("Master sheet")
        } footer: {
            Text("The workbook is rebuilt from the database each time you export, so there is always exactly one master file rather than a pile of dated copies. The CSV is appended row by row as you shop.")
        }
    }

    private var diagnosticsSection: some View {
        Section {
            LabeledContent("Saved words", value: "\(StorageManager.shared.totalEntries)")
            LabeledContent("Cached phrases", value: "\(cachedPhrases)")
            Button("Clear translation cache", role: .destructive) {
                showsClearCacheConfirmation = true
            }
            if let error = StorageManager.shared.storeError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            if let error = engine.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Diagnostics")
        }
    }

    private var offlineStatusText: String {
        switch engine.modelState {
        case .installed: "Ready offline"
        case .needsDownload: "Needs download"
        case .unsupported: "Unsupported on this device"
        case .unknown: "Checking…"
        }
    }

    private var offlineStatusColor: Color {
        switch engine.modelState {
        case .installed: .green
        case .needsDownload: .yellow
        case .unsupported: .orange
        case .unknown: .secondary
        }
    }
}
