import Foundation

/// What the app may touch outside its own windows. Without arguments it touches nothing of the user's:
/// the window validation runs with these values.
struct AppEnvironment {
    var settings: UserDefaults?
    /// The file with the last session. Nothing is restored or kept without it.
    var recovery: URL?
    var asksBeforeDiscarding = false
    /// Microphone and MIDI sources.
    var usesInputs = false
    var isSilent = true
    var drawsBehindOtherWindows = true

    static var live: Self {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Self(
            settings: .standard, recovery: support.appendingPathComponent("Orbita Studio/Last Session.orbita"),
            asksBeforeDiscarding: true, usesInputs: true, isSilent: false, drawsBehindOtherWindows: false)
    }
}
