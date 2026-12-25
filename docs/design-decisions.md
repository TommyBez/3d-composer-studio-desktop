# Choices for Orbita on the Mac

The goal of the demo is to be able to ask for a chord progression, hear it right away, change its timbre while keeping the notes, and sing over it. To preserve that relationship between gesture and sound, I chose a single score shared by the scene, instruments, voice, editor and exports. The [tests on the Mac](verification.md) document what holds up under this choice.

## The score drives the interface

I used AppKit for windows, shortcuts, projection and system panels. SwiftUI composes the controls, while the surfaces that handle the pointer and continuous drawing have a dedicated view. At launch only the transport, the track and the composition field are shown. A click selects the part and a double-click opens the notes. *Esc* closes the panels when there are no operations or selections to cancel.

The [session](../Sources/Music/Score.swift) holds the actual parts, with notes, articulation, tempo, chords, mix and recordings. The scene reuses the identities of the parts, follows audio time and draws different objects for each family. A part's color appears again in the mixer, the piano roll and the scene. Recordings have a profile derived from their samples. The input indicator also shows [real peaks](../Sources/Music/InputMeter.swift) over 32 ms windows.

Composition accepts free-form sentences in Italian and English. The genre starting points are optional. The service produces [structured edits](../Sources/Music/Edits.swift), applied to a copy of the track. Before publishing them, the program validates the whole set and checks for conflicts with changes made while waiting. The operations remain undoable. Prices and performance inform the [technical comparison](models.md). The product has a single composition and dictation configuration. The tools that measure the service are compiled separately.

## Audio and timbres

The reference web version, at commit `b8977d13989dea82012f367dc6b63a4b9882c089`, already offered a catalog and a Rust synthesizer with tests. I brought the instruments into a native Rust library, wrote a [stereo mixer](../Engine/src/mixer.rs) and connected it all to Core Audio with [AVAudioSourceNode](https://developer.apple.com/documentation/avfaudio/avaudiosourcenode). The desktop project builds with the resources it contains. The web version's folder is only needed to regenerate the material imported from that version.

The engine processes 48,000 samples per second per channel. The writing side builds an [immutable score](../Engine/src/bridge.rs), reuses the events of unchanged tracks and retires previous versions after they have been read. The callback uses memory set up in advance. Decoding, saving, inference and voice analysis happen outside the callback. Volume and mute changes don't require rebuilding all the notes or all the graphical objects. [Background on real-time constraints](https://developer.apple.com/videos/play/wwdc2019/510/).

For the acoustic instruments I selected 557 regions from [Meta Open Sound](https://github.com/facebookincubator/Meta-open-sound), [VSCO 2 CE](https://github.com/sgossner/VSCO-2-CE), [VCSL](https://github.com/sgossner/VCSL) and [Big Rusty Drums](https://github.com/sfzinstruments/karoryfer.big-rusty-drums). The [selection](../Scripts/select_samples.py) pins the source versions. The [preparation](../Scripts/make_bank.py) adjusts tuning, envelopes and loop points. The [credits](../Resources/Licenses/Attribution.txt) identify the contributions and licenses.

The 22 FLAC banks are decoded by at most four readers and shared between playback and export. The [sampler](../Engine/src/sampler.rs) picks the region by key, intensity and variant, interpolates and applies tuning corrections. The catalog has 142 instruments, including the synthesized ones. The choice of engine follows the instrument. The musical part controls dynamics, pressure and intonation. The [stereo chain](../Engine/src/effects.rs) includes equalization, saturation, width, rotation, phaser, delay, reverb, compression and limiting.

## Speaking and singing

- **V and ⇧V** turn on voice commands. [Silero VAD 6.3](https://github.com/snakers4/silero-vad/releases/tag/v6.3) delimits phrases on the Mac. Up to 300 ms before the onset are kept to protect initial consonants. Transcription happens online. An ordered queue lets you speak while a previous request is being applied. Noise or music overlapping a phrase may be transmitted along with it.
- **R** records on the Mac. The [count-in](../Sources/Music/CountIn.swift) aligns the packet timestamps of [AVCaptureSession](https://developer.apple.com/documentation/avfoundation/avcapturesession/synchronizationclock) and of the audio output. If a reference is missing, it uses the available latency. *Recording offset* compensates for any fixed discrepancy in the physical chain. The conversion from time to notes uses the project grid. The option to fit notes to the chords is a harmonic choice.
- Melody detection uses [SwiftF0](https://github.com/lars76/swift-f0/tree/9495fd31a532c28aa799fb24b93df77dd8bd7d31) and a [segmentation](../Sources/Music/Phrase.swift) that weighs onsets, duration and pitch excursion. Sung rhythm uses the onsets to articulate the chords. The weights of the two local networks are converted to Core ML. The signal is prepared with Accelerate. Python is used for testing and conversions.
- Light correction uses [period overlap-add](https://praat.org/manual/overlap-add.html). Octave transformations and harmonies combine the melodic profile with analysis by [WORLD](https://github.com/mmorise/World). The [vocal code](../Sources/CStudio/Voice.cpp) shares spectral and aperiodicity analysis across voices and synthesizes the parts separately. The track keeps the original and can return to *Original* mode.

## Scene and deliverables

[MetalKit](https://developer.apple.com/documentation/metalkit/mtkview) manages the surface. The [renderer](../Sources/StageKit/Renderer.swift) uses 3D instances, an intermediate RGBA color with 16-bit floating point per channel, 4× antialiasing and reduced-resolution blur for glows. Nebula, rings and geometry are generated by the [shaders](../Resources/Stage.metal). The development Mac had the SDK but not the command line Metal compiler. The shader code is compiled when the view is initialized, with Metal on the device.

Each window follows its own [display link](https://developer.apple.com/documentation/appkit/nsview/displaylink(target:selector:)) and requests a [frame rate](https://developer.apple.com/documentation/quartzcore/cadisplaylink/preferredframeraterange) tied to the screen. At rest it reduces the number of updates. When the system reports a window as fully covered, the shipped version skips drawing. The frame rate test can also draw behind other windows. For this reason it distinguishes presentation from GPU completion.

For the [deliverable](../Sources/Music/Bounce.swift), the engine prepares the tail of the previous loop pass or lets the reverb decay. *Keep mix* mode preserves the mix. The [meter](../Sources/Music/Loudness.swift) uses the filters and threshold gating of [ITU-R BS.1770-5](https://www.itu.int/dms_pubrec/itu-r/rec/bs/R-REC-BS.1770-5-202311-I%21%21PDF-E.pdf) and estimates true peak with 4× interpolation. If a target level is chosen, the program first tries uniform gain. If the headroom is insufficient, it limits the peaks with a common stereo envelope. To protect dynamics it limits the reduction to 6 dB and the recovery to 1.25 LU above the requested gain. Extreme material may therefore stay below the target.

| Output | Contents |
| --- | --- |
| WAV mix | Stereo PCM, 24-bit, 48 kHz. −1 dBTP ceiling for loudness targets. |
| WAV stems | Stereo, 32-bit floating point, including the shared dynamic gains. Common effects have a separate file. |
| MIDI | Standard file with named tracks, chords and a grid at 960 ticks per quarter note. *MIDI with feel* includes performance timing and intensity variations. |
| Video | Rec.709 [H.264 MP4](../Sources/StageKit/Movie.swift) with 48 kHz stereo AAC audio. 720p, 1080p or 4K at 24, 30 or 60 fps. −2 dBTP ceiling before encoding if a target is set. |

The score accepts 64 tracks, 128 bars and 131,072 notes in total, within 32,768 per part. Tempo is constant, between 30 and 260 BPM. MIDI import supports formats 0 and 1 with metrical division and takes the first tempo and the first time signature. MIDI 1.0 curves on polyphonic channels have limits, because pitch bend and expression act on the whole channel. An audio deliverable covers at most 30 minutes. To keep the complete project, including voices and effects, use the `.orbita` format.
