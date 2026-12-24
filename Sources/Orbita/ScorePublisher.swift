import Foundation
import Music

/// Gives the audio device each new score, after rendering the vocal clips it needs.
@MainActor @Observable
final class ScorePublisher {
    enum Outcome {
        case ready
        case failed(Error, mustStop: Bool)
    }
    private(set) var preparing = false
    /// Shared with exports, so that they do not render the same clips again.
    @ObservationIgnored let library = ClipLibrary()
    @ObservationIgnored var device: AudioDevice?
    @ObservationIgnored private var latest: Session?
    @ObservationIgnored private var clips: [String: NativeClip] = [:]
    @ObservationIgnored private var rendered: [String: VocalRequest] = [:]
    @ObservationIgnored private var wanted: [String: VocalRequest]?
    @ObservationIgnored private var task: Task<Void, Never>?

    /// `finished` is called at once when no clip has to be rendered.
    func publish(_ song: Session, finished: @escaping (Outcome) -> Void) {
        latest = song
        let requests = song.vocalRequests
        if requests == rendered {
            cancel()
            do {
                try device?.update(song, clips: clips)
                finished(.ready)
            } catch { finished(.failed(error, mustStop: false)) }
            return
        }
        // The running task publishes the latest score with the clips it is already rendering.
        guard wanted != requests else { return }
        task?.cancel()
        wanted = requests
        preparing = true
        task = Task { [weak self, library] in
            do {
                let map = try await library.clips(song)
                guard let self, !Task.isCancelled else { return }
                self.clips = map
                self.rendered = requests
                try self.updateDevice(map)
                self.settle()
                finished(.ready)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.settle()
                // A broken recording must never leave the old project's audio playing.
                let usable = self.clips.filter { requests[$0.key] == self.rendered[$0.key] }
                var mustStop = false
                do { try self.updateDevice(usable) } catch { mustStop = true }
                finished(.failed(error, mustStop: mustStop))
            }
        }
    }
    private func updateDevice(_ clips: [String: NativeClip]) throws {
        if let latest { try device?.update(latest, clips: clips) }
    }
    private func settle() {
        preparing = false
        task = nil
        wanted = nil
    }
    func cancel() {
        task?.cancel()
        settle()
    }
    /// Forgets the clips of the previous project. Its audio stops at once if the new one has recordings to render first.
    func open(_ song: Session) throws {
        cancel()
        rendered = [:]
        clips = [:]
        if song.tracks.contains(where: \.isAudio) { try device?.update(song) }
    }
}
