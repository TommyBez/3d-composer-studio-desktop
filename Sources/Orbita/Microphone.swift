@preconcurrency import AVFoundation
import Foundation
import Music

/// All AVCapture configuration and sample callbacks live on one serial queue.
/// No file writes, speech or network activity on the playback callback.
private final class Receiver: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "studio.orbita.capture", qos: .userInitiated)
    let session = AVCaptureSession()
    let receive: @Sendable (Microphone.Packet) -> Void
    private var detector: SpeechActivity?
    let report: @Sendable (String) -> Void
    init(
        receive: @escaping @Sendable (Microphone.Packet) -> Void, report: @escaping @Sendable (String) -> Void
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
                output.audioSettings = AVAudioFormat.pcmSettings(channels: 1, bits: 32, float: true)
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
            desc.mSampleRate == Double(Session.rate), desc.mChannelsPerFrame == 1, desc.mBitsPerChannel == 32,
            desc.mFormatFlags & kAudioFormatFlagIsFloat != 0, let data = CMSampleBufferGetDataBuffer(sample)
        else {
            report("The microphone did not supply 48 kHz mono audio. Try another input.")
            return
        }
        let count = CMBlockBufferGetDataLength(data) / 4
        guard count > 0 && count <= Session.rate else { return }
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
                for packet in try detector.consume(pcm) { receive(.speech(packet)) }
            } catch { report("The local speech detector could not process this input.") }
        } else {
            receive(.sound(pcm, host: host))
        }
    }
}

/// Opens an input and reports what it hears, in order, until it is closed.
@MainActor
final class Microphone {
    enum Packet: Sendable {
        /// A spoken command, judged by the speech detector.
        case speech(SpeechActivity.Packet)
        /// A take, with the time its first sample reached the input.
        case sound([Float], host: Double?)
    }
    private let receive: (Packet) -> Void
    private let fail: (String) -> Void
    private var receiver: Receiver?
    private var opening: Task<Void, Never>?
    private var open = true
    private var heard = false

    init(
        id: String, commands: Bool, receive: @escaping (Packet) -> Void, fail: @escaping (String) -> Void
    ) {
        self.receive = receive
        self.fail = fail
        opening = Task { [weak self] in
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            guard !Task.isCancelled, let self, self.open else { return }
            guard granted else {
                self.fail("Allow microphone access in System Settings › Privacy & Security › Microphone.")
                return
            }
            let capture = Receiver(
                receive: { [weak self] packet in DispatchQueue.main.async { self?.deliver(packet) } },
                report: { [weak self] message in Task { @MainActor in self?.report(message) } })
            self.receiver = capture
            capture.open(id: id, commands: commands)
            try? await Task.sleep(for: .seconds(8))
            if !self.heard && !Task.isCancelled {
                self.report("No audio arrived from the microphone. Check the input in Settings.")
            }
        }
    }
    static var inputs: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
        )
        .devices
    }
    private func deliver(_ packet: Packet) {
        guard open else { return }
        heard = true
        receive(packet)
    }
    private func report(_ message: String) { if open { fail(message) } }
    func close() {
        open = false
        opening?.cancel()
        receiver?.close()
        receiver = nil
    }
}
