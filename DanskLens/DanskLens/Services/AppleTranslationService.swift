import Foundation
import Observation
import Translation

/// Owns the live `TranslationSession` vended by SwiftUI's `.translationTask`.
///
/// Apple only hands out a session inside that modifier's closure, and the
/// session is valid only for as long as the closure is running. So the engine
/// keeps the closure alive for the lifetime of the camera screen and pumps
/// translation jobs through it from an `AsyncStream`. Everything else in the
/// app just awaits `AppleTranslationService.translate(_:)` and never sees this.
@Observable
@MainActor
final class AppleTranslationEngine {
    static let shared = AppleTranslationEngine()

    struct Job: Sendable {
        let texts: [String]
        let reply: CheckedContinuation<[String: String], Error>
    }

    /// Danish → English, the only pair this app ever asks for.
    static let sourceLanguage = Locale.Language(identifier: "da")
    static let targetLanguage = Locale.Language(identifier: "en")

    private(set) var modelState: OfflineModelState = .unknown
    private(set) var isSessionLive = false
    private(set) var lastError: String?

    /// Bound to `.translationTask`. Replacing/invalidating it restarts the session.
    var configuration: TranslationSession.Configuration?

    /// Set before attaching to ask the OS for the offline language pack.
    var shouldPrepareDownload = false

    /// Jobs waiting to be translated — including those that arrived before a
    /// session existed. Held explicitly (rather than inside an `AsyncStream`
    /// buffer) so every continuation can be resumed when the session ends;
    /// a dropped continuation would hang its caller forever.
    private var queue: [Job] = []
    private var signal: AsyncStream<Void>.Continuation?
    private let queueLimit = 24

    private init() {}

    // MARK: - Availability

    func refreshAvailability() async {
        let status = await LanguageAvailability().status(
            from: Self.sourceLanguage,
            to: Self.targetLanguage
        )
        switch status {
        case .installed: modelState = .installed
        case .supported: modelState = .needsDownload
        case .unsupported: modelState = .unsupported
        @unknown default: modelState = .unknown
        }
    }

    /// Creates (or restarts) the session so `.translationTask` fires.
    func activate() {
        if configuration == nil {
            configuration = TranslationSession.Configuration(
                source: Self.sourceLanguage,
                target: Self.targetLanguage
            )
        } else {
            configuration?.invalidate()
        }
    }

    /// One-tap offline language pack download.
    func downloadOfflineModels() {
        shouldPrepareDownload = true
        activate()
    }

    // MARK: - Session pump

    /// Call from `.translationTask { session in await engine.run(with: session) }`.
    /// Returns only when the task is cancelled or the view goes away.
    func run(with session: TranslationSession) async {
        if shouldPrepareDownload {
            shouldPrepareDownload = false
            do {
                // Presents the system "Download Danish" sheet when needed.
                try await session.prepareTranslation()
            } catch {
                lastError = error.localizedDescription
            }
        }

        let (stream, cont) = AsyncStream<Void>.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        signal = cont
        isSessionLive = true
        modelState = .installed
        lastError = nil
        // Pick up anything that queued up while there was no session.
        cont.yield()

        defer {
            isSessionLive = false
            signal?.finish()
            signal = nil
            failQueued(with: TranslationError.engineUnavailable)
        }

        for await _ in stream {
            while !queue.isEmpty {
                let job = queue.removeFirst()
                await perform(job, with: session)
                if Task.isCancelled { break }
            }
            if Task.isCancelled { break }
        }
    }

    private func failQueued(with error: Error) {
        let pending = queue
        queue.removeAll()
        for job in pending { job.reply.resume(throwing: error) }
    }

    private func perform(_ job: Job, with session: TranslationSession) async {
        do {
            // Batch so a frame with eight labels costs one round trip.
            let requests = job.texts.enumerated().map { index, text in
                TranslationSession.Request(sourceText: text, clientIdentifier: String(index))
            }
            let responses = try await session.translations(from: requests)

            var output: [String: String] = [:]
            for response in responses {
                guard let identifier = response.clientIdentifier,
                      let index = Int(identifier),
                      job.texts.indices.contains(index)
                else { continue }
                let translated = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !translated.isEmpty else { continue }
                output[job.texts[index]] = translated
            }
            job.reply.resume(returning: output)
        } catch {
            lastError = error.localizedDescription
            job.reply.resume(throwing: error)
        }
    }

    fileprivate func enqueue(_ job: Job) {
        queue.append(job)
        // Bound the backlog: beyond this the oldest request is failed so the
        // coordinator can fall through to the API fallback or the glossary.
        while queue.count > queueLimit {
            let dropped = queue.removeFirst()
            dropped.reply.resume(throwing: TranslationError.engineUnavailable)
        }
        signal?.yield()
    }
}

/// `TranslationService` façade over the on-device engine.
struct AppleTranslationService: TranslationService {
    var identifier: String { "apple" }

    /// How long a frame's translation may wait before we fall back.
    var timeout: Duration = .seconds(6)

    func isAvailable() async -> Bool {
        await MainActor.run {
            let engine = AppleTranslationEngine.shared
            return engine.isSessionLive || engine.modelState != .unsupported
        }
    }

    func prepare() async throws {
        await MainActor.run { AppleTranslationEngine.shared.downloadOfflineModels() }
    }

    func translate(_ texts: [String]) async throws -> [String: String] {
        let texts = texts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !texts.isEmpty else { return [:] }

        let state = await MainActor.run { AppleTranslationEngine.shared.modelState }
        guard state != .unsupported else { throw TranslationError.engineUnavailable }

        return try await withThrowingTaskGroup(of: [String: String].self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { continuation in
                    Task { @MainActor in
                        AppleTranslationEngine.shared.enqueue(
                            .init(texts: texts, reply: continuation)
                        )
                    }
                }
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw TranslationError.engineUnavailable
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { return [:] }
            return first
        }
    }
}
