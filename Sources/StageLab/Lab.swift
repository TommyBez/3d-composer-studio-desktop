import AppKit
import LabSupport
import Music
import StageKit

@main struct StageLab {
    static func main() async {
        await runLab(
            "StageLab",
            [
                "still": { try still($0) },
                "movie": { try await movie($0) },
                "editing": { _ in try measureEditing() },
                "engine": { _ in print(AudioDevice.engineDigest) },
            ], otherwise: { try still($0) })
    }

    static func movie(_ arguments: [String]) async throws {
        let uhd = arguments.contains("uhd")
        let titles = arguments.filter { $0 != "uhd" }
        let featured = try ShowcaseSong.all().filter { $0.feature != nil }
        guard titles.allSatisfy({ title in featured.contains { $0.title == title } }) else {
            throw StudioError.message("Choose from " + featured.map(\.title).joined(separator: ", ") + ".")
        }
        let bank = try SoundBank()
        for song in featured where titles.isEmpty || titles.contains(song.title) {
            var lens = Lens()
            guard let mode = Lens.Mode.allCases.first(where: { $0.label == song.feature?.light }) else {
                throw StudioError.message("Unknown light for \(song.title).")
            }
            lens.mode = mode
            let score = try song.session()
            let audio = try Bounce.render(score, bank: bank, clips: score.prepareClips())
            let file = Evidence.folder.appendingPathComponent(score.title + (uhd ? " 4K" : "") + ".mp4")
            let width = uhd ? 3840 : 1920
            let start = Date()
            try await OutputFile.replacing(file) { [lens] temp in
                try await Movie.render(score: score, audio: audio, lens: lens, to: temp, width: width, fps: 60)
            }
            print(
                "Rendered", file.lastPathComponent, width, "60 fps", audio.duration, "s in",
                Date().timeIntervalSince(start), "s")
        }
    }

    /// Arguments in any order: a song or starter by name, or `empty`; a light; `matte`; `quiet`;
    /// and up to four numbers for width, height, frames and tracks.
    static func still(_ arguments: [String]) throws {
        let words = Set(arguments.map { $0.lowercased() })
        var score = words.contains("empty") ? Session() : Sessions.opening
        if let song = try ShowcaseSong.all().first(where: { words.contains($0.title.lowercased()) }) {
            score = try song.session()
        } else if let starter = Starter.all.first(where: { words.contains($0.name.lowercased()) }) {
            score = starter.song
        }
        var lens = Lens()
        lens.mode = Lens.Mode.allCases.first { words.contains("\($0)") } ?? .nebula
        if words.contains("matte") { lens.glow = 0 }
        if words.contains("quiet") { lens.rings = false }
        let size = arguments.compactMap(Int.init)
        if let count = size.dropFirst(3).first {
            // Track IDs seed the picture.
            let tracks = score.tracks
            score.tracks = (0..<count)
                .map { i in
                    var track = tracks[i % tracks.count]
                    track.id += String(i)
                    return track
                }
        }

        let start = Date()
        let renderer = try Renderer()
        let target = try renderer.texture(width: size.first ?? 1440, height: size.dropFirst().first ?? 740)
        renderer.scene.update(score)
        print(renderer.device.name, target.width, target.height, "build", Date().timeIntervalSince(start))
        let count = size.dropFirst(2).first ?? 6
        var times = [Double]()
        let begin = Date()
        for i in 0..<count {
            try autoreleasepool {
                let beat = count <= 10 ? Double(i) * 0.672 : Double(i) * 0.043
                let t = try renderer.render(
                    into: target, beat: beat, time: beat * 60 / score.bpm, lens: lens, wait: true)
                if i > 0 { times.append(t) }
                if i == 0 || count <= 10 {
                    let png = NSBitmapImageRep(cgImage: try renderer.still(target))
                    try png.representation(using: .png, properties: [:])?
                        .write(to: Evidence.folder.appendingPathComponent("stage-\(i).png"))
                }
            }
        }
        if !times.isEmpty {
            let timing = Percentiles(times)
            print(
                "\(count) frames, GPU median \(timing[50]) p95 \(timing[95]) max \(timing.max) ms, wall",
                Date().timeIntervalSince(begin))
        }
    }
}
