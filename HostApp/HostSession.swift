import AppKit
import AVFAudio
import CoreMedia
import IOKit.pwr_mgt
import RemoteKit

/// Serves one connected iPhone: sends the screen and applies its input. Runs on the server queue.
final class HostSession: @unchecked Sendable {
    let deviceName: String
    let channel: MessageChannel

    private let queue: DispatchQueue
    private let injector = InputInjector()
    private var streamer: ScreenStreamer?
    private var isEnded = false

    private var encoder: VideoEncoder?
    private var encodedSize = CGSize.zero
    private var flow = FlowController()
    private var nextFrameID: UInt32 = 0
    private var isEncoding = false
    private var needsKeyframe = true

    private var latestFrame: CVPixelBuffer?
    private var hasNewFrame = false
    /// Extra encodes of a still picture. They remove the blur left by fast motion.
    private var refinementsLeft = 0
    private var lastEncode = Date.distantPast

    /// Exists while the iPhone wants to hear the Mac.
    private var audioEncoder: AudioEncoder?
    private var silentBuffers = 0

    private var timer: DispatchSourceTimer?
    private var displayAwake: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?

    init(channel: MessageChannel, deviceName: String, queue: DispatchQueue) {
        self.channel = channel
        self.deviceName = deviceName
        self.queue = queue
    }

    func start() {
        channel.onControl = { [weak self] data in
            guard let message = try? JSONDecoder().decode(ClientMessage.self, from: data) else { return }
            self?.handle(message)
        }
        channel.send(HostMessage.welcome(macName: NetworkAddresses.computerName(), hosts: NetworkAddresses.all()))

        var assertion = IOPMAssertionID(0)
        IOPMAssertionDeclareUserActivity("iPhone connected" as CFString, kIOPMUserActiveLocal, &assertion)
        displayAwake = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleDisplaySleepDisabled], reason: "iPhone connected"
        )
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.queue.async { self.startCapture() }
        }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer

        startCapture()
    }

    func end() {
        guard !isEnded else { return }
        isEnded = true
        timer?.cancel()
        streamer?.stop()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let displayAwake { ProcessInfo.processInfo.endActivity(displayAwake) }
        injector.reset()
        channel.close()
    }

    private func handle(_ message: ClientMessage) {
        switch message {
        case .hello:
            break
        case .ping:
            channel.send(HostMessage.pong)
        case .frameReceived(let id):
            let before = flow.bitrate
            flow.didReceiveReceipt(id: id, at: ProcessInfo.processInfo.systemUptime)
            if flow.bitrate != before { encoder?.setBitrate(flow.bitrate) }
            encodeIfPossible()
        case .requestKeyframe:
            needsKeyframe = true
            encodeIfPossible()
        case .movePointer(let dx, let dy):
            injector.movePointer(dx: dx, dy: dy)
        case .button(let button, let isDown, let modifiers):
            injector.button(button, isDown: isDown, modifiers: modifiers)
        case .scroll(let dx, let dy):
            injector.scroll(dx: dx, dy: dy)
        case .text(let text):
            guard text.utf8.count <= RemoteProtocol.maxTypedLength else { return }
            injector.type(text)
        case .key(let code, let modifiers):
            injector.press(code, modifiers: modifiers)
        case .placePointer(let x, let y):
            injector.placePointer(x: x, y: y)
        case .paste(let text):
            guard text.utf8.count <= RemoteProtocol.maxClipboardLength else { return }
            Clipboard.write(text)
            injector.paste()
        case .copySelection:
            copySelection()
        case .setAudio(let isOn):
            guard isOn != (audioEncoder != nil) else { return }
            audioEncoder = isOn ? AudioEncoder() : nil
            startCapture()
        }
    }

    // MARK: Clipboard

    /// Without a selection nothing changes, and the iPhone gets what was on the clipboard before.
    private func copySelection() {
        guard !Clipboard.isMacLocked else { return channel.send(HostMessage.clipboard(nil)) }
        let before = NSPasteboard.general.changeCount
        injector.copy()
        sendClipboard(changedSince: before, attemptsLeft: 12)
    }

    private func sendClipboard(changedSince before: Int, attemptsLeft: Int) {
        let hasChanged = NSPasteboard.general.changeCount != before
        // After a change, one more turn gives the app time to finish writing.
        queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, !self.isEnded else { return }
            if hasChanged || attemptsLeft == 0 {
                // The Mac may have been locked in the meantime.
                self.channel.send(HostMessage.clipboard(Clipboard.isMacLocked ? nil : Clipboard.text()))
            } else {
                self.sendClipboard(changedSince: before, attemptsLeft: attemptsLeft - 1)
            }
        }
    }

    // MARK: Sound

    private func sendAudio(_ buffer: AVAudioPCMBuffer) {
        // Half a second of silence flushes the encoder. After that, silence costs no bandwidth.
        silentBuffers = buffer.isSilent ? silentBuffers + 1 : 0
        guard silentBuffers < 25, let audioEncoder else { return }
        for packet in audioEncoder.encode(buffer) { channel.send(audio: packet) }
    }

    // MARK: Capture

    private func startCapture() {
        guard !isEnded else { return }
        streamer?.stop()
        let streamer = ScreenStreamer(queue: queue)
        self.streamer = streamer
        streamer.onFrame = { [weak self] frame in
            guard let self else { return }
            self.latestFrame = frame
            self.hasNewFrame = true
            self.refinementsLeft = 6
            self.encodeIfPossible()
        }
        streamer.onAudio = { [weak self] in self?.sendAudio($0) }
        streamer.onStop = { [weak self] in self?.restartCapture(streamer, issue: nil) }

        // Asking for the screen without permission would open a system dialog on every retry.
        guard CGPreflightScreenCaptureAccess() else {
            return restartCapture(streamer, issue: .screenRecordingPermission)
        }
        let capturesAudio = audioEncoder != nil
        Task { [weak self] in
            let result: Result<CGRect, Error>
            do {
                result = .success(try await streamer.start(capturesAudio: capturesAudio))
            } catch {
                result = .failure(error)
            }
            self?.queue.async { self?.captureDidStart(streamer, result) }
        }
    }

    private func captureDidStart(_ streamer: ScreenStreamer, _ result: Result<CGRect, Error>) {
        guard !isEnded, self.streamer === streamer else { return streamer.stop() }
        switch result {
        case .success(let bounds):
            injector.display = bounds
            channel.send(HostMessage.display(width: bounds.width, height: bounds.height))
            channel.send(HostMessage.issue(AXIsProcessTrusted() ? nil : .accessibilityPermission))
        case .failure:
            restartCapture(streamer, issue: .noDisplay)
        }
    }

    private func restartCapture(_ stopped: ScreenStreamer, issue: HostIssue?) {
        guard !isEnded, streamer === stopped else { return }
        if let issue { channel.send(HostMessage.issue(issue)) }
        queue.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.streamer === stopped else { return }
            self.startCapture()
        }
    }

    // MARK: Encoding

    private func tick() {
        if !hasNewFrame, refinementsLeft > 0, Date().timeIntervalSince(lastEncode) >= 0.1 {
            encodeIfPossible(refining: true)
        }
    }

    private func encodeIfPossible(refining: Bool = false) {
        guard !isEnded, !isEncoding, flow.canSend, let frame = latestFrame,
              hasNewFrame || needsKeyframe || refining
        else { return }

        let size = CGSize(width: CVPixelBufferGetWidth(frame), height: CVPixelBufferGetHeight(frame))
        if encoder == nil || size != encodedSize {
            encoder = try? VideoEncoder(width: Int(size.width), height: Int(size.height), bitrate: flow.bitrate)
            encodedSize = size
            needsKeyframe = true
        }
        guard let encoder else { return }

        if !hasNewFrame { refinementsLeft -= 1 }
        hasNewFrame = false
        isEncoding = true
        lastEncode = Date()
        let pointer = injector.normalizedPointer
        let forceKeyframe = needsKeyframe
        needsKeyframe = false

        encoder.encode(frame, at: CMClockGetTime(CMClockGetHostTimeClock()), forceKeyframe: forceKeyframe) {
            [weak self] output in
            guard let self else { return }
            self.queue.async { self.didEncode(output, pointer: pointer) }
        }
    }

    private func didEncode(_ output: VideoEncoder.Output?, pointer: CGPoint) {
        isEncoding = false
        guard !isEnded else { return }
        guard let output else {
            // A failed encoder cannot recover. Build a new one for the next frame.
            encoder = nil
            return
        }
        nextFrameID &+= 1
        let frame = VideoFrame(
            id: nextFrameID, isKeyframe: output.isKeyframe, pointer: pointer,
            parameterSets: output.parameterSets, data: output.data
        )
        channel.send(frame)
        flow.didSend(id: frame.id, bytes: output.data.count, at: ProcessInfo.processInfo.systemUptime)
        encodeIfPossible()
    }
}
