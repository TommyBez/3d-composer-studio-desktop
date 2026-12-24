import AVFoundation
import Music

extension Lab {
    /// Round-trip the files just staged for the listener, not the in-memory scores.
    /// No files are modified. A copied vocal take must survive reopening with its FX.
    static func verifyExamples(at directory: URL) throws {
        let bank = try SoundBank()
        let main = ["Night Drive", "After Hours", "Backlit"]
        let titles = main + Sessions.miniatures.map(\.title)
        for title in titles {
            try autoreleasepool {
                let base = directory.appendingPathComponent(title)
                let project = try Project.open(base.appendingPathExtension("orbita"))
                let song = project.project.session
                guard !project.imported, title == song.title else {
                    throw StudioError.message("Expected an editable project named \(title).")
                }
                let midiURL = base.appendingPathExtension("mid")
                let midi = try Project.open(midiURL)
                let parts = song.tracks.filter { !$0.isAudio && !$0.notes.isEmpty }
                let sequence = midi.project.session
                guard midi.imported, abs(sequence.bpm - song.bpm) < 0.01,
                    sequence.meter == song.meter, sequence.tracks.count == parts.count,
                    try MIDI.encode(song, performed: true) == Data(contentsOf: midiURL)
                else {
                    throw StudioError.message("Unexpected MIDI content in \(title).")
                }
                var clips = [String: NativeClip]()
                for part in song.tracks {
                    if let take = part.take { clips[part.id] = try NativeClip(take, in: song) }
                }
                let count = ["After Hours": 1, "Backlit": 2][title] ?? 0
                guard clips.count == count else { throw StudioError.message("Missing voice in \(title).") }
                var rendered = try Bounce.render(song, bank: bank, clips: clips)
                if !main.contains(title) { _ = try rendered.match(-16, seamless: true) }
                let file = try AVAudioFile(forReading: base.appendingPathExtension("wav"))
                guard file.processingFormat.channelCount == 2, file.processingFormat.sampleRate == 48000,
                    file.length == rendered.frames,
                    let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: .init(file.length))
                else { throw StudioError.message("Invalid wave format in \(title).") }
                try file.read(into: pcm)
                guard let stereo = pcm.floatChannelData, pcm.frameLength == rendered.frames else {
                    throw StudioError.message("Truncated mix in \(title).")
                }
                var delta: Float = 0
                for sample in 0..<rendered.frames {
                    let l = rendered.left[sample] - stereo[0][sample]
                    let r = rendered.right[sample] - stereo[1][sample]
                    guard l.isFinite && r.isFinite else { throw StudioError.message("Nonfinite mix.") }
                    delta = max(delta, abs(l), abs(r))
                }
                let db = 20 * log10(max(delta, 1e-14))
                print(
                    title, "tracks", parts.count, "recordings", clips.count, "frames", rendered.frames,
                    "peak difference dBFS", db)
                guard db < -96 else {
                    throw StudioError.message("The reopened \(title) does not match the delivered mix.")
                }
            }
        }
    }
}
