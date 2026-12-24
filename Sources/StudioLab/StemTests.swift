import AVFoundation
import Music

extension Lab {
    static func checkStems() throws {
        let bank = try SoundBank()
        let song = Sessions.opening
        for variation in 0..<6 {
            var score = song
            let folder = output.appendingPathComponent("Stems-\(variation)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let loops = variation == 1 ? 2 : 1
            let seamless = variation != 1 && variation != 3
            var clips = [String: NativeClip]()
            switch variation {
            case 1:
                score.tracks[1].mute = true
                score.master = 1
                score.bpm = 127
                score.duck = 1
                for i in score.tracks.indices { score.tracks[i].level = 1 }
            case 2:
                for i in score.tracks.indices {
                    score.tracks[i].solo = (i == 0 || i == 4)
                    score.tracks[i].reverb = 0
                    score.tracks[i].delay = 0
                }
            case 3, 4, 5:
                let project = variation == 5 ? "Backlit.orbita" : "After Hours.orbita"
                score = try Project.read(from: output.appendingPathComponent(project))
                for t in score.tracks {
                    if let recording = t.take { clips[t.id] = try NativeClip(recording, in: score) }
                }
            default: break
            }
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
                guard reader.length == length, reader.processingFormat.sampleRate == 48000,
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
                "Stems", variation, score.title, urls.count, "files", length, "frames", duration, "seconds",
                "wet peak", wetPeak, "null peak", db, "dBFS, RMS", 10 * log10(max(1e-24, rms / Double(length * 2))))
            guard db < -126, rms.isFinite, variation == 2 ? wetPeak < 0.000003 : wetPeak > 0.0001 else {
                throw StudioError.message("The exported stems did not reproduce the mix.")
            }
            guard urls.last?.lastPathComponent.hasSuffix("Shared FX.wav") == true else {
                throw StudioError.message("Missing stereo return.")
            }
            if variation == 1 && urls.contains(where: { $0.lastPathComponent.contains("Finger Bass") }) {
                throw StudioError.message("Muted bass leaked into the export.")
            }
        }
    }
}
