import AVFoundation
import CoreGraphics
import Foundation
import Observation
import SwiftUI
import UIKit

/// Orchestrates camera → OCR → tracking → translation → logging.
///
/// Everything user-visible on the live screen is derived from `overlays`,
/// which is rebuilt whenever a frame is processed.
@Observable
@MainActor
final class CameraViewModel {
    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let danish: String
        let english: String
        let isNew: Bool
    }

    // MARK: - Collaborators

    let controller = CameraController()
    private let ocr = OCRService()
    private let coordinator = TranslationCoordinator.shared
    private let storage: StorageManager
    private let settings = AppSettings.shared
    private var tracker = TextTracker()

    // MARK: - Published state

    private(set) var overlays: [OverlayItem] = []
    private(set) var isFrozen = false
    private(set) var frozenImage: UIImage?
    private(set) var isProcessingFrozenFrame = false
    private(set) var toast: Toast?
    private(set) var recognisedLineCount = 0
    private(set) var offlineModelState: OfflineModelState = .unknown
    private(set) var isTranslationSessionLive = false
    private(set) var statusMessage: String?

    var showsDanishUnsupportedWarning: Bool { !OCRService.supportsDanish }

    // MARK: - Private state

    private var tracks: [TrackedPhrase] = []
    /// Translations keyed by de-dup key, so a phrase translated once this
    /// session is reused for every later frame.
    private var translations: [String: TranslationOutcome] = [:]
    private var pendingTranslationKeys: Set<String> = []
    private var loggedKeysThisSession: Set<String> = []
    private var pinchBaseZoom: CGFloat = 1
    private var toastTask: Task<Void, Never>?
    private var isRunning = false

    init(storage: StorageManager = .shared) {
        self.storage = storage
    }

    // MARK: - Lifecycle

    func onAppear() async {
        Haptics.prepare()
        await controller.requestAccess()
        guard controller.authorization == .authorized else { return }

        controller.configure()
        controller.frameGate.minimumInterval = 1.0 / 6.0
        controller.frameGate.onFrame = { [ocr, weak self] buffer in
            // Runs on the capture queue — Vision work happens here, never on main.
            let observations = (try? ocr.recognize(pixelBuffer: buffer)) ?? []
            Task { @MainActor in
                self?.ingest(observations)
                self?.controller.frameGate.frameProcessed()
            }
        }
        // The gate is paused when this screen goes away (and by Freeze Frame),
        // so always un-pause on the way back in from the History tab.
        resetFrozenState()
        controller.frameGate.reset()
        controller.frameGate.isPaused = false
        controller.start()
        isRunning = true

        await warmUp()
    }

    func onDisappear() {
        resetFrozenState()
        controller.frameGate.isPaused = true
        controller.stop()
        isRunning = false
        toastTask?.cancel()
    }

    private func warmUp() async {
        // Previously seen words translate instantly.
        let seed = storage.cacheSeed()
        await coordinator.seedCacheFromDatabase(seed)

        let engine = AppleTranslationEngine.shared
        await engine.refreshAvailability()
        offlineModelState = engine.modelState
        engine.activate()
        isTranslationSessionLive = engine.isSessionLive
    }

    func refreshTranslationState() {
        let engine = AppleTranslationEngine.shared
        offlineModelState = engine.modelState
        isTranslationSessionLive = engine.isSessionLive
    }

    func downloadOfflineLanguagePack() {
        AppleTranslationEngine.shared.downloadOfflineModels()
        statusMessage = "Asking iOS for the Danish language pack…"
        Task {
            try? await Task.sleep(for: .seconds(2))
            await AppleTranslationEngine.shared.refreshAvailability()
            refreshTranslationState()
            statusMessage = nil
        }
    }

    // MARK: - Frame pipeline

    private func ingest(_ observations: [TextObservation]) {
        recognisedLineCount = observations.count
        tracker.minimumCharacters = settings.minimumCharacters

        let updated = tracker.update(with: observations)
        tracks = Array(updated.prefix(settings.maxOverlays))

        requestTranslations(for: tracks)
        rebuildOverlays()
        autoSaveIfNeeded()
    }

    private func requestTranslations(for tracks: [TrackedPhrase]) {
        let missing = tracks
            .filter { translations[$0.key] == nil && !pendingTranslationKeys.contains($0.key) }
            .map { (key: $0.key, text: $0.danishText) }
        guard !missing.isEmpty else { return }

        for item in missing { pendingTranslationKeys.insert(item.key) }
        let texts = missing.map(\.text)
        let keysByText = Dictionary(missing.map { ($0.text, $0.key) }, uniquingKeysWith: { first, _ in first })

        Task { [weak self] in
            guard let self else { return }
            let results = await coordinator.translate(texts)
            for (text, outcome) in results {
                if let key = keysByText[text] {
                    self.translations[key] = outcome
                }
            }
            for item in missing { self.pendingTranslationKeys.remove(item.key) }
            self.rebuildOverlays()
        }
    }

    private func rebuildOverlays() {
        let threshold = settings.stabilitySeconds
        let now = Date.now

        overlays = tracks.compactMap { track in
            guard let rect = controller.viewRect(forVisionBox: track.normalizedRect) else { return nil }
            guard rect.width > 12, rect.height > 8 else { return nil }
            let stable = now.timeIntervalSince(track.stableSince)
            return OverlayItem(
                id: track.id,
                key: track.key,
                danishText: track.danishText,
                englishText: translations[track.key]?.english,
                rect: rect.insetBy(dx: -6, dy: -4),
                isLogged: loggedKeysThisSession.contains(track.key),
                stabilityProgress: threshold > 0 ? min(1, stable / threshold) : 1
            )
        }
    }

    // MARK: - Logging

    private func autoSaveIfNeeded() {
        guard settings.loggingMode == .smartAuto, !isFrozen else { return }
        let threshold = settings.stabilitySeconds
        let now = Date.now

        for track in tracks {
            guard !track.hasBeenLogged,
                  !loggedKeysThisSession.contains(track.key),
                  now.timeIntervalSince(track.stableSince) >= threshold,
                  // Never log an untranslated phrase: a Danish-only row is noise.
                  let outcome = translations[track.key],
                  !outcome.english.isEmpty
            else { continue }

            commitLog(danish: track.danishText, outcome: outcome, source: .auto)
            tracker.markLogged(key: track.key)
        }
    }

    /// Tap-to-save from an overlay pill.
    func saveTapped(_ item: OverlayItem) {
        guard let english = item.englishText, !english.isEmpty else {
            statusMessage = "Still translating \"\(item.danishText)\"…"
            Haptics.failure()
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                statusMessage = nil
            }
            return
        }
        let outcome = translations[item.key] ?? TranslationOutcome(english: english, engine: "")
        commitLog(danish: item.danishText, outcome: outcome, source: .tap)
        tracker.markLogged(key: item.key)
        rebuildOverlays()
    }

    private func commitLog(danish: String, outcome: TranslationOutcome, source: CaptureSource) {
        guard let result = storage.log(
            danishText: danish,
            englishText: outcome.english,
            source: source,
            engine: outcome.engine
        ) else { return }

        loggedKeysThisSession.insert(ScanEntry.normalisedKey(for: danish))
        Haptics.logged(isNew: result.isNew)
        showToast(danish: result.entry.danishText, english: result.entry.englishText, isNew: result.isNew)
        rebuildOverlays()
    }

    private func showToast(danish: String, english: String, isNew: Bool) {
        toast = Toast(danish: danish, english: english, isNew: isNew)
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: - Freeze frame

    func toggleFreeze() {
        isFrozen ? unfreeze() : freeze()
    }

    private func freeze() {
        frozenImage = controller.snapshot()
        controller.frameGate.isPaused = true
        isFrozen = true
        Haptics.freeze()
        runDetailedPass()
    }

    private func unfreeze() {
        resetFrozenState()
        controller.frameGate.reset()
        controller.frameGate.isPaused = false
        Haptics.freeze()
    }

    /// Drops the frozen still and every tracked phrase, without touching the
    /// capture gate or firing a haptic — shared by unfreeze and screen teardown.
    private func resetFrozenState() {
        isFrozen = false
        frozenImage = nil
        isProcessingFrozenFrame = false
        tracker.reset()
        tracks = []
        overlays = []
    }

    /// A second, finer recognition pass over the still frame so dense
    /// ingredient lists and small print come through.
    private func runDetailedPass() {
        guard let cgImage = controller.cgSnapshot() else { return }
        isProcessingFrozenFrame = true
        let ocr = self.ocr

        Task.detached(priority: .userInitiated) { [weak self] in
            let observations = (try? ocr.recognizeDetailed(cgImage: cgImage)) ?? []
            await MainActor.run {
                guard let self, self.isFrozen else { return }
                // Snap straight to the detailed boxes rather than easing from
                // the live ones.
                self.tracker.reset()
                self.ingest(observations)
                self.isProcessingFrozenFrame = false
            }
        }
    }

    // MARK: - Camera controls

    func toggleTorch() {
        controller.toggleTorch()
        Haptics.freeze()
    }

    func beginPinch() { pinchBaseZoom = controller.zoomFactor }

    func updatePinch(_ scale: CGFloat) {
        controller.rampZoom(by: scale, from: pinchBaseZoom)
    }

    func focus(at point: CGPoint) {
        controller.focus(atViewPoint: point)
    }

    /// Shown relative to the main lens, so a fresh launch reads "1.0×".
    var zoomLabel: String {
        String(format: "%.1f×", controller.relativeZoom)
    }

    // MARK: - Session reset

    func clearSessionLog() {
        loggedKeysThisSession.removeAll()
        tracker.reset()
        tracks = []
        overlays = []
    }
}
