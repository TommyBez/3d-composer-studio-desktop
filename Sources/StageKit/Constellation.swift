import Foundation
import Music
import simd

struct CelestialNote {
    var at, duration, offset, velocity, seed: Float
    var drumSize: Float = 0
    var pitch: Int
}
struct Voice {
    var id: String
    var angle: Float
    var color: SIMD3<Float>
    var events: [CelestialNote]
    var family: Family
    var scale: Float
    var maxGate: Float

    enum Family {
        case keys, bass, drums, guitar, strings, bell, wind, percussion, audio
    }
    init(track t: Track, session: Session, position: Int, count: Int) {
        id = t.id
        color = Spectrum.rgb(t.color)
        if t.isAudio {
            family = .audio
        } else {
            switch t.instrument.family {
            case .keyboards: family = .keys
            case .synths: family = t.notes.contains { $0.expression != nil } ? .wind : .keys
            case .basses: family = .bass
            case .kits: family = .drums
            case .percussion: family = .percussion
            case .plucked: family = .guitar
            case .strings: family = .strings
            case .woodwinds, .brass, .voices: family = .wind
            case .mallets: family = .bell
            }
        }
        let degrees: [Float] = [12, -83, 175, -29, 52, 136, 95, -140]
        if count <= degrees.count {
            angle = degrees[position] * .pi / 180
        } else {
            angle = 0.21 + Float(position) / Float(count) * 2 * .pi
        }
        scale = max(0.27, min(1, 8.5 / Float(count)))
        if let take = t.take {
            let time = Float(take.beats) / Float(max(1, take.peaks.count))
            let strideSize = max(1, Int(0.04 / max(0.00005, time)))
            events = stride(from: 0, to: take.peaks.count, by: strideSize)
                .map { i in
                    let h = min(1, pow(take.peaks[i..<min(take.peaks.count, i + strideSize)].max() ?? 0, 0.65))
                    return CelestialNote(
                        at: Float(take.start) + Float(i) * time, duration: time * Float(strideSize),
                        offset: 0, velocity: h, seed: h, pitch: 0)
                }
                .filter { $0.at < Float(session.beats) }
            maxGate = time * Float(strideSize)
            return
        }
        let span = Float(session.framesPerBeat)
        let performed = session.performance(t)
        let pitches = performed.map(\.note.pitch).sorted()
        let center =
            pitches.isEmpty ? 60 : (pitches[pitches.count / 8] + pitches[max(0, pitches.count * 7 / 8 - 1)]) / 2
        let minPitch = pitches.first ?? 60
        let maxPitch = pitches.last ?? 60
        let range = Float(max(17, maxPitch - minPitch))
        var notes = [CelestialNote]()
        var gate: Float = 0
        for e in performed {
            let pitch = e.note.pitch
            let dt = min(14, Float(e.length) / span)
            let offset: Float
            var drumSize: Float = 0
            switch family {
            case .drums:
                switch pitch {
                case ..<35: (offset, drumSize) = (0.174, 0.063)
                case 35, 36: (offset, drumSize) = (-0.105, 0.063)
                case 37...40: (offset, drumSize) = (0, 0.049)
                case 42, 44, 46: (offset, drumSize) = (0.104, 0.032)
                default: (offset, drumSize) = (0.174, 0.032)
                }
            case .percussion: offset = Float(pitch % 3) * 0.045
            case .bass: offset = Float(pitch - center).clamped(-12, 12) * 0.008
            default: offset = (Float(pitch - center) / range).clamped(-0.74, 0.74) * 0.43
            }
            notes.append(
                CelestialNote(
                    at: Float(e.frame) / span, duration: dt, offset: offset, velocity: e.velocity,
                    seed: Float(e.seed & 4095) / 4096, drumSize: drumSize, pitch: pitch))
            gate = max(gate, dt)
        }
        events = notes
        maxGate = gate
    }
}

package struct StageHit: Equatable, Sendable {
    package let track: String
    package let pitch: Int?
    package let bar: Int
}
private struct Pick {
    let angle, spin, distance, near, halfLength, size: Float
    let hit: StageHit
}

package final class Constellation {
    static let maxInstances = 3400
    private static let nearPlane: Float = 0.32
    var voices: [Voice] = []
    private var previous: Session?
    private var prepared: [Voice?] = []
    var length: Float = 1
    var instances = [Instance]()
    private var picks = [Pick]()
    private var projection = SIMD2<Float>(repeating: 1)
    private var origin = SIMD2<Float>.zero
    private var barLength: Float = 4
    var light: Float = 0
    var lastBeat: Float = 0
    var beatUnit: Float = 1
    package init() {}
    package func update(_ score: Session) {
        var next = [Voice]()
        let reuse = previous.flatMap {
            score.hasSameTiming(as: $0) && score.tracks.count == $0.tracks.count ? $0 : nil
        }
        if reuse == nil { prepared = Array(repeating: nil, count: score.tracks.count) }
        for (i, t) in score.tracks.enumerated() {
            if let old = reuse?.tracks[i], !old.playsSameNotes(as: t) || old.take != t.take { prepared[i] = nil }
            if !score.audible(t) || t.level <= 0 { continue }
            var voice = prepared[i] ?? Voice(track: t, session: score, position: i, count: score.tracks.count)
            voice.color = Spectrum.rgb(t.color)
            prepared[i] = voice
            next.append(voice)
        }
        voices = next
        previous = score
        length = Float(score.beats)
        beatUnit = Float(score.meter.beat)
        barLength = Float(score.meter.bar)
    }
    package func hit(x: Double, y: Double) -> StageHit? {
        let point = SIMD2(Float(x), Float(y))
        let radial = simd_length((point - origin) / projection)
        let wide = max(projection.x, projection.y)
        let narrow = min(projection.x, projection.y)
        var nearest = Float.infinity
        var result: StageHit?
        for pick in picks where pick.near < nearest {
            let r = max(0.023, pick.size * 0.84 / pick.near * wide)
            let padding = r / narrow + 0.00001
            let length = 2 * pick.halfLength
            if radial > pick.distance / pick.near + padding
                || radial + padding < pick.distance / (pick.near + length)
            {
                continue
            }
            let count = min(25, max(1, Int(ceil(length / max(0.06, pick.size)))))
            for j in 0..<count {
                let depth = pick.near + length * (Float(j) + 0.5) / Float(count)
                if depth >= nearest { break }
                let angle = pick.angle + pick.spin * log(depth)  // spiral in Stage.metal
                let k = pick.distance / depth
                let px = cos(angle) * k * projection.x + origin.x
                let py = sin(angle) * k * projection.y + origin.y
                if abs(px) > 1.24 || abs(py) > 1.24 { continue }
                let radius = max(0.023, pick.size * 0.84 / depth * wide)
                let dx = point.x - px
                let dy = point.y - py
                if dx * dx + dy * dy < radius * radius {
                    nearest = depth
                    result = pick.hit
                    break
                }
            }
        }
        return result
    }
    func populate(at beat: Float, time: Float, view: SIMD2<Float>?, lens: Lens, focus: String?) {
        instances.removeAll(keepingCapacity: true)
        picks.removeAll(keepingCapacity: true)
        if let view {
            projection = view
            origin = lens.offset
        }
        light = 0
        let b = beat.truncatingRemainder(dividingBy: length)
        lastBeat = b / beatUnit
        let t = time * lens.motion
        let horizon: Float = 22
        let speed = Shader.depthPerBeat
        let maxPerVoice = min(950, Self.maxInstances / max(1, voices.count))
        for voice in voices where !voice.events.isEmpty {
            let selected = focus == voice.id
            let size = voice.scale
            let phase = voice.angle + lens.roll + 0.043 * sin(t * 0.17)
            let spin: Float = (lens.mode == .halo ? 0.26 : 0.219) + 0.127 * sin(t * 0.124 + phase * 2)
            var remaining = maxPerVoice
            var cycle = floor((b - voice.maxGate - 1) / length) * length
            while cycle < b + horizon && remaining > 0 {
                let left = b - cycle - voice.maxGate - 1
                let right = b - cycle + horizon
                var lo = 0
                var hi = voice.events.count
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if voice.events[mid].at < left { lo = mid + 1 } else { hi = mid }
                }
                for i in lo..<voice.events.count {
                    let n = voice.events[i]
                    if n.at >= right || remaining <= 0 { break }
                    let dt = n.at + cycle - b
                    let depth = Shader.strikeDepth + dt * speed
                    if depth + n.duration * speed < 0.46 { continue }
                    let vel = n.velocity
                    let energy = 0.54 + 0.64 * vel
                    let s = size * (0.85 + 0.22 * vel)
                    var w: Float
                    var h: Float
                    var d: Float
                    var curve: Float
                    var surface = Surface.plain
                    var angle = phase + n.offset * size
                    var dist: Float = 1
                    var tilt: Float = 0
                    switch voice.family {
                    case .drums:
                        w = n.drumSize * s
                        h = w
                        d = w
                        curve = w
                        surface = .orb
                        dist = 1.02 - 0.19 * n.offset
                    case .percussion:
                        w = 0.045 * s
                        h = 0.045 * s
                        d = 0.045
                        curve = w
                        surface = .orb
                        dist = 1.035
                    case .bell:
                        w = 0.091 * s
                        h = 0.020 * s
                        d = 0.051
                        curve = h
                        surface = .glass
                        tilt = -0.24
                        dist = 1.015
                    case .bass:
                        w = 0.108 * s
                        h = 0.04 * s
                        d = max(0.046, n.duration * speed * 0.47)
                        curve = h * 0.72
                        dist = 0.99
                        tilt = n.offset * 1.6
                    case .keys:
                        w = 0.039 * s
                        h = 0.054 * s
                        d = max(0.044, n.duration * speed * 0.46)
                        curve = 0.014 * s
                        dist = 0.99 + 0.48 * n.offset
                        tilt = -0.36
                    case .strings:
                        w = 0.032 * s
                        h = 0.017 * s
                        d = max(0.047, n.duration * speed * 0.477)
                        curve = h
                        dist = 0.98 + 0.32 * n.offset
                        surface = .glass
                    case .guitar:
                        w = 0.048 * s
                        h = 0.043 * s
                        d = max(0.061, n.duration * speed * 0.46)
                        curve = 0.016 * s
                        dist = 0.99
                        tilt = 0.62
                    case .wind:
                        w = 0.04 * s
                        h = 0.04 * s
                        d = max(0.061, n.duration * speed * 0.48)
                        curve = w
                        surface = .glass
                        angle -= 0.04
                        dist = 1.015
                    case .audio:
                        w = max(0.008, vel * 0.21) * size
                        h = 0.016 * s
                        d = max(0.01, n.duration * speed * 0.41)
                        curve = 0.009 * s
                    }
                    var near = depth
                    if near < Self.nearPlane {
                        d -= (Self.nearPlane - near) / 2
                        near = Self.nearPlane
                    }
                    if d < 0.005 { continue }
                    let strike: Float = dt <= 0 ? exp(dt * 5) : (dt < 0.18 ? exp(-dt * 38) : 0)
                    let accent = (voice.family == .audio ? 0.62 * vel : 0.95) * strike * energy
                    if strike > 0 { light = max(light, accent) }
                    let focusGain: Float = focus == nil ? 1 : (selected ? 1.24 : 0.73)
                    let gain =
                        energy * focusGain * min(1, (horizon - dt) * 0.43)
                        * min(1, max(0, (near + d * 2 - Self.nearPlane) * 4))
                    if gain < 0.01 { continue }
                    h *= 1 + 0.12 * accent
                    w *= 1 + 0.09 * accent
                    let z = near + d
                    let x = cos(angle) * dist
                    let y = sin(angle) * dist
                    instances.append(
                        Instance(
                            position: SIMD4(x, y, z, spin), radius: SIMD4(w, h, d, min(curve, min(d, min(h, w)))),
                            color: SIMD4(voice.color, gain),
                            detail: SIMD4(Float(surface.rawValue), accent, tilt, n.seed)))
                    remaining -= 1
                    if view != nil && dt < 6 {
                        let hit = StageHit(
                            track: voice.id, pitch: voice.family == .audio ? nil : n.pitch,
                            bar: 1 + Int(n.at / barLength))
                        picks.append(
                            Pick(
                                angle: angle, spin: spin, distance: dist, near: near,
                                halfLength: d, size: w + h, hit: hit))
                    }
                }
                cycle += length
            }
        }
    }
}
