import AppKit
import Music

@MainActor
final class ArrangementRows: ScoreRows {
    private unowned let canvas: ScoreCanvas
    private var row: CGFloat = 18
    let header: CGFloat = 35
    let left: CGFloat = 19
    let margin: CGFloat = 7
    let minBar: CGFloat = 65
    let barOpacity: CGFloat = 0.094
    init(_ canvas: ScoreCanvas) { self.canvas = canvas }

    func divisions(of meter: Meter) -> Int { meter.numerator }
    func opacity(ofDivision i: Int, in meter: Meter) -> CGFloat { 0.045 }
    func fit(_ height: CGFloat, _ studio: Studio) -> CGFloat {
        let count = studio.song.tracks.count
        row = max(14, (height - header - margin) / CGFloat(max(1, count)))
        return header + row * CGFloat(count) + margin
    }
    func start(_ height: CGFloat, _ studio: Studio) -> CGPoint { .zero }

    func drawRows(_ studio: Studio) {
        let v = canvas.visible
        for (i, t) in studio.song.tracks.enumerated() {
            let y = header + Double(i) * row
            if y + row < v.minY || y > v.maxY { continue }
            let opacity = studio.song.audible(t) ? (canvas.state.focus == t.id ? 0.114 : 0.052) : 0.021
            canvas.fill(
                CGRect(x: left, y: y + 1, width: max(0, canvas.bounds.width - left - margin), height: row - 2),
                NSColor.track(t.color).withAlphaComponent(opacity), 3)
        }
    }
    func drawMusic(_ studio: Studio, in dirtyRect: NSRect) {
        let s = studio.song
        let v = canvas.visible
        let pixels = canvas.pixels
        for (i, t) in s.tracks.enumerated() {
            let y = header + Double(i) * row
            if y + row < v.minY || y > v.maxY { continue }
            let color = NSColor.track(t.color)
            let active = s.audible(t)
            if let clip = t.take {
                let span = clip.beats * pixels / Double(max(1, clip.peaks.count))
                for (j, h) in clip.peaks.enumerated() {
                    let x = left + clip.start * pixels + Double(j) * span
                    if x > v.maxX { break }
                    let a = max(1, min(1, CGFloat(h) * 1.8) * row * 0.43)
                    canvas.fill(
                        CGRect(x: x, y: y + row / 2 - a, width: max(1, span), height: a * 2),
                        color.withAlphaComponent(active ? 0.87 : 0.25))
                }
            } else {
                let minKey = t.notes.map(\.pitch).min() ?? 0
                let maxKey = t.notes.map(\.pitch).max() ?? 1
                let vSpan = CGFloat(max(2, maxKey - minKey))
                let height = min(3.2, max(1.7, row * 0.12))
                for n in t.notes {
                    let x = left + n.at * pixels
                    if x > v.maxX || x + n.length * pixels < v.minX { continue }
                    let whereY =
                        y + row * 0.5 + ((CGFloat(maxKey + minKey) / 2 - Double(n.pitch)) / vSpan)
                        * (row - height - 6)
                    let w = max(2, min((s.beats - n.at) * pixels, n.length * pixels) - 1)
                    let opacity = active ? 0.46 + 0.53 * CGFloat(n.velocity) / 120 : 0.2
                    canvas.fill(
                        CGRect(x: x, y: whereY - height / 2, width: w, height: height),
                        color.withAlphaComponent(opacity), min(1.2, height / 2))
                }
            }
        }
    }
    func drawGutter(_ studio: Studio) {
        for (i, t) in studio.song.tracks.enumerated() {
            let y = header + Double(i) * row + row / 2
            canvas.fill(
                CGRect(x: canvas.visible.minX + 7, y: y - 3, width: 6, height: 6), NSColor.track(t.color), 3)
        }
    }

    private func track(at p: CGPoint, _ studio: Studio) -> Track? {
        let i = Int((p.y - header) / row)
        return studio.song.tracks.indices.contains(i) ? studio.song.tracks[i] : nil
    }
    func press(_ event: NSEvent, at p: CGPoint, _ studio: Studio) {
        guard let t = track(at: p, studio) else { return }
        studio.select(t.id)
        if event.clickCount > 1 {
            studio.openEditor(t.id)
        } else if p.x >= canvas.visible.minX + left {
            canvas.scrub(to: p, studio)
        }
    }
    func drag(_ event: NSEvent, to p: CGPoint, _ studio: Studio) {}
    func rightPress(at p: CGPoint, _ studio: Studio) {
        if let t = track(at: p, studio) { studio.inspect(t.id) }
    }
}
