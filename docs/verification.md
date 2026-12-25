# Verifying Orbita on the Mac

Tests from 24 December 2026 on an M5 Mac, 32 GiB, macOS 27.2.1, stereo output at 48 kHz. Xcode 26.2, Swift 6.2.3 and Rust 1.93.0. The numbers describe these sessions and the projects indicated. A different track, an external audio interface or another screen may give different results.

## Interaction tests

- Rust tests in release and Swift tests on expression, timing, recovery, formats and exports. The allocation check covers the Rust portion of real-time rendering. Lint checks include Clippy, swift-format, clang-format and ShellCheck.
- Transport and editor checks with pointer and keyboard events in the window. Includes Play during loading, cancellation, project switching, selection on the scene, opening the editor with a double-click, fader, mute, moving notes, undo, redo and entry of Italian text.
- Test capture and vocal tracks with synthetic packets, changing the selection during the count-in, pause, recovery of the original signal, switching from 120 to 94 BPM and reopening. Curve drawing with verification of the adjacent note and of undoing the gesture.
- Windows at 1440 × 900 and 1100 × 700. All panels are closed on opening, including after New, project switching and restore. Three voice commands in two languages went through the detector, the network, the composer and playback in the test window.
- The window tests use a dedicated executable and the same code as the app. The delivery bundle is ad hoc signed and verified with `codesign` and [check_bundle.py](../Scripts/check_bundle.py). The check compares the engine digest and the resources with the build. It looks for private paths, configured credentials and strings from the test and lab code.

I also built a second copy starting only from the sources and resources in the repository, in a folder with spaces in its name. The copy did not include the `.build` cache, `dist`, the `.env.local` file or the web version. The checks of the signature, models, resources and engine linking passed on that build too.

## Real time

In the [Core Audio test](../Sources/StudioLab/Realtime.swift) the source node ran the same playback code as the product. The volume of AVAudioEngine's main mixer was at zero. The system volume stayed unchanged. The test covers one full loop of *Night Drive* and the start of the next. To get 64 channels I replicated the eight parts and attenuated the copies. Each block of 512 samples lasts 10.67 ms.

| Tracks | Blocks | Median | p99 | Maximum | Over the period | Jumps in sample time |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 8 | 1,645 | 0.72 ms | 0.91 ms | 0.95 ms | 0 | 0 |
| 64 | 1,590 | 3.17 ms | 4.09 ms | 4.47 ms | 0 | 0 |

The first series also completed the loop without jumps. What is measured is the time spent in the source and the continuity of the `mSampleTime` field of [AudioTimeStamp](https://developer.apple.com/documentation/coreaudiotypes/audiotimestamp). In a separate test the first output timestamp was 20.85 ms after Play. The acoustic round-trip delay requires a physical measurement.

The offline test decoded 557 regions in 0.318 s and generated 16.27 s of stereo in 0.284 s, including the preparatory loop pass. Serial loading took 1.13 s. In the three runs with concurrent reads, loading time ranged from 0.318 to 0.602 s.

**Under load**, the offline cycle, run on an ordinary thread, exceeded 10.67 ms in 55 blocks out of 1,525 while a build was in progress. In a second measurement it exceeded it in 4, and in the last one in 0. The times also depend on system scheduling. To assess playback I consider the Core Audio-driven test separately. Long sessions with other heavy applications open and different audio devices remain to be verified.

## Scene and edits during playback

I measured forty volume and mute changes on a score of 64 tracks with 2,048 notes each. By reusing unchanged parts, the p95 for validation, audio publication and update of the graphical structure went from 37.63 ms to 0.073 ms. Initial creation takes 20.73 ms. These are CPU times to prepare the state. Presentation and sound generation have their own measurements.

| Offscreen Metal render | Frames | GPU median | GPU p95 |
| --- | ---: | ---: | ---: |
| 2400 × 1180 | 480 | 2.07 ms | 2.93 ms |
| 3024 × 1964 | 300 | 4.62 ms | 5.50 ms |
| 3840 × 2160 | 240 | 6.33 ms | 7.06 ms |
| 1920 × 1080 with 64 tracks | 300 | 2.20 ms | 3.05 ms |

The statistics exclude the first frame. The 64-track test replicates the parts of *Night Drive*. The one with 131,072 notes measures publication on the CPU.

On the external 75 Hz monitor the first version presented about 60 fps with alternating intervals of 13.33 and 26.67 ms. With the display link bound to the window, the central scene reached 74.99 and 74.79 fps in the two visible samples. I also observed a few long pauses in the working views. In one test the mixer dropped to 65.62 average fps, in another the arrangement to 61.90. I did not isolate the cause of every pause. When the window is covered, the GPU completion times describe the work completed without attesting to presentation on the display.

In the test with the window covered, the 64-track mixer completed 60.78 frames/s in the first run. After switching to columns loaded on view, grouping the meter segments and projecting on demand, I measured 74.83 frames/s, with one interval out of 376 longer than one and a half periods. Selecting the last channel scrolls to channel 64. System load varied between the two runs. The Mac session was locked at the final check, so the measurement of actual presentation in the 64-channel configuration is missing.

The picking test compares the projection computed in advance with the one computed only on demand. I sampled 53 × 38 points in 32 frames of each of the three scenes, varying rotation, zoom and pan. Over 193,344 points the selected object always matches. The instances passed to the GPU match too. At 64 tracks, geometry preparation went from a median of 0.081 to 0.038 ms. A pointer check takes a median of 0.0068 ms. This is a single CPU phase of rendering. I also compared the first frame at 1920 × 1080 with 64 tracks before and after the optimization. The two PNGs have the same SHA-256 hash.

## Singing and voice

For the evaluation I used [vocadito by Bittner and colleagues](https://zenodo.org/records/5578807) with [two independent annotations](https://arxiv.org/abs/2110.05580). Forty monophonic excerpts, 29 singers, seven languages. Italian is not present in this set. The script separates people by singer ID. The 22 development excerpts are used to tune the algorithm. I reserved the other 18 for the final test. Audio and annotations stay in the local working folder and are excluded from the bundle and from online services.

For each excerpt I computed the scores against both annotations, then the average per track and finally the average across tracks. [mir_eval](https://mir-eval.readthedocs.io/latest/api/transcription.html) uses a 50 ms tolerance on the onset and 50 cents on pitch. For the note offset the tolerance is the greater of 50 ms and 20% of the duration.

| 18 held-out excerpts | F1 onset and pitch | F1 including offset |
| --- | ---: | ---: |
| Editor notes with the initial method | 0.4471 | 0.2959 |
| Segments from the new detector | 0.7072 | 0.5434 |
| Editor notes, grid disabled | 0.6748 | 0.5210 |
| Agreement between the two human annotations | 0.7066 | 0.5968 |

The editable notes have precision 0.7054 and recall 0.6538. Errors remain mainly on short notes, repeated notes and endings. The human annotations help interpret the variability of segmentation. Perceived quality also requires listening.

- Pitch comparison over 27,684 development windows. The voiced/unvoiced decisions match between the ONNX reference and the native conversion. Maximum deviation on voiced windows of 0.0019 cents.
- Vocal effects on the 22 development excerpts. I measured the produced audio again with [Praat](https://praat.org/manual/Sound__To_Pitch__raw_autocorrelation____.html). The fraction of voiced windows within 50 cents of the expected frequency after transposing by an octave went from 0.8838 to 0.9588 upward and from 0.8915 to 0.9716 downward. This test concerns intonation. It does not measure the naturalness of the voice.
- Request segmentation. Sixteen synthetic commands in Italian and English, without music and with accompaniment at +15, +6 and 0 dB signal-to-noise ratio. The detector isolated all the phrases in the four conditions, without opening during the two music-only controls. The median tail in continuous mode was about 0.58 s. Over 1,780 comparison windows against ONNX, no divergence at the initial threshold. The [transcription comparison](models.md) is a separate test.

The tests did not open the physical microphone or connect an external MIDI keyboard. Room noise, microphone distances, the actual latency of an interface and spontaneous live dictation remain to be verified.

## Delivered files

I reopened the six projects and their MIDI files from the delivery folder. For each project I regenerated the performed MIDI, the voices and the WAV. The check confirms MIDI files identical byte for byte and a maximum deviation of −144.49 dBFS between the in-memory render and the 24-bit PCM. The three short studies have a loudness target of −16 LUFS.

| Track | Integrated loudness | Estimated peak | Stems | Maximum residual against the WAV |
| --- | ---: | ---: | ---: | ---: |
| Night Drive | −16.80 LUFS | −1.68 dBTP | 9 | −142.40 dBFS |
| After Hours | −17.85 LUFS | −4.17 dBTP | 9 | −142.73 dBFS |
| Backlit | −15.07 LUFS | −2.79 dBTP | 10 | −142.42 dBFS |

Six stem summing tests include mute, solo, tail, repeats, delay, reverb, shared dynamics and voices. The independent check summed the 28 32-bit stems and decoded the MP4s. The AAC channels are aligned with the WAV at the beginning and the end, with a measured delay of zero samples. The maximum duration difference between the video and audio streams is 0.542 ms. The three delivered videos are 1080p60. I also verified After Hours at 4K60.

I measured 142 instruments on short and sustained phrases, then 86 tracks with the original mix. At −14 LUFS, 33 tracks got within 0.1 LU with gain alone. With controlled limiting, the internal results all fall within the same tolerance, with a maximum deviation of 0.031 LU and a maximum peak of −1.05 dBTP. A second meter based on pyloudnorm and SciPy read −14.05 LUFS on *Night Drive* and −14.07 LUFS on *Vespers*, both at −1.04 dBTP. These are checks on the test material, without metrological certification.

## Repeating the tests

From the repository, with Xcode and Rust available, the following commands work without credentials or requests to the composition services. The native tests need a macOS graphical session and an audio output. `make verify` uses a temporary copy of the signed resources and a test build with a separate identifier. The driver simulates interactions exclusively in its own window.

```sh
make lint
make verify
.build/release/StudioLab audio
.build/release/StudioLab stems
.build/release/StudioLab realtime
.build/release/StudioLab deliveries
.build/release/StudioLab balance
.build/release/StudioLab library
.build/release/StageLab 2400 1180 480
.build/release/StageLab 3024 1964 300
.build/release/StageLab 3840 2160 240
.build/release/StageLab 1920 1080 300 64
```

To verify window frame rates, `Scripts/check-windows --profile` includes the mixer with 64 tracks. The optional command `Scripts/check-windows --present` brings the verification window to the foreground and requires an unlocked session. It fails if the system does not provide presentation times.

[convert_vad.py](../Scripts/convert_vad.py) and [convert_pitch.py](../Scripts/convert_pitch.py) record versions and digests of the source weights. The bundled models are already converted.

The `cloud` and `expression` tests really do use the online services. The automated tests exclude them. To read about the selection, costs and latency of the tests carried out, see [the model comparisons](models.md).
