import AppKit
import Music
import StageKit

@main struct StageLab {
    static func main() async {
        if CommandLine.arguments.contains("engine") {
            print(AudioDevice.engineDigest)
            return
        }
        if CommandLine.arguments.contains("editing") {
            do { try measureEditing() } catch {
                print(error)
                exit(1)
            }
            return
        }
        let dir = URL(fileURLWithPath: ".build/evidence", isDirectory: true)
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) } catch {
            print(error.localizedDescription)
            exit(1)
        }
        if CommandLine.arguments.contains("movie") {
            do {
                let tour = CommandLine.arguments.contains("tour")
                let uhd = CommandLine.arguments.contains("uhd")
                let backlit = CommandLine.arguments.contains("backlit")
                let name = tour ? "After Hours" : backlit ? "Backlit" : "Night Drive"
                let score =
                    try (tour || backlit)
                    ? Project.read(from: dir.appendingPathComponent(name + ".orbita")) : Sessions.opening
                var clips = [String: NativeClip]()
                for part in score.tracks {
                    if let take = part.take { clips[part.id] = try NativeClip(take, in: score) }
                }
                let audio = try Bounce.render(score, bank: SoundBank(), clips: clips)
                let file = dir.appendingPathComponent(name + (uhd ? " 4K" : "") + ".mp4")
                let temp = OutputFile.staging(file)
                defer { try? FileManager.default.removeItem(at: temp) }
                var lens = Lens()
                if tour { lens.mode = 3 }
                if backlit { lens.mode = 1 }
                let width = uhd ? 3840 : 1920
                let start = Date()
                try await Movie.render(score: score, audio: audio, lens: lens, to: temp, width: width, fps: 60)
                print(
                    "Rendered", file.lastPathComponent, width, "60 fps", audio.duration, "s in",
                    Date().timeIntervalSince(start), "s")
                try OutputFile.install(temp, to: file)
            } catch {
                print(error)
                exit(1)
            }
            return
        }
        do { try run() } catch {
            print(error)
            exit(1)
        }
    }
    static func run() throws {
        let args = CommandLine.arguments
        let size = args.dropFirst().compactMap(Int.init)
        var s = Sessions.opening
        if args.contains("empty") { s = Session() }
        if args.contains("tour") {
            s = try Project.read(from: URL(fileURLWithPath: ".build/evidence/After Hours.orbita"))
        }
        if args.contains("disco") { s = Starter.all.first(where: { $0.song.bpm == 122 })!.song }
        if args.contains("64") {
            s.tracks = (0..<64)
                .map { i in
                    var t = s.tracks[i % 8]
                    t.id += String(i)
                    return t
                }
        }
        let start = Date()
        let renderer = try Renderer()
        let target = try renderer.texture(width: size.first ?? 1440, height: size.dropFirst().first ?? 740)
        renderer.scene.update(s)
        print(renderer.device.name, target.width, target.height, "build", Date().timeIntervalSince(start))
        let count = size.dropFirst(2).first ?? 6
        var times = [Double]()
        let begin = Date()
        for i in 0..<count {
            try autoreleasepool {
                var lens = Lens()
                if args.contains("ice") { lens.mode = 1 }
                if args.contains("solar") { lens.mode = 2 }
                if args.contains("halo") { lens.mode = 3 }
                if args.contains("matte") { lens.glow = 0 }
                if args.contains("quiet") { lens.rings = false }
                let beat = count <= 10 ? Double(i) * 0.672 : Double(i) * 0.043
                let t = try renderer.render(
                    into: target, beat: beat, time: beat * 60 / s.bpm, lens: lens, wait: true)
                if i > 0 { times.append(t) }
                if i == 0 || count <= 10 {
                    let png = NSBitmapImageRep(cgImage: try renderer.still(target))
                    try png.representation(using: .png, properties: [:])?
                        .write(to: URL(fileURLWithPath: ".build/evidence/stage-\(i).png"))
                }
            }
        }
        if !times.isEmpty {
            times.sort()
            print(
                "\(count) frames, GPU median \(times[times.count/2]) p95 \(times[times.count*95/100]) max \(times.last!) ms, wall",
                Date().timeIntervalSince(begin))
        }
    }
}
