import AppKit
import Music

extension Studio {
    func openEditor(_ id: String) {
        select(id)
        if track?.isAudio == true {
            inspect(id)
            return
        }
        reveal(.piano)
        editorHeight = max(editorHeight, 334)
    }
    func snapTime(_ at: Double, strict: Bool = false) -> Double {
        let q = strict ? quantize : grid
        return q > 0 ? (at / q).rounded() * q : at
    }
    func deleteNotes() {
        guard let t = track, !selectedNotes.isEmpty else { return }
        let ids = selectedNotes
        editTrack(t.id, "delete notes") { $0.notes.removeAll { ids.contains($0.id) } }
        selectedNotes = []
    }
    func selectAllNotes() { selectedNotes = Set(track?.notes.map(\.id) ?? []) }
    func copyNotes() { clipboard = track?.notes.filter { selectedNotes.contains($0.id) } ?? [] }
    func pasteNotes(duplicate: Bool = false) {
        guard let t = track, !t.isAudio else { return }
        let source = duplicate ? t.notes.filter { selectedNotes.contains($0.id) } : clipboard
        guard let begin = source.map(\.at).min(), let end = source.map(\.end).max() else { return }
        let offset =
            duplicate ? ceil((end - begin) / quantize - 0.00001) * quantize : snapTime(monitor.position) - begin
        let inserted = source.filter { $0.at + offset < song.beats && $0.at + offset >= 0 }
            .map { $0.copied(at: $0.at + offset) }
        if inserted.isEmpty {
            show("No room left in the loop.")
            return
        }
        editTrack(t.id, "paste notes") {
            $0.notes += inserted
            $0.notes.sort(by: Note.order)
        }
        selectedNotes = Set(inserted.map(\.id))
    }
    func transform(_ name: String, allIfEmpty: Bool = false, group: String? = nil, _ body: (inout Note) -> Void) {
        guard let t = track, !t.isAudio else { return }
        let ids = selectedNotes
        editTrack(t.id, name, group: group) { part in
            for i in part.notes.indices where ids.contains(part.notes[i].id) || (allIfEmpty && ids.isEmpty) {
                body(&part.notes[i])
            }
            part.notes.sort(by: Note.order)
        }
    }
    func quantizeNotes() {
        let span = song.beats
        transform("quantize", allIfEmpty: true) { n in
            n.at = min(span - quantize, snapTime(n.at, strict: true)).clamped(0, span - 0.001)
        }
    }
    func nudge(_ x: Int = 0, _ y: Int = 0, resize: Bool = false) {
        guard let t = track else { return }
        let span = song.beats
        let step = snap ? quantize : 1 / 96.0
        transform("move notes", group: "nudge \(t.id)") { n in
            if resize {
                n.length = max(step, n.length + Double(x) * step)
            } else {
                n.at = (n.at + Double(x) * step).clamped(0, max(0, span - step))
            }
            n.pitch = (n.pitch + y).clamped(0, 127)
        }
        if y != 0, let n = track?.notes.first(where: { selectedNotes.contains($0.id) }) {
            audition(t.instrument, pitch: n.pitch, velocity: n.velocity, duration: 0.19, samples: t.samples)
        }
    }
    func insert(_ note: Note, on id: String) {
        guard let i = song.index(id), !song.tracks[i].isAudio else { return }
        editTrack(id, "insert note") { t in
            t.notes.append(note)
            t.notes.sort(by: Note.order)
        }
        selectedNotes = [note.id]
        let t = song.tracks[i]
        audition(t.instrument, pitch: note.pitch, velocity: note.velocity, duration: 0.24, samples: t.samples)
    }
}
