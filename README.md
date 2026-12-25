# Orbita

A music studio for macOS. Every object in the scene is tied to the score. Select it to hear its part on its own, double-click to open it, and change the notes during playback.

![Night Drive when Orbita opens](docs/Stage.png)

## First session

Open [Orbita.app](dist/Orbita.app) from the `dist` folder and press **Space**. The first track is *Night Drive*. On later launches you return to your last session. Tracks, editor and side controls start closed, even when you reopen a project.

To hear a real voice, open [Backlit](dist/Examples/Backlit.orbita) with **⌘O**. The vocal comes in on the first bar and returns, harmonized, on the fifth. Select *Hook* first, then *Harmony*, and press **S** on each to hear them together. The [original recording](Benchmarks/Fixtures/README.md) is included in the project. You can also [watch the video](dist/Examples/Backlit.mp4).

To build a track from scratch, press **⌘N**, then **⌘K**. Try these three requests in order.

> Create four bars of disco at 122 BPM. Two bars of Dm7, then Fmaj7 and G. Start with syncopated chords on the offbeat.

> Keep every note. Switch the chords to a rotary organ with a subtle phaser.

> Add an electric bass with ghost notes. Leave the first beat of the last bar empty.

**⌘Z** undoes the change. To save a version, use **⌘S**. [After Hours](dist/Examples/After%20Hours.orbita) is an example built with eleven spoken commands and synthetic sung parts. In [Examples](dist/Examples/Examples.md) you'll find six editable projects with WAV and MIDI, three videos and three folders of separate tracks.

## Playing and recording

| Action | Command |
| --- | --- |
| Start, pause, stop and return to the beginning | Space, Space, ⇧Space |
| Select a part, open its notes | Click, double-click |
| Show tracks, editor, track controls | T, E, I |
| Open arrangement, piano roll, mixer | 1, 2, 3 |
| Solo or mute a part | S, M |
| Add an instrument, edit chords and length | ⌘T, ⌘J |
| Open the examples | ⇧⌘O |
| Type, dictate, start continuous voice commands | ⌘K, V, ⇧V |
| Record audio, singing or MIDI | R |
| Hide the controls, open the projection | F, ⇧⌘P |
| Stop the current action or close panels | Esc |
| Export, open the guide | ⌘E, ⌘/ |

**To sing**, use headphones. Press **R**, choose *Sing a melody*, *Sing a rhythm* or *Sing a bass line* and wait for a one-bar count-in. The notes remain editable. *Add last take as audio* recovers the recording as long as you stay in the same project and don't make another one. *Record vocals* keeps the original audio along with the effect settings. To use an existing file, choose *File → Import Audio* or *File → Extract MIDI from Audio*. The best results come from an isolated voice singing one note at a time.

**To export**, *Keep mix* preserves the levels you set. To rebuild the mix in another DAW, import all the stems, including *Shared FX*, aligned to the same start point, with no additional effects and at unity gain. A MIDI file contains musical events. To keep sounds, effects, recordings and curves, save the `.orbita` project as well.

![Note editor and track controls](docs/Piano.png)

## Data and connectivity

The interface is in English. Typed and spoken commands work in Italian and English. **Record**, instruments, MIDI, editor, playback and exports all run on the Mac. *Voice Command* and *Hands-Free Commands* send the detected phrases to the transcription service, including any background sound. To compose, the service receives the request and the musical context, including track names, notes and mix. Audio from *Record* stays local. Turn off command listening before speaking in private. Requests to online services use up credit.

The build in `dist` recognizes `AI_GATEWAY_API_KEY` set in the environment or in the `.env.local` file at the project root. If you move the app, you can enter the key in *Settings* and save it to the Keychain. The key stays outside the app bundle. Automatic restore uses `~/Library/Application Support/Orbita Studio/Last Session.orbita`. To archive a track or a recording, save a named copy.

## Building and verifying

Build for Apple Silicon, targeting macOS 15 or later. Verified on an M5 Mac with macOS 27.2.1, Xcode 26.2, Swift 6.2.3 and Rust 1.93. Building requires a selected Xcode, the command line tools, Cargo and Python 3. The instruments and local models are already in the repository.

```sh
make app
open dist/Orbita.app
```

The ad hoc signature is meant for local use. External distribution requires a Developer ID signature and notarization. `make lint` also uses Clippy, rustfmt, swift-format, clang-format and ShellCheck. `make test` runs the Rust and Swift tests. `make verify` adds graphical and offline audio testing in a macOS session with a display and audio output. `make showcase` regenerates the examples without network access and keeps any previous copies in `dist`.

The linked documents are in Italian.

- [Decisions on interaction, audio and graphics](docs/strumenti.md)
- [Measurements on the Mac, reproducibility and limits](docs/verifica.md)
- [Model selection, cost and latency comparison](docs/modelli.md)
- [Initial study of desktop technologies](docs/ricerca-desktop.md)
- [Credits and licenses](Resources/Licenses/Attribution.txt)
