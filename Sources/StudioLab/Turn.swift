import Music

/// The wording is in Benchmarks/rehearsal.json, in the same order. Recorded results refer to turns by position.
struct Turn: Sendable {
    enum Change { case adds, edits, none }

    struct Take: Sendable {
        let mode: CaptureMode
        let pitches: [Int]
        let steps: [Double]
    }

    struct Attempt {
        let old: Session
        let edit: ScoreEdit
        let changes: [String]
        let track: Track
        var notes: [Note] { track.notes }
        var syncopated: Int { notes.filter { abs($0.at.rounded() - $0.at) > 0.12 }.count }
        var bars: [[Note]] { (0..<4).map { b in notes.filter { Int($0.at / 4) == b } } }
    }

    struct Requirement: Sendable {
        let missing: String
        let meets: @Sendable (Attempt) -> Bool
    }

    let change: Change
    var sings: Take?
    let accepts: @Sendable (_ score: Session, _ before: Session) -> Bool
    var strict: Requirement?

    static func keepsHarmony(_ score: Session) -> Bool {
        score.bpm == 122 && score.chords == ["Dm7", "Dm7", "Fmaj7", "G"]
    }

    /// A pass cannot measure musical taste.
    func failure(_ changes: [String], _ old: Session, _ focus: String?) -> String? {
        guard let edit = try? ScoreEdit(changes, in: old, selected: focus) else { return "invalid transaction" }
        let new = edit.session
        guard edit.actions == (sings.map { [Action.record($0.mode)] } ?? []) else { return "capture or transport" }
        let edited = change == .edits ? focus : nil
        guard new.tracks.count == old.tracks.count + (change == .adds ? 1 : 0),
            zip(new.tracks, old.tracks).allSatisfy({ $0.id == $1.id && ($0.id == edited || $0 == $1) }),
            Self.keepsHarmony(new), new.meter == old.meter,
            new.master == old.master, new.duck == old.duck, new.swing == old.swing, new.humanize == old.humanize
        else { return "harmony, tempo, or unrelated track" }
        guard let track = new.tracks.last else { return "no tracks" }
        guard let strict else { return nil }
        return strict.meets(Attempt(old: old, edit: edit, changes: changes, track: track)) ? nil : strict.missing
    }

    static let all = [
        Turn(
            change: .adds,
            accepts: { score, _ in
                keepsHarmony(score) && score.tracks.count == 1 && !score.tracks[0].notes.isEmpty
            },
            strict: Requirement(missing: "synth voicing or syncopation") { answer in
                let chordTones: [Set<Int>] = [[2, 5, 9, 0], [2, 5, 9, 0], [5, 9, 0, 4], [7, 11, 2]]
                return answer.track.instrument.family == .synths && answer.syncopated >= 4
                    && zip(answer.bars, chordTones)
                        .allSatisfy { events, chord in
                            chord.isSubset(of: events.map { $0.pitch % 12 })
                                && Dictionary(grouping: events, by: \.at).values.contains { $0.count >= 3 }
                        }
            }),
        Turn(
            change: .edits,
            accepts: { score, before in
                score.tracks[0].notes == before.tracks[0].notes && score.tracks[0].rotary > 0
                    && score.tracks[0].phaser > 0
            },
            strict: Requirement(missing: "organ, effects, or note preservation") { answer in
                ["organ", "gospel"].contains(answer.track.sound) && answer.track.rotary > 0
                    && answer.track.phaser > 0 && answer.notes == answer.old.tracks.first?.notes
            }),
        Turn(
            change: .adds,
            accepts: { score, _ in score.tracks.last?.instrument.family == .basses },
            strict: Requirement(missing: "electric bass, chord roots, or syncopation") { answer in
                ["electric", "pick", "slap", "fretless"].contains(answer.track.sound) && answer.syncopated >= 4
                    && zip(answer.bars, [2, 2, 5, 7])
                        .allSatisfy { events, root in events.contains { $0.pitch % 12 == root } }
            }),
        Turn(
            change: .edits,
            accepts: { score, before in
                score.tracks[0] == before.tracks[0] && score.tracks[1] != before.tracks[1]
            },
            strict: Requirement(missing: "bass slide or ghost notes") { answer in
                answer.track.sound == answer.old.tracks.last?.sound
                    && answer.notes.contains { $0.velocity <= 50 && $0.length <= 0.51 }
                    && answer.notes.contains { $0.expression?.contains { abs($0.cents) >= 40 } == true }
            }),
        Turn(
            change: .adds,
            sings: Take(
                mode: .rhythm, pitches: Array(repeating: 57, count: 22),
                steps: [
                    0, 0.75, 1.5, 2.25, 3, 3.75, 4.5, 5.25, 6, 6.75, 7.5, 8, 8.75, 9.5, 10.25, 11, 11.75, 12.5,
                    13.25, 14.5, 15, 15.5,
                ]),
            accepts: { score, _ in
                score.tracks.last?.sound == "house" && (score.tracks.last?.notes.count ?? 0) >= 50
            },
            strict: Requirement(missing: "house piano arming") { answer in
                answer.track.sound == "house" && answer.notes.isEmpty && answer.edit.subject == answer.track.id
            }),
        Turn(
            change: .adds,
            accepts: { score, before in
                score.tracks.count == before.tracks.count + 1 && (score.tracks.last?.notes.count ?? 0) >= 8
            },
            strict: Requirement(missing: "upper-register arpeggio") { answer in
                let notes = answer.notes
                return notes.count >= 8 && Set(notes.map(\.pitch)).count >= 4 && Set(notes.map(\.at)).count >= 8
                    && notes.filter { $0.pitch >= 67 }.count >= notes.count / 2
            }),
        Turn(
            change: .adds,
            accepts: { score, _ in score.tracks.last?.sound == "tamb" },
            strict: Requirement(missing: "offbeat tambourine accents") { answer in
                let strong = answer.notes.filter { abs($0.at.rounded() - $0.at) > 0.38 }.map(\.velocity)
                let weak = answer.notes.filter { abs($0.at.rounded() - $0.at) < 0.12 }.map(\.velocity)
                return answer.track.sound == "tamb" && strong.count >= 4
                    && (weak.isEmpty || strong.reduce(0, +) * weak.count > weak.reduce(0, +) * strong.count)
            }),
        Turn(
            change: .none,
            sings: Take(
                mode: .melody,
                pitches: [69, 72, 74, 72, 69, 65, 67, 69, 67, 65, 64, 69, 67, 62, 64, 65, 67],
                steps: [
                    0.25, 1.25, 1.5, 2.5, 3.25, 4.25, 5, 6.25, 7.5, 8.5, 9.25, 9.75, 11.25, 12.5, 13.25, 14.25,
                    15.5,
                ]),
            accepts: { score, _ in score.tracks.last?.notes.first?.expression != nil }),
        Turn(
            change: .adds,
            accepts: { score, _ in score.tracks.last?.instrument.isKit == true },
            strict: Requirement(missing: "acoustic disco pulse or turnaround") { answer in
                let notes = answer.notes
                func pattern(_ range: Range<Double>) -> [Int] {
                    notes.filter { range.contains($0.at) }
                        .map { Int($0.at.truncatingRemainder(dividingBy: 4) * 16) * 128 + $0.pitch }
                }
                let ending = pattern(14..<16)
                return ["live", "rock", "jazz"].contains(answer.track.sound)
                    && notes.filter { $0.pitch == 36 && abs($0.at - $0.at.rounded()) < 0.08 }.count >= 12
                    && notes.contains { $0.pitch == 38 || $0.pitch == 39 }
                    && notes.contains { $0.pitch == 42 || $0.pitch == 46 }
                    && !ending.isEmpty && ending != pattern(10..<12)
            }),
        Turn(
            change: .none,
            sings: Take(
                mode: .vocal, pitches: [53, 57, 60, 62, 60, 57, 55, 53, 52, 55, 57, 59],
                steps: [0, 1.5, 2, 3.25, 4.5, 6.25, 7.25, 8, 9.5, 11, 12.25, 14.5]),
            accepts: { score, _ in score.tracks.last?.isAudio == true }),
        Turn(
            change: .edits,
            accepts: { score, _ in score.tracks.last?.take?.style == .bright },
            strict: Requirement(missing: "vocal timbre or reverb") { answer in
                answer.track.take?.style == .bright && answer.track.reverb > 0 && answer.track.reverb <= 0.45
                    && answer.changes.contains { $0.hasPrefix("reverb ") }
            }),
    ]
}
