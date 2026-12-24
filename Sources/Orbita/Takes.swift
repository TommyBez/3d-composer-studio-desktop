import AppKit
import Music
import UniformTypeIdentifiers

/// Audio to add to the song, as a recording or as the notes it contains.
struct IncomingTake {
    let samples: [Float]
    let mode: CaptureMode
    /// The part that receives the notes if it is still empty. Otherwise they get a track of their own.
    let target: String?
    var offset = 0.0
    var name: String?
    /// Lengthen the loop to fit all of the audio.
    var expand = false
    /// The tempo it was sung at, if it is not the current one.
    var tempo: Double?
}

extension Studio {
    func accept(_ take: IncomingTake) async throws {
        let old = song
        let step = grid
        let follow = followChords
        let epoch = inFlightGeneration
        let job = Task.detached(priority: .userInitiated) {
            try Performance(
                take.samples, in: old, mode: take.mode, selected: take.target, offset: take.offset,
                name: take.name, expand: take.expand, quantize: step, follow: follow, sourceTempo: take.tempo)
        }
        let part = try await withTaskCancellationHandler(
            operation: { try await job.value }, onCancel: { job.cancel() })
        try Task.checkCancellation()
        guard inFlightGeneration == epoch else { throw CancellationError() }
        let result = try part.merged(from: old, into: song)
        try apply(result.song, name: "recording")
        select(result.selected)
        subject = result.selected
        show(take.mode == .vocal ? "Vocal take added" : "Captured \(track?.notes.count ?? 0) notes")
    }
    func importAudio(_ given: URL? = nil, mode: CaptureMode = .vocal) {
        let url: URL
        if let given {
            url = given
        } else {
            let dialog = NSOpenPanel()
            dialog.title = "Choose an audio recording"
            dialog.allowedContentTypes = [.audio]
            if dialog.runModal() != .OK { return }
            guard let file = dialog.url else { return }
            url = file
        }
        let epoch = inFlightGeneration
        importJob?.cancel()
        importJob = Task { [weak self] in
            guard let self else { return }
            self.show("Reading audio…")
            do {
                let pcm = try await Task.detached(priority: .userInitiated) { try AudioInput.read(url) }.value
                guard !Task.isCancelled, self.inFlightGeneration == epoch else { return }
                try await self.accept(
                    IncomingTake(
                        samples: pcm, mode: mode, target: self.selected,
                        name: String(url.deletingPathExtension().lastPathComponent.prefix(100)), expand: true))
            } catch { if !Task.isCancelled { self.fail(error) } }
        }
    }
    func extract(_ t: Track, as mode: CaptureMode) {
        guard let source = t.take else { return }
        let generation = inFlightGeneration
        importJob?.cancel()
        importJob = Task { [weak self] in
            guard let self else { return }
            self.show("Analyzing the original take…")
            do {
                let dry = await Task.detached(priority: .userInitiated) { source.samples }.value
                guard !Task.isCancelled, self.inFlightGeneration == generation,
                    self.song.tracks.first(where: { $0.id == t.id })?.take == source
                else { return }
                try await self.accept(
                    IncomingTake(
                        samples: dry, mode: mode, target: nil, offset: source.start, tempo: source.sourceBPM))
                if let id = self.selected { self.openEditor(id) }
            } catch { if !Task.isCancelled { self.fail(error) } }
        }
    }
}
