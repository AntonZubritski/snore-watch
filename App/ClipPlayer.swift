import Combine
import AVFoundation
import SnoreCore

@MainActor
final class ClipPlayer: ObservableObject {
    @Published private(set) var playing: Date?
    @Published var error: String?
    private var player: AVAudioPlayer?
    private var stopTask: Task<Void, Never>?

    func toggle(_ episode: Episode, in night: Night, store: NightStore) {
        if playing == episode.start { stop(); return }
        stop()
        guard let place = night.locate(episode.start) else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            try session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: store.audioURL(place.segment.fileName))
            player.currentTime = place.offset
            player.play()
            self.player = player
            playing = episode.start
            let length = min(episode.duration, 30, place.segment.duration - place.offset)
            stopTask = Task {
                try? await Task.sleep(for: .seconds(length))
                if !Task.isCancelled { stop() }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func stop() {
        stopTask?.cancel()
        guard player != nil else { return }
        player?.stop()
        player = nil
        playing = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
