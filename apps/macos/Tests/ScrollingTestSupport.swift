import CoreMedia
import XCTest
@testable import NotBoringScreenshot

/// A stitcher that says what it is told to.
final class FakeStitcher: StitcherHandleProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var script: [Push]
    private var _pushes: [Data] = [], _previews = 0, _isFinished = false
    private var _length: UInt32 = 0
    /// Holds each push until it is signalled.
    var gate: DispatchSemaphore?
    var error: StitchError?
    /// What `finish` returns.
    var result: Stitched?
    /// Which way it is being scrolled, once that is known.
    var direction: Axis?

    /// Says `.appended` once the script is over.
    init(_ script: [Push] = [], result: Stitched? = Stitched(width: 1, height: 1, rgba: Data([1, 2, 3, 255]))) {
        self.script = script
        self.result = result
    }

    var pushes: [Data] { lock.withLock { _pushes } }
    var previews: Int { lock.withLock { _previews } }
    var isFinished: Bool { lock.withLock { _isFinished } }

    func push(bgra: Data) throws -> Push {
        lock.withLock { _pushes.append(bgra) }
        gate?.wait()
        if let error { throw error }
        return lock.withLock {
            let outcome = script.isEmpty ? Push.appended(added: 10) : script.removeFirst()
            if case .appended(let added) = outcome { _length += added }
            return outcome
        }
    }

    /// What it says next.
    func say(_ push: Push) { lock.withLock { script = [push] } }

    func axis() -> Axis? { direction }
    func length() -> UInt32 { lock.withLock { _length } }

    /// One pixel, as grey as the capture is long.
    func preview(maxSide: UInt32) -> Stitched? {
        lock.withLock {
            _previews += 1
            let grey = UInt8(clamping: _length)
            return Stitched(width: 1, height: 1, rgba: Data([grey, grey, grey, 255]))
        }
    }

    func finish() -> Stitched? {
        lock.withLock { _isFinished = true }
        return result
    }
}

final class FakeScrollingSources: ScrollingSourceMaking {
    var frames = FakeFrameSource()
    var width = 4, height = 3
    var scale: CGFloat = 2
    var error: Error?
    var beforeSource: (@MainActor () -> Void)?
    private(set) var requests: [(rect: CGRect, displayID: CGDirectDisplayID)] = []

    func source(rect: CGRect, displayID: CGDirectDisplayID) async throws -> ScrollingSource {
        requests.append((rect, displayID))
        await beforeSource?()
        if let error { throw error }
        return ScrollingSource(frames: frames, width: width, height: height, scale: scale, colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!)
    }
}

/// Time that passes only when a test says so, and what waits for it.
final class MadeUpTime: @unchecked Sendable {
    private let lock = NSLock()
    private var _now: TimeInterval = 100
    /// From any thread; everything else on the main one.
    private(set) var now: TimeInterval {
        get { lock.withLock { _now } }
        set { lock.withLock { _now = newValue } }
    }
    private var waiting: [(due: TimeInterval, run: () -> Void)] = []

    func later(_ delay: TimeInterval, _ run: @escaping () -> Void) { waiting.append((now + delay, run)) }

    /// The app was busy: nothing ran meanwhile.
    func stall(_ seconds: TimeInterval) { now += seconds }

    func pass(_ seconds: TimeInterval) {
        let end = now + seconds + 1e-9
        while let next = waiting.indices.min(by: { waiting[$0].due < waiting[$1].due }), waiting[next].due <= end {
            let (due, run) = waiting.remove(at: next)
            now = max(now, due)
            run()
        }
        now = end
    }
}

/// Writes down the steps, and scrolls nothing.
final class FakeScrolls: ScrollSending {
    struct Step: Equatable {
        let points: Int
        let axis: Axis
    }

    var isGranted = true
    var isUndecided = false
    private(set) var requests = 0
    private(set) var steps: [Step] = []
    /// Called with each step, once it is written down.
    var onStep: ((Step) -> Void)?

    /// The answer is given in System Settings, later.
    func request() -> Bool {
        requests += 1
        return isGranted
    }

    func scroll(by points: Int, along axis: Axis) {
        let step = Step(points: points, axis: axis)
        steps.append(step)
        onStep?(step)
    }
}

/// Stands in for the choice of the area and the capture.
@MainActor
final class FakeScrolling: ScrollingCapturing {
    var image: CapturedImage?
    var error: Error?
    var whileCapturing: (() async -> Void)?
    private(set) var count = 0
    private(set) var areas: [ChosenArea?] = []

    func capture(from area: ChosenArea?, on display: (id: CGDirectDisplayID, frame: CGRect)) async throws -> (image: CapturedImage, displayID: CGDirectDisplayID)? {
        count += 1
        areas.append(area)
        await whileCapturing?()
        if let error { throw error }
        return image.map { ($0, area?.displayID ?? display.id) }
    }
}

/// A made-up page of stripes, every one of another colour and length, and
/// the frames a screen showing it at some height would give.
struct TestPage {
    let width: Int, height: Int
    /// RGBA8, rows without padding.
    let rgba: [UInt8]

    init(width: Int, height: Int) {
        (self.width, self.height) = (width, height)
        var random = SeededNumbers(7), pixels = [UInt8](repeating: 255, count: width * height * 4)
        var y = 0
        while y < height {
            let rows = Int.random(in: 3...11, using: &random)
            // Words of a line of text, in one colour.
            let color = (0..<3).map { _ in UInt8.random(in: 0...180, using: &random) }
            var x = Int.random(in: 0...20, using: &random)
            while x < width {
                let word = Int.random(in: 8...40, using: &random)
                for row in y..<min(y + rows, height) {
                    for column in x..<min(x + word, width) { for c in 0..<3 { pixels[(row * width + column) * 4 + c] = color[c] } }
                }
                x += word + Int.random(in: 4...30, using: &random)
            }
            y += rows + Int.random(in: 2...5, using: &random)
        }
        rgba = pixels
    }

    /// The rows of the page from `y`, as the screen's stream delivers them.
    func frame(at y: Int, height rows: Int) throws -> CMSampleBuffer {
        let buffer = try TestMedia.pixelBuffer(width: width, height: rows)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRow(buffer)
        for row in 0..<rows {
            for column in 0..<width {
                let from = ((y + row) * width + column) * 4, to = row * stride + column * 4
                (base[to], base[to + 1], base[to + 2], base[to + 3]) = (rgba[from + 2], rgba[from + 1], rgba[from], 255)
            }
        }
        return try TestMedia.frame(buffer, at: .zero)
    }
}

/// The same numbers in every run.
struct SeededNumbers: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// The bytes a picture was made from.
func rawBytes(of image: CGImage) throws -> [UInt8] { [UInt8](try XCTUnwrap(image.dataProvider?.data) as Data) }

/// Waits for what another thread is about to do.
@MainActor
func eventually(_ message: String, file: StaticString = #filePath, line: UInt = #line, _ condition: @MainActor () -> Bool) async {
    for _ in 0..<3000 where !condition() { try? await Task.sleep(for: .milliseconds(1)) }
    XCTAssertTrue(condition(), message, file: file, line: line)
}
