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
                "editing": { _ in try measureEditing() },
                "engine": { _ in print(AudioDevice.engineDigest) },
            ], otherwise: { try still($0) })
    }

    /// Arguments in any order: a starter by name, or `empty`; a light; `matte`; `quiet`;
    /// and up to four numbers for width, height, frames and tracks.
    static func still(_ arguments: [String]) throws {
        let words = Set(arguments.map { $0.lowercased() })
        var score = words.contains("empty") ? Session() : Sessions.opening
        if let starter = Starter.all.first(where: { words.contains($0.name.lowercased()) }) {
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
