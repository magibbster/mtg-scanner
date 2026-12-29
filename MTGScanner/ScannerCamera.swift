import AVFoundation
import CoreImage
import MTGCore
import SwiftUI

/// The live camera. A few times a second it reports the text on the card inside `cardFrame`.
struct ScannerCamera: UIViewRepresentable {
    let cardFrame: CGRect
    let isActive: Bool
    let onLook: (CardPhotoReader.Look) -> Void

    static var isSupported: Bool {
        #if DEBUG
        if CameraFeed.sampleCard != nil { return true }
        #endif
        return CameraFeed.device != nil
    }

    static func requestAccess() async -> Bool {
        #if DEBUG
        if CameraFeed.sampleCard != nil { return true }
        #endif
        return await AVCaptureDevice.requestAccess(for: .video)
    }

    func makeCoordinator() -> CameraFeed { CameraFeed() }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.videoGravity = .resizeAspectFill
        // Connected before the camera is set up, because doing it while the camera starts would make this thread wait.
        view.previewLayer.session = context.coordinator.session
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        let feed = context.coordinator
        feed.onLook = onLook
        view.onLayout = { [cardFrame] size in feed.setLayout(cardFrame: cardFrame, viewSize: size) }
        view.onLayout(view.bounds.size)
        feed.setActive(isActive)
    }

    static func dismantleUIView(_ view: PreviewView, coordinator: CameraFeed) {
        coordinator.setActive(false)
    }

    final class PreviewView: UIView {
        var onLayout: (CGSize) -> Void = { _ in }

        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout(bounds.size)
        }
    }
}

/// Runs the camera and reads its images. Everything slow happens on `queue`: starting, stopping and
/// configuring a camera can take seconds, and on the main thread that would freeze the app.
final class CameraFeed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// Seconds of rest between looks, so that the phone doesn't get hot.
    private static let interval = 0.1

    static var device: AVCaptureDevice? { .default(.builtInWideAngleCamera, for: .video, position: .back) }

    let session = AVCaptureSession()
    /// Set and called on the main thread.
    var onLook: (CardPhotoReader.Look) -> Void = { _ in }
    /// Used on the main thread, to act only on changes.
    private var wasActive = false

    private let queue = DispatchQueue(label: "camera", qos: .userInitiated)
    // Used only on `queue`.
    private var isActive = false
    private var isConfigured = false
    private var cardFrame = CGRect.zero
    private var viewSize = CGSize.zero
    private var lastLook = Date.distantPast

    @MainActor func setActive(_ active: Bool) {
        guard active != wasActive else { return }
        wasActive = active
        queue.async { [self] in
            isActive = active
            #if DEBUG
            if Self.sampleCard != nil { return lookAtSample() }
            #endif
            if active {
                if !isConfigured { configure() }
                if isConfigured && !session.isRunning { session.startRunning() }
            } else if session.isRunning {
                session.stopRunning()
            }
        }
    }

    @MainActor func setLayout(cardFrame: CGRect, viewSize: CGSize) {
        queue.async { [self] in
            let isNew = cardFrame.width != self.cardFrame.width
            self.cardFrame = cardFrame
            self.viewSize = viewSize
            if isNew && isConfigured { setZoom() }
        }
    }

    private func configure() {
        guard let device = Self.device, let input = try? AVCaptureDeviceInput(device: device) else { return }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input), session.canAddOutput(output) else { return }
        session.addInput(input)
        session.addOutput(output)
        // The small print needs all the detail there is.
        for preset in [AVCaptureSession.Preset.hd4K3840x2160, .hd1920x1080] where session.canSetSessionPreset(preset) {
            session.sessionPreset = preset
            break
        }
        // Deliver upright images.
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
            device.unlockForConfiguration()
        }
        isConfigured = true
        setZoom()
    }

    private func setZoom() {
        guard let device = Self.device, viewSize.width > 0, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        // The camera states its field of view along the long side of the image; the card spans the short side.
        let long = Double(device.activeFormat.videoFieldOfView) * .pi / 180
        let short = 2 * atan(tan(long / 2) * 9 / 16) * 180 / .pi
        let zoom = CardPhotoReader.zoom(minimumFocusDistance: Double(device.minimumFocusDistance), fieldOfView: short,
                                        cardShareOfWidth: cardFrame.width / viewSize.width)
        device.videoZoomFactor = min(zoom, device.activeFormat.videoMaxZoomFactor)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard isActive, Date.now.timeIntervalSince(lastLook) >= Self.interval, let pixels = buffer.imageBuffer else { return }
        look(at: CIImage(cvPixelBuffer: pixels))
    }

    private func look(at image: CIImage) {
        guard cardFrame.width > 0, viewSize.width > 0 else { return }
        let region = CardPhotoReader.region(of: cardFrame, inViewOf: viewSize, photoSize: image.extent.size)
        let look = autoreleasepool { CardPhotoReader.read(image, cardRegion: region) }
        lastLook = .now
        DispatchQueue.main.async { [self] in
            if wasActive { onLook(look) }
        }
    }

    #if DEBUG
    /// Address of a card picture to use instead of a camera, for the UI test.
    static let sampleCard = ProcessInfo.processInfo.environment["SAMPLE_CARD"].flatMap(URL.init(string:))
    private lazy var sample: CIImage? = {
        var request = URLRequest(url: Self.sampleCard!)
        request.setValue("MTGScanner/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        var picture: CIImage?
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, _, _ in
            picture = data.flatMap { CIImage(data: $0) }
            done.signal()
        }.resume()
        done.wait()
        return picture
    }()

    private func lookAtSample() {
        guard isActive else { return }
        if let sample, viewSize.width > 0 {
            // Lay the card where the frame is, on a brown table the size of a camera image.
            let table = CIImage(color: CIColor(red: 0.5, green: 0.4, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 2160, height: 3840))
            let region = CardPhotoReader.region(of: cardFrame, inViewOf: viewSize, photoSize: table.extent.size)
            let scale = region.width * 2160 / sample.extent.width
            look(at: sample.transformed(by: CGAffineTransform(scaleX: scale, y: scale)
                .concatenating(CGAffineTransform(translationX: region.minX * 2160, y: (1 - region.maxY) * 3840)))
                .composited(over: table).cropped(to: table.extent))
        }
        queue.asyncAfter(deadline: .now() + Self.interval) { [self] in lookAtSample() }
    }
    #endif
}
