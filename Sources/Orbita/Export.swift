import AppKit
import Music
import StageKit
import UniformTypeIdentifiers

enum Deliverable: String, CaseIterable {
    case wave = "WAV mix"
    case stems = "WAV stems"
    case midi = "MIDI"
    case performed = "MIDI with feel"
    case movie = "Video"
    var ext: String {
        switch self {
        case .wave, .stems: "wav"
        case .midi, .performed: "mid"
        case .movie: "mp4"
        }
    }
    var symbol: String {
        switch self {
        case .wave: "waveform"
        case .stems: "square.stack.3d.up"
        case .midi, .performed: "pianokeys"
        case .movie: "film"
        }
    }
    /// The engine plays it. MIDI only writes the notes.
    var isRendered: Bool { self != .midi && self != .performed }
    /// A film wraps around its loop point even without the option.
    var isAlwaysSeamless: Bool { self == .movie }
    /// In dBTP, for the formats that can be matched to a loudness. AAC overshoots, so a film keeps more room.
    var peakCeiling: Double? {
        switch self {
        case .wave: -1
        case .movie: -2
        case .stems, .midi, .performed: nil
        }
    }
}

/// The one export that can run at a time, and its progress.
@MainActor @Observable
final class ExportJob {
    private(set) var progress: Double?
    private(set) var label = ""
    @ObservationIgnored private var task: Task<Void, Never>?

    func start(_ label: String, _ work: @escaping @MainActor (@escaping @Sendable (Double) -> Void) async -> Void) {
        self.label = label
        progress = 0
        task = Task {
            await work { [weak self] value in
                Task { @MainActor in if self?.progress != nil { self?.progress = value } }
            }
            progress = nil
            task = nil
        }
    }
    func cancel() { task?.cancel() }
}

extension Studio {
    func export(
        _ type: Deliverable, loops: Int, seamless: Bool, width: Int, fps: Int, target: Double?
    ) {
        guard exportJob.progress == nil, let bank else { return }
        let location: URL
        if type == .stems {
            let dialog = NSOpenPanel()
            dialog.title = "Choose a destination for the stems"
            dialog.canChooseFiles = false
            dialog.canChooseDirectories = true
            dialog.canCreateDirectories = true
            dialog.prompt = "Export Stems"
            guard dialog.runModal() == .OK, let url = dialog.url else { return }
            var path = url.appendingPathComponent(OutputFile.title(song.title) + " Stems")
            var n = 1
            while FileManager.default.fileExists(atPath: path.path) {
                n += 1
                path = url.appendingPathComponent(OutputFile.title(song.title) + " Stems \(n)")
            }
            location = path
        } else {
            let dialog = NSSavePanel()
            dialog.title = "Export \(type.rawValue)"
            dialog.nameFieldStringValue = OutputFile.title(song.title) + "." + type.ext
            if let ut = UTType(filenameExtension: type.ext) { dialog.allowedContentTypes = [ut] }
            dialog.canCreateDirectories = true
            guard dialog.runModal() == .OK, let url = dialog.url else { return }
            location = url
        }
        let score = song
        let lens = lens
        exportJob.start("Exporting \(type.rawValue)") { [weak self, library = publisher.library] onProgress in
            do {
                let clips = type.isRendered ? try await library.clips(score) : [:]
                try Task.checkCancellation()
                let job = Task.detached(priority: .userInitiated) { () async throws -> String in
                    try await OutputFile.replacing(location) { temp in
                        var report = ""
                        switch type {
                        case .midi, .performed:
                            try MIDI.encode(score, performed: type == .performed).write(to: temp)
                        case .wave:
                            var mix = try Bounce.render(
                                score, bank: bank, clips: clips, loops: loops, seamless: seamless)
                            onProgress(0.7)
                            let meter: Loudness
                            if let target, let ceiling = type.peakCeiling {
                                meter = try mix.match(target, seamless: seamless, ceiling: ceiling)
                            } else {
                                meter = try Loudness(mix, seamless: seamless)
                            }
                            report = " · " + meter.description
                            onProgress(0.9)
                            try mix.write(to: temp)
                        case .stems:
                            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
                            let stems = try Bounce.stems(
                                score, bank: bank, clips: clips, loops: loops, seamless: seamless, to: temp,
                                progress: onProgress)
                            report = " · \(stems.count) files"
                        case .movie:
                            var audio = try Bounce.render(
                                score, bank: bank, clips: clips, loops: loops, seamless: seamless)
                            if let target, let ceiling = type.peakCeiling {
                                let meter = try audio.match(target, seamless: seamless, ceiling: ceiling)
                                report = " · Pre-AAC " + meter.description
                            }
                            try await Movie.render(
                                score: score, audio: audio, lens: lens, to: temp, width: width, fps: fps,
                                progress: onProgress)
                        }
                        try Task.checkCancellation()
                        return report
                    }
                }
                let report = try await withTaskCancellationHandler(
                    operation: { try await job.value }, onCancel: { job.cancel() })
                self?.show("Exported \(location.lastPathComponent)\(report)")
                NSWorkspace.shared.activateFileViewerSelecting([location])
            } catch {
                if Task.isCancelled { self?.show("Export cancelled") } else { self?.fail(error) }
            }
        }
    }
}
