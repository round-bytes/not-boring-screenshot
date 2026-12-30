import Foundation
import os

/// Makes GIFs from finished movies, one after the other, while the app goes
/// on.
///
/// The movie goes once its GIF is there, or when the user calls the GIF off;
/// whatever else ends the work leaves the movie.
@MainActor
final class GIFMaker {
    enum Result {
        /// The capture has the movie's place: the same id, another file.
        case made(Capture)
        case failed(Error)
        case cancelled
    }
    typealias Encode = (_ movie: URL, _ url: URL, _ options: GIFOptions, _ progress: @escaping @Sendable (Double) -> Void) async throws -> Void

    /// Replaceable for tests.
    var encode: Encode = { try await GIFEncoder.encode(movie: $0, to: $1, $2, progress: $3) }
    /// From 0 to 1, for the capture with this id.
    var onProgress: ((UUID, Double) -> Void)?
    /// The movie, and what became of its GIF.
    var onEnded: ((Capture, Result) -> Void)?

    private struct Job { let movie: Capture, options: GIFOptions }

    private let store: CaptureStore
    /// The first one is being made.
    private var jobs: [Job] = []
    private var worker: Task<Void, Never>?
    private var encoding: Task<Void, Error>?

    init(store: CaptureStore) {
        self.store = store
    }

    /// How many are still to be made.
    var count: Int { jobs.count }
    var isBusy: Bool { !jobs.isEmpty }

    func make(from movie: Capture, _ options: GIFOptions) {
        jobs.append(Job(movie: movie, options: options))
        guard worker == nil else { return }
        worker = Task {
            while let job = self.jobs.first { await self.run(job) }
            self.worker = nil
        }
    }

    /// The user does not want this one: its movie goes too.
    func cancel(_ id: UUID) {
        guard let place = jobs.firstIndex(where: { $0.movie.id == id }) else { return }
        let movie = jobs.remove(at: place).movie
        if place == 0 { encoding?.cancel() }
        try? FileManager.default.removeItem(at: movie.fileURL)
        onEnded?(movie, .cancelled)
    }

    /// Returns when none is left to be made.
    func finish() async { await worker?.value }

    /// Stops here. The movies that did not become GIFs are the caller's.
    func giveUp() -> [Capture] {
        defer { jobs = [] }
        encoding?.cancel()
        return jobs.map(\.movie)
    }

    private func run(_ job: Job) async {
        let movie = job.movie, url = store.newFileURL(id: movie.id, media: .gif), step = progress(of: movie.id), encode = encode
        let task = Task { try await encode(movie.fileURL, url, job.options, step) }
        encoding = task
        let result = await task.result
        encoding = nil
        // Called off meanwhile: nobody wants what may have been completed.
        guard isWanted(movie.id) else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        jobs.removeFirst()
        switch result {
        case .success:
            try? FileManager.default.removeItem(at: movie.fileURL)
            onEnded?(movie, .made(Self.capture(url, of: movie, size: job.options.size(for: movie.pixelSize))))
        case .failure(let error):
            onEnded?(movie, .failed(error))
        }
    }

    private func isWanted(_ id: UUID) -> Bool { jobs.first?.movie.id == id }

    /// Tells the main thread, once for each hundredth.
    private func progress(of id: UUID) -> @Sendable (Double) -> Void {
        let told = OSAllocatedUnfairLock(initialState: -1)
        return { [weak self] step in
            let hundredths = Int(step * 100)
            let isNews = told.withLock { last in
                defer { last = max(last, hundredths) }
                return hundredths > last
            }
            guard isNews else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.isWanted(id) else { return }
                    self.onProgress?(id, Double(hundredths) / 100)
                }
            }
        }
    }

    /// As large on screen as the movie, with fewer pixels.
    private static func capture(_ url: URL, of movie: Capture, size: CGSize) -> Capture {
        Capture(id: movie.id, fileURL: url, pixelSize: size, scale: movie.scale * size.width / max(movie.pixelSize.width, 1), kind: movie.kind,
                screenRect: movie.screenRect, displayID: movie.displayID, createdAt: movie.createdAt, savedURL: nil, media: .gif, duration: movie.duration,
                source: movie.source)
    }
}
