import AVFoundation
import LabSupport
import Music

extension Lab {
    static func checkStems() throws {
        let bank = try SoundBank()
        for entry in try ShowcaseSong.all() {
            guard let feature = entry.feature else { continue }
            let count = try checkStems(entry.session(), bank: bank, folder: entry.title + " Stems")
            guard count == feature.stems else { throw StudioError.message("Stem count mismatch") }
        }

        var loud = Sessions.opening
        loud.tracks[1].mute = true
        loud.master = 1
        loud.bpm = 127
        loud.duck = 1
        for i in loud.tracks.indices { loud.tracks[i].level = 1 }
        try checkStems(loud, bank: bank, loops: 2, seamless: false, folder: "Stems-1")

        var dry = Sessions.opening
        for i in dry.tracks.indices {
            dry.tracks[i].solo = (i == 0 || i == 4)
            dry.tracks[i].reverb = 0
            dry.tracks[i].delay = 0
        }
        try checkStems(dry, bank: bank, wet: false, folder: "Stems-2")

        let sung = try ShowcaseSong.all().first { $0.takes > 0 }!
        try checkStems(sung.session(), bank: bank, seamless: false, folder: "Stems-3")
    }

    @discardableResult
    private static func checkStems(
        _ score: Session, bank: SoundBank, loops: Int = 1, seamless: Bool = true, wet: Bool = true,
        folder name: String
    ) throws -> Int {
        let folder = Evidence.folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let clips = try score.prepareClips()
        let start = Date()
        let urls = try Bounce.stems(
            score, bank: bank, clips: clips, loops: loops, seamless: seamless, to: folder)
        let duration = Date().timeIntervalSince(start)
        let reference = try Bounce.render(score, bank: bank, clips: clips, loops: loops, seamless: seamless)
        let length = reference.frames
        guard urls.count == score.tracks.filter({ score.audible($0) }).count + 1 else {
            throw StudioError.message("Stem count mismatch")
        }
        var sumL = [Double](repeating: 0, count: length)
        var sumR = sumL
        var wetPeak = 0.0
        for url in urls {
            let reader = try AVAudioFile(forReading: url)
            guard reader.length == length, reader.processingFormat.sampleRate == Double(Session.rate),
                reader.processingFormat.channelCount == 2,
                let buffer = AVAudioPCMBuffer(
                    pcmFormat: reader.processingFormat, frameCapacity: AVAudioFrameCount(length))
            else { throw StudioError.message("Stem duration or format mismatch") }
            try reader.read(into: buffer)
            let l = buffer.floatChannelData![0]
            let r = buffer.floatChannelData![1]
            var peak = 0.0
            for i in 0..<length {
                sumL[i] += Double(l[i])
                sumR[i] += Double(r[i])
                peak = max(peak, Double(abs(l[i])), Double(abs(r[i])))
            }
            if url == urls.last {
                wetPeak = peak
            } else if peak < 0.00001 {
                throw StudioError.message("An audible track produced a silent stem.")
            }
        }
        var absPeak = 0.0
        var rms = 0.0
        for i in 0..<length {
            let a = Double(reference.left[i]) - sumL[i]
            let b = Double(reference.right[i]) - sumR[i]
            absPeak = max(absPeak, abs(a), abs(b))
            rms += a * a + b * b
        }
        let db = 20 * log10(max(absPeak, 1e-14))
        print(
            name, score.title, urls.count, "files", length, "frames", duration, "seconds",
            "wet peak", wetPeak, "null peak", db, "dBFS, RMS", 10 * log10(max(1e-24, rms / Double(length * 2))))
        guard db < -126, rms.isFinite, wet ? wetPeak > 0.0001 : wetPeak < 0.000003 else {
            throw StudioError.message("The exported stems did not reproduce the mix.")
        }
        guard urls.last?.lastPathComponent.hasSuffix("Shared FX.wav") == true else {
            throw StudioError.message("Missing stereo return.")
        }
        let muted = score.tracks.filter(\.mute).map(\.name)
        guard !urls.contains(where: { url in muted.contains { url.lastPathComponent.contains($0) } }) else {
            throw StudioError.message("A muted track leaked into the export.")
        }
        return urls.count
    }
}
