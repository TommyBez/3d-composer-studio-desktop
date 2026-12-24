import AVFoundation
import LabSupport
import Music

extension Lab {
    static func publish(_ song: Session, bank: SoundBank) throws -> RenderedAudio {
        guard let entry = try ShowcaseSong.all().first(where: { $0.title == song.title }) else {
            throw StudioError.message("Add \(song.title) to Benchmarks/showcase.json.")
        }
        let destination = Evidence.folder.appendingPathComponent(song.title)
        let project = destination.appendingPathExtension("orbita")
        try Project(song).write(to: project)
        let saved = try Project.read(from: project)
        guard saved == song else { throw StudioError.message("\(song.title) changed after reopening.") }
        try MIDI.encode(saved, performed: true).write(to: destination.appendingPathExtension("mid"))
        var mix = try Bounce.render(saved, bank: bank, clips: saved.prepareClips())
        if let loudness = entry.loudness { _ = try mix.match(loudness, seamless: true) }
        try mix.write(to: destination.appendingPathExtension("wav"))
        return mix
    }

    static func examples() throws {
        let bank = try SoundBank()
        for song in ShowcaseSong.bundled {
            let mix = try publish(song, bank: bank)
            print(
                song.title, song.meter.numerator, "/", song.meter.denominator, song.bpm,
                try Loudness(mix, seamless: true).description)
        }
    }

    static func verifyExamples(at directory: URL) throws {
        let bank = try SoundBank()
        for entry in try ShowcaseSong.all() {
            let title = entry.title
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
                let clips = try song.prepareClips()
                guard clips.count == entry.takes else { throw StudioError.message("Missing voice in \(title).") }
                var rendered = try Bounce.render(song, bank: bank, clips: clips)
                if let loudness = entry.loudness { _ = try rendered.match(loudness, seamless: true) }
                let file = try AVAudioFile(forReading: base.appendingPathExtension("wav"))
                guard file.processingFormat.channelCount == 2,
                    file.processingFormat.sampleRate == Double(Session.rate),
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
