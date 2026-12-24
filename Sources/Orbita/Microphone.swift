@preconcurrency import AVFoundation
import Foundation
import Music

/// All AVCapture configuration and sample callbacks live on one serial queue.
/// No file writes, speech or network activity on the playback callback.
private final class Receiver: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "studio.orbita.capture", qos: .userInitiated)
    let session = AVCaptureSession()
    let receive: @Sendable ([Float], Double?, Float) -> Void
    private var detector: SpeechActivity?
    let report: @Sendable (String) -> Void
    init(
        receive: @escaping @Sendable ([Float], Double?, Float) -> Void, report: @escaping @Sendable (String) -> Void
    ) {
        self.receive = receive
        self.report = report
    }
    func open(id: String, commands: Bool) {
        queue.async { [self] in
            do {
                guard let device = id.isEmpty ? AVCaptureDevice.default(for: .audio) : AVCaptureDevice(uniqueID: id)
                else {
                    throw StudioError.message("Choose an available microphone in Settings.")
                }
                if commands { detector = try SpeechActivity() }
                let input = try AVCaptureDeviceInput(device: device)
                let output = AVCaptureAudioDataOutput()
                guard session.canAddInput(input) else { throw StudioError.message("Cannot access the microphone.") }
                session.addInput(input)
                guard session.canAddOutput(output) else {
                    throw StudioError.message("Cannot open the audio capture stream.")
                }
                session.addOutput(output)
                output.audioSettings = [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
                    AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                ]
                output.setSampleBufferDelegate(self, queue: queue)
                session.startRunning()
                if !session.isRunning { report("The microphone could not start.") }
            } catch { report(error.localizedDescription) }
        }
    }
    func close() {
        queue.async { [self] in
            for case let o as AVCaptureAudioDataOutput in session.outputs {
                o.setSampleBufferDelegate(nil, queue: nil)
            }
            if session.isRunning { session.stopRunning() }
        }
    }
    func captureOutput(
        _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        guard let format = CMSampleBufferGetFormatDescription(sample),
            let desc = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
            desc.mSampleRate == 48000, desc.mChannelsPerFrame == 1, desc.mBitsPerChannel == 32,
            desc.mFormatFlags & kAudioFormatFlagIsFloat != 0, let data = CMSampleBufferGetDataBuffer(sample)
        else {
            report("The microphone did not supply 48 kHz mono audio. Try another input.")
            return
        }
        let count = CMBlockBufferGetDataLength(data) / 4
        guard count > 0 && count <= 48000 else { return }
        var pcm = [Float](repeating: 0, count: count)
        let result = pcm.withUnsafeMutableBytes { p in
            CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: p.count, destination: p.baseAddress!)
        }
        guard result == noErr else {
            report("Audio input was interrupted.")
            return
        }
        var host: Double?
        if let clock = session.synchronizationClock {
            let time = CMSyncConvertTime(
                CMSampleBufferGetPresentationTimeStamp(sample), from: clock, to: CMClockGetHostTimeClock())
            if time.isNumeric { host = time.seconds }
        }
        if let detector {
            do {
                for packet in try detector.consume(pcm) {
                    receive(packet.samples, nil, packet.probability)
                }
            } catch { report("The local speech detector could not process this input.") }
        } else {
            receive(pcm, host, 0)
        }
    }
}

/// One recoverable local take. Cloud command buffers never go into this slot.
struct DryTake {
    let samples: [Float]
    let bpm: Double
    let selected: String?
}

@MainActor
final class Microphone {
    private weak var studio: Studio?
    private var receiver: Receiver?
    let mode: CaptureMode
    private var ready = false
    private var running = false
    private var samples = [Float]()
    private var gate = SpeechGate()
    private var meter = InputMeter()
    private var phrase = UUID()
    private var countIn: CountIn?
    private var firstPacket = false
    private var recordingTrack: String?
    var countingIn: Bool { mode != .command && firstPacket && !ready }
    private var frameLimit = 0
    private var pipe: AsyncStream<Data>.Continuation?
    private var speech: Task<String, Error>?
    private var check: Task<Void, Never>?
    private var header = SpeechActivity.initialHistory

    init(_ owner: Studio, mode: CaptureMode) {
        studio = owner
        self.mode = mode
    }
    static var inputs: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
        )
        .devices
    }
    func start() {
        guard let studio, !studio.testing else { return }
        studio.captureMode = mode
        studio.monitor.input = InputMeter().peaks
        studio.monitor.recordingSeconds = 0
        studio.monitor.countdown = 0
        studio.transcript = ""
        running = true
        check = Task { [weak self] in
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            guard !Task.isCancelled, let self, self.running, let studio = self.studio else { return }
            guard granted else {
                self.error("Allow microphone access in System Settings › Privacy & Security › Microphone.")
                return
            }
            let capture = Receiver(
                receive: { [weak self] pcm, timestamp, probability in
                    DispatchQueue.main.async { self?.receive(pcm, host: timestamp, probability: probability) }
                }, report: { [weak self] message in Task { @MainActor in self?.error(message) } })
            self.receiver = capture
            capture.open(id: studio.microphoneID, commands: self.mode == .command)
            try? await Task.sleep(for: .seconds(8))
            if self.running && !self.firstPacket && !Task.isCancelled {
                self.error("No audio arrived from the microphone. Check the input in Settings.")
            }
        }
    }
    #if DEBUG || ORBITA_VALIDATION
        /// Reproduce a non-command take without touching any capture hardware.
        /// The lack of hardware timestamps also exercises the frame-count fallback.
        func inspectRecording(_ buffer: [Float]) throws {
            guard mode != .command, let studio, studio.testing else {
                throw StudioError.message("Expected an isolated recording test.")
            }
            if !running {
                running = true
                studio.captureMode = mode
                studio.microphone = self
            }
            receive(buffer)
        }
    #endif
    #if DEBUG
        /// Feed a controlled signal through the same endpoint detector as the mic.
        func simulate(_ fixture: [Float]) async throws {
            guard mode == .command, let studio, studio.testing else {
                throw StudioError.message("Expected an isolated inspection window.")
            }
            running = true
            studio.captureMode = mode
            studio.continuous = true
            studio.microphone = self
            let detector = try SpeechActivity()
            let start = Date()
            for index in stride(from: 0, to: fixture.count, by: 960) {
                guard running else { throw StudioError.message("Listening stopped before the end of the fixture.") }
                let stop = min(index + 960, fixture.count)
                for packet in try detector.consume(Array(fixture[index..<stop])) {
                    receive(packet.samples, probability: packet.probability)
                }
                try await Task.sleep(for: .seconds(max(0, Double(stop) / 48000 - Date().timeIntervalSince(start))))
            }
        }
    #endif
    func error(_ text: String) {
        guard running else { return }
        studio?.endDialogue()
        stop(cancel: true)
        studio?.show(text, error: true)
    }
    private func receive(_ buffer: [Float], host: Double? = nil, probability: Float = 0) {
        guard let studio, running, !buffer.isEmpty else { return }
        if meter.push(buffer) { studio.monitor.input = meter.peaks }
        if !firstPacket {
            firstPacket = true
            if mode != .command {
                let score = studio.song
                recordingTrack = studio.selected
                studio.device?.setLoop(true)
                studio.device?.click(true)
                studio.seek(score.beats - score.meter.bar, countIn: true)
                studio.play()
                countIn = CountIn(
                    score, correctionMS: studio.inputCorrection, fallbackLatency: studio.playback?.latency ?? 0)
                frameLimit = score.frames
                if !studio.playing {
                    error("Start playback before recording.")
                    return
                }
            }
        }
        if mode == .command {
            let packet = gate.process(buffer, probability: probability, continuous: studio.continuous)
            if packet.timedOut {
                stop(cancel: true)
                studio.show("No speech detected. Check the input level.")
                return
            }
            if !packet.data.isEmpty {
                if packet.opening { openStream(packet.data) } else { push(packet.data) }
            }
            if packet.finished {
                if studio.continuous { finishPhrase() } else { stop() }
            }
        } else {
            let skip =
                countIn?.skip(frames: buffer.count, inputHost: host, outputHost: studio.device?.transportStart) ?? 0
            if countIn?.ready == true {
                if !ready {
                    ready = true
                    studio.device?.click(studio.click)
                }
                samples.append(contentsOf: buffer.dropFirst(skip))
                if samples.count >= frameLimit || samples.count >= 28_800_000 {
                    samples.removeLast(max(0, samples.count - min(frameLimit, 28_800_000)))
                    stop()
                }
            }
        }
    }
    private func openStream(_ initial: ArraySlice<Float>) {
        let (source, sink) = AsyncStream<Data>.makeStream()
        pipe = sink
        let token = phrase
        speech = Task { [weak self] in
            try await Gateway.transcribe(source) { [weak self] text in
                Task { @MainActor in
                    guard let self, self.running, self.phrase == token, let studio = self.studio, !studio.composing
                    else { return }
                    studio.transcript = text
                }
            }
        }
        push(initial)
    }
    private func push(_ block: ArraySlice<Float>) {
        let decimated = SpeechActivity.decimate(Array(block), history: &header)
        let words = decimated.map { Int16(($0.clamped(-1, 1) * 32767).rounded()).littleEndian }
        pipe?.yield(words.withUnsafeBytes { Data($0) })
    }
    func update() {
        guard let studio, running else { return }
        if mode != .command { studio.monitor.recordingSeconds = Double(samples.count) / 48000 }
        studio.monitor.countdown = countIn?.beatsLeft ?? 0
    }
    private func finishPhrase() {
        guard let studio else { return }
        let pcm = gate.finish()
        let cloud = speech
        pipe?.finish()
        speech = nil
        pipe = nil
        phrase = UUID()
        header = SpeechActivity.initialHistory
        guard pcm.count >= 4096 else {
            cloud?.cancel()
            if !studio.continuous && !studio.composing && !studio.processingSpeech {
                studio.show("No command detected")
            }
            return
        }
        guard let recognition = cloud else { return }
        studio.enqueue(SpokenRequest(pcm: pcm, recognition: recognition))
    }
    func stop(cancel: Bool = false) {
        guard running, let studio else { return }
        running = false
        check?.cancel()
        receiver?.close()
        receiver = nil
        if mode != .command && firstPacket {
            studio.device?.click(studio.click)
            studio.device?.setLoop(studio.loop)
        }
        studio.microphone = nil
        studio.captureMode = nil
        studio.monitor.input = InputMeter().peaks
        studio.monitor.countdown = 0
        if cancel {
            pipe?.finish()
            speech?.cancel()
            return
        }
        if mode == .command {
            studio.continuous = false
            finishPhrase()
            return
        }
        let pcm = samples
        let mode = self.mode
        guard pcm.count >= 4096 else {
            studio.show("Recording too short.")
            studio.resumeHandsFree()
            return
        }
        let dry = DryTake(samples: pcm, bpm: studio.song.bpm, selected: recordingTrack)
        studio.lastTake = dry
        studio.processingSpeech = true
        studio.speechJob = Task { [weak studio] in
            guard let studio else { return }
            do {
                try await studio.acceptTake(pcm, mode: mode, capture: dry)
                try Task.checkCancellation()
                if mode == .vocal { studio.lastTake = nil }
                studio.processingSpeech = false
                studio.resumeHandsFree()
            } catch {
                if !Task.isCancelled {
                    studio.processingSpeech = false
                    studio.endDialogue()
                    studio.show(error.localizedDescription + " Use Record to recover the audio.", error: true)
                }
            }
        }
    }
}
