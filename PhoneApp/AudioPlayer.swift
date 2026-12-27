import AVFAudio
import RemoteKit

/// Plays the sound of the Mac. Each packet lasts about 21 ms.
@MainActor
final class AudioPlayer {
    /// Collected before playback starts, so that uneven arrival does not cause gaps.
    private static let startThreshold = 5
    /// Later packets are dropped, so that the sound does not fall behind the picture.
    private static let limit = 20

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let decoder = AudioDecoder()
    private var queued = 0
    /// Changes on every restart. Completions of discarded packets are recognized by their old value.
    private var generation = 0

    init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: AudioCodec.pcmFormat)
        // Plays along with music on the iPhone, and also when the silent switch is on.
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    func play(_ packet: Data) {
        guard queued < Self.limit, let buffer = decoder?.decode(packet), prepareEngine() else { return }
        queued += 1
        let generation = generation
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async { self?.didPlay(generation) }
        }
        if !node.isPlaying, queued >= Self.startThreshold { node.play() }
    }

    func stop() {
        generation += 1
        node.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Calls and unplugged headphones stop the engine. The next packet starts it again.
    private func prepareEngine() -> Bool {
        if engine.isRunning { return true }
        generation += 1
        node.stop()
        queued = 0
        try? AVAudioSession.sharedInstance().setActive(true)
        do { try engine.start() } catch { return false }
        return true
    }

    private func didPlay(_ generation: Int) {
        guard generation == self.generation else { return }
        queued -= 1
        if queued == 0 { node.pause() }
    }
}
