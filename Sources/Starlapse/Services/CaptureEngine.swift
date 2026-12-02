import AVFoundation
import CoreMedia
import Foundation
import os

/// The AVFoundation layer, owned by one serial queue.
///
/// `@unchecked Sendable` is a deliberate choice, not a shortcut. `AVCaptureSession` and
/// `AVCaptureDevice` are queue-confined by design and predate actors; wrapping them in an
/// actor would suspend on every blocking `startRunning()` and buy nothing. Instead every
/// mutation runs on `queue`, which is the discipline AVFoundation itself documents.
final class CaptureEngine: @unchecked Sendable {

    private let captureQueue: CaptureQueue
    private var queue: DispatchQueue { captureQueue.dispatch }
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let logger = Logger.starlapse("capture")

    /// Capture queue only, like every method here. Internal, not private, because the
    /// exposure setters live in `CaptureEngine+Exposure.swift`; nothing else may touch it.
    var device: AVCaptureDevice?
    /// The format the session picked for itself at commit — the one it is known to start on.
    private var sessionFormat: AVCaptureDevice.Format?
    private let quarantine = FormatQuarantine()
    private var receiver: FrameReceiver?
    #if DEBUG
    var stubSky: StubSkySource?
    private var stubTimer: DispatchSourceTimer?
    private var stubFrameIndex = 0
    #endif

    /// Called on the capture queue for every frame. Must consume the buffer synchronously.
    private let onFrame: @Sendable (SensorFrame) -> Void

    /// Which format to ask the sensor for.
    ///
    /// Stacking and watching want opposite things. A stack wants every photon and every
    /// pixel, once a second. Watching wants a few frames a second, for hours, and every
    /// frame gets copied into a ring buffer — at 12 MP that is 48 MB a frame, ~300 MB
    /// resident and 200 MB/s of memcpy for a session meant to run all night.
    enum FormatPreference: Sendable {
        /// Longest possible single exposure, highest resolution that allows it.
        case longExposure
        /// Modest resolution at a usable frame rate, so a ring buffer is affordable.
        case detector
    }

    init(queue: CaptureQueue, onFrame: @escaping @Sendable (SensorFrame) -> Void) {
        self.captureQueue = queue
        self.onFrame = onFrame
    }

    // MARK: - Authorization

    static func requestAuthorization() async -> Bool {
        #if DEBUG
        // The Simulator has no camera to authorise, and the stub sky does not need one.
        if UITestFlags.stubSky { return true }
        #endif
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    // MARK: - Configuration

    func prepare(lens: LensOption, preference: FormatPreference = .longExposure) async throws {
        try await captureQueue.perform { [self] in
            do {
                try configure(lens: lens, preference: preference)
            } catch {
                // A thrown error is the process surviving; only a death should quarantine.
                quarantine.survived()
                throw error
            }
        }
    }

    /// Two steps on purpose, and the split is the whole fix.
    ///
    /// All of this used to happen inside one `beginConfiguration`/`commitConfiguration`
    /// transaction, including the choice of sensor format. That put the one decision that
    /// differs between iPhone models inside the one operation whose refusal cannot be
    /// caught: on an iPhone 17 the commit raised, and an uncaught NSException is the
    /// process dying a fifth of a second after launch. The crash reports named
    /// `-[AVCaptureSession commitConfiguration]` on three devices.
    ///
    /// So the transaction now contains only what every iPhone ever made supports — an
    /// input, an output and a connection — and the format is chosen afterwards, where "no"
    /// from the setter is an error with a next candidate rather than a crash. The session
    /// is not running yet at this point, so a format the graph cannot use is only caught
    /// at `startRunning` — see `startOnQueue()` for that net.
    private func configure(lens: LensOption, preference: FormatPreference) throws {
        #if DEBUG
        if UITestFlags.stubSky { return }
        #endif
        guard let device = AVCaptureDevice.default(lens.deviceType, for: .video, position: .back) else {
            throw CameraError.noCameraAvailable
        }

        let ownsFormat = try buildGraph(around: device, preference: preference)
        self.device = device
        sessionFormat = device.activeFormat
        // Without `.inputPriority` the session manages `activeFormat` itself and would
        // revert anything chosen here. On a device that refuses that preset, the session's
        // own format is the only one there is, and fighting it would just lose.
        if ownsFormat {
            selectFormat(on: device, preference: preference)
        } else {
            logger.error("Session keeps format control; manual format selection skipped")
        }
    }

    /// The parts of a capture session that are the same on every iPhone.
    ///
    /// Returns whether the session handed over control of the sensor format.
    @discardableResult
    private func buildGraph(around device: AVCaptureDevice, preference: FormatPreference) throws -> Bool {
        let input = try AVCaptureDeviceInput(device: device)

        session.beginConfiguration()

        // .inputPriority keeps the session from overriding activeFormat back to something
        // convenient for FaceTime. Without it every exposure setting below gets reverted.
        // Asked rather than assumed: this whole class of crash came from telling the
        // capture session things instead of asking it.
        let ownsFormat = session.canSetSessionPreset(.inputPriority)
        if ownsFormat { session.sessionPreset = .inputPriority }

        for existing in session.inputs { session.removeInput(existing) }
        guard session.canAddInput(input) else {
            Hardware.attempt("commit empty session") { session.commitConfiguration() }
            throw CameraError.configurationFailed("input rejected")
        }
        session.addInput(input)

        if !session.outputs.contains(output) {
            // Never drop: an hour of stacking is a fixed budget of photons, and a skipped
            // frame is light that does not come back.
            output.alwaysDiscardsLateVideoFrames = false
            guard session.canAddOutput(output) else {
                Hardware.attempt("commit session without output") { session.commitConfiguration() }
                throw CameraError.configurationFailed("output rejected")
            }
            session.addOutput(output)
        }

        // Pixel format after the output is attached, and only one the output says it has.
        //
        // `availableVideoPixelFormatTypes` is empty until then, so asking before attaching
        // is asking a question nothing can answer yet — the validation lands at commit
        // instead, which is where these crashes surfaced.
        //
        // Stacking takes the sensor's own 4:2:0 planes and decodes them in Metal: no
        // conversion asked of AVFoundation, and the stack adds linear light. The detector
        // keeps BGRA because its ring buffer and clip writer copy single-plane frames.
        let wanted = preference == .detector ? [kCVPixelFormatType_32BGRA] : FramePixels.stackingPreference
        let offered = output.availableVideoPixelFormatTypes
        if let chosen = wanted.first(where: offered.contains) {
            Hardware.attempt("output \(FormatFacts.fourCC(chosen))") {
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: chosen]
            }
        } else {
            logger.error("Camera offers none of the pixel formats this build decodes; using its native one")
        }

        // Stop and settings first, then the frame: see `CaptureQueue.mailbox`.
        let receiver = FrameReceiver { [captureQueue, onFrame] frame in
            captureQueue.drain()
            onFrame(frame)
        }
        self.receiver = receiver
        output.setSampleBufferDelegate(receiver, queue: queue)

        if let connection = output.connection(with: .video) {
            // Stabilisation warps frames to fight handshake. On a tripod pointed at stars it
            // only fights the star alignment, and it crops the field of view for free.
            if connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = .off
            }
            if connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }

        try Hardware.perform("commit capture session") { session.commitConfiguration() }
        return ownsFormat
    }

    /// How many formats to try before giving up and letting the camera keep its own.
    private static let formatAttempts = 4

    /// Ask for the best format, and take the next one if the hardware says no.
    ///
    /// Returns whether any candidate was accepted. A false here is not fatal: the session
    /// is already running on whatever format the device chose for itself, so the app shows
    /// a live sky instead of a crash, with the manual controls clamped to that format.
    @discardableResult
    private func selectFormat(on device: AVCaptureDevice, preference: FormatPreference) -> Bool {
        let formats = device.formats
        let facts = formats.map(FormatFacts.init)
        let scope = device.deviceType.rawValue
        let blocked = quarantine.blocked(in: scope)
        if !blocked.isEmpty {
            logger.error("Quarantined formats skipped: \(blocked.sorted().joined(separator: ", "), privacy: .public)")
        }
        let ranking = switch preference {
        case .longExposure: FormatChoice.longExposureRanking(from: facts, excluding: blocked)
        case .detector: FormatChoice.detectorRanking(from: facts, excluding: blocked)
        }

        for index in ranking.prefix(Self.formatAttempts) where formats.indices.contains(index) {
            let format = formats[index]
            // Written down before the camera sees it, erased once the session is running
            // on it. See FormatQuarantine: the note only matters if we never get to erase it.
            quarantine.begin(facts[index].key, in: scope)
            do {
                try lockAndDisableAutomatics(device, format: format)
                if session.isRunning { quarantine.survived() }
                logger.info("""
                    Configured \(device.localizedName, privacy: .public): \
                    \(facts[index].key, privacy: .public), \
                    \(facts[index].pixels / 1_000_000)MP, \
                    longest frame \(facts[index].longestFrame, format: .fixed(precision: 2))s, \
                    ISO \(facts[index].isoRange.lowerBound, format: .fixed(precision: 0))–\
                    \(facts[index].isoRange.upperBound, format: .fixed(precision: 0))
                    """)
                return true
            } catch {
                quarantine.survived()
                logger.error("""
                    Format \(facts[index].pixels / 1_000_000)MP refused: \
                    \(error.localizedDescription, privacy: .public)
                    """)
            }
        }

        logger.error("No format accepted; keeping the camera's own")
        return false
    }

    /// Turn off every automatic system. Each of these will happily undo a manual setting
    /// mid-session, which is exactly the complaint that started this project.
    private func lockAndDisableAutomatics(_ device: AVCaptureDevice, format: AVCaptureDevice.Format) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }

        try Hardware.perform("select format") { device.activeFormat = format }

        if device.isSubjectAreaChangeMonitoringEnabled {
            Hardware.attempt("subject-area monitoring") {
                device.isSubjectAreaChangeMonitoringEnabled = false
            }
        }
        if device.automaticallyAdjustsVideoHDREnabled {
            Hardware.attempt("automatic HDR") { device.automaticallyAdjustsVideoHDREnabled = false }
        }
        if device.activeFormat.isVideoHDRSupported {
            Hardware.attempt("HDR") { device.isVideoHDREnabled = false }
        }
        if device.isLowLightBoostSupported {
            Hardware.attempt("low-light boost") {
                device.automaticallyEnablesLowLightBoostWhenAvailable = false
            }
        }

        // 1.0 is not always an available zoom factor. On a device whose minimum is above
        // it — a camera that is itself a crop of a larger sensor — assigning 1.0 raises
        // NSRangeException, and an uncaught NSException is the app closing on launch.
        let zoom = min(max(1.0, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
        Hardware.attempt("zoom \(zoom)") { device.videoZoomFactor = zoom }
    }

    // MARK: - Manual exposure

    func apply(_ settings: CaptureSettings) async throws {
        try await captureQueue.perform { [self] in
            do {
                try applyOnQueue(settings)
            } catch {
                quarantine.survived()
                throw error
            }
        }
    }

    // MARK: - Running

    /// Returns whether the sensor fell back to the session's own format on the way.
    @discardableResult
    func start() async throws -> Bool {
        // The Simulator has no camera. Rather than showing a black rectangle, feed the
        // pipeline a synthesised sky — see StubSkySource. DEBUG only, opt-in by env var,
        // and it goes through exactly the same code path a real frame would.
        #if DEBUG
        if UITestFlags.stubSky {
            startStubSky()
            return false
        }
        #endif

        return try await captureQueue.perform { [self] in
            try startOnQueue()
        }
    }

    func stop() async {
        #if DEBUG
        stubTimer?.cancel()
        stubTimer = nil
        stubSky = nil
        #endif
        await captureQueue.perform { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }
}

// MARK: - Starting

extension CaptureEngine {

    /// Start the session; if it refuses the chosen format, fall back to its own and retry.
    ///
    /// Build 8 moved the format choice out of the commit, but the session was not running
    /// yet, so nothing validated it there either: AVFoundation checks a format against the
    /// graph at `startRunning`, and on an iPhone 17 Pro Max (iOS 27.0) that is where it
    /// raised. Same refusal, one call later, still fatal.
    ///
    /// Returns whether the fallback was taken, so the caller can re-apply exposure limits
    /// for the format the sensor actually ended up on.
    @discardableResult
    private func startOnQueue() throws -> Bool {
        guard !session.isRunning else { return false }
        do {
            try Hardware.perform("start session") { session.startRunning() }
            quarantine.survived()
            return false
        } catch {
            // Refused at start: retrying it next launch would cost a failed start every time.
            quarantine.condemnPending()
            guard let device, let sessionFormat, device.activeFormat != sessionFormat else { throw error }
            logger.error("Session refused the chosen format; falling back to its own")
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            try Hardware.perform("restore session format") { device.activeFormat = sessionFormat }
            try Hardware.perform("start session on its own format") { session.startRunning() }
            return true
        }
    }
}

// The Simulator's stand-in camera. Out of the type body to keep it inside the length limit;
// same file, so it reaches the engine's private state.
extension CaptureEngine {

    #if DEBUG
    fileprivate func startStubSky() {
        let source = StubSkySource()
        if UITestFlags.moon {
            // Moon mode's opening guess, 1/1000 s at the stub's base ISO, until it meters.
            source.moonLight = 55.0 / 1000
        }
        if UITestFlags.day {
            // The night framing in daylight: 1/8 s at the top ISO, a white screen.
            source.dayLight = 0.125 * 12288
        }
        stubSky = source
        stubTimer = DispatchSource.makeTimerSource(queue: captureQueue.dispatch)
        stubTimer?.schedule(deadline: .now(), repeating: 0.35)
        stubTimer?.setEventHandler { [weak self] in
            guard let self, let buffer = source.nextFrame() else { return }
            stubFrameIndex += 1
            onFrame(SensorFrame(
                pixelBuffer: buffer,
                timestamp: Double(stubFrameIndex) * 0.35,
                index: stubFrameIndex
            ))
        }
        stubTimer?.resume()
        logger.info("Stub sky running — Simulator screenshots")
    }
    #endif
}
