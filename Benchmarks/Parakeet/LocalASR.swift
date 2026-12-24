import Foundation

@main struct LocalASR {
    static func main() throws {
        let start = Date()
        let asr = try LocalSpeech(folder: URL(fileURLWithPath: ".build/Voice"))
        print("Load", Date().timeIntervalSince(start))
        for i in -1..<17 {
            let data = try Data(contentsOf: URL(fileURLWithPath: ".build/speech/\(max(0,i)).16000"))
            let mono = data.withUnsafeBytes { bytes in bytes.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
            let tic = Date()
            let text = try asr.transcribe(mono)
            print("\(i)\t\(Int((Date().timeIntervalSince(tic)*1000).rounded()))\t\(text)")
        }
    }
}
