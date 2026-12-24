import AVFoundation

struct SystemCameras: CameraProviding {
    private let system = SystemDevices(media: .video, types: [.builtInWideAngleCamera, .external])

    var status: AVAuthorizationStatus { system.status }
    func request() async -> Bool { await system.request() }
    func devices() -> [InputDevice] { system.connected }

    func camera(_ deviceID: String?, onLost: @escaping () -> Void) -> CameraFilming {
        SystemDevices.notInTests()
        return CameraSource(deviceID: deviceID, onLost: onLost)
    }
}

/// One camera, from its first picture until it stops. The picture is the
/// window server's affair: no frame passes through this app.
final class CameraSource: DeviceSource, CameraFilming, @unchecked Sendable {
    private let preview: AVCaptureVideoPreviewLayer

    var picture: CALayer { preview }

    init(deviceID: String?, onLost: @escaping () -> Void) {
        preview = AVCaptureVideoPreviewLayer()
        super.init(.video, deviceID: deviceID, onLost: onLost)
        preview.session = session
        preview.videoGravity = .resizeAspectFill
    }

    /// The one macOS prefers: the last one the user chose anywhere.
    override var usualDevice: AVCaptureDevice? { AVCaptureDevice.systemPreferredCamera ?? super.usualDevice }

    override func start() async throws {
        try await super.start()
        await showFirstPicture()
    }

    @MainActor
    private func showFirstPicture() async {
        // As in a mirror, which is how people know themselves.
        if let connection = preview.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        // A camera that runs takes a moment to see, and macOS does not say
        // when it does; the recording would begin with a black circle.
        try? await Task.sleep(for: .milliseconds(500))
    }
}
