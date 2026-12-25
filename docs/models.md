# Model selection

Measurements from 24 December 2026 on the M5 development Mac, with a Vercel AI Gateway account. Prices in USD. The network measurements apply to these requests, with that load and that network path.

## The choice for Orbita

**Sonnet 5.6 via Messages for the score and Gemini Transcribe Live 1 for dictation.** The local signal analysis models are [Silero VAD](https://github.com/snakers4/silero-vad/releases/tag/v6.3) and [SwiftF0](https://github.com/lars76/swift-f0). The voice of a performance, the instruments, synthesis and mixing stay on the Mac. For the comparison with singers' recordings, see the [audio verification](verification.md).

## What the model must be able to do

A command such as “keep the notes, change the organ sound, add the Leslie and leave the bass as it is” requires a selective change. The composer produces symbolic operations. The local engine reads the score, keeps time and renders each instrument. This makes it possible to change single notes, undo a request, preserve the original voice, play over MIDI and export separate tracks. A generator of finished stereo songs would offer a different kind of control.

I split the tasks according to the signal and the result required.

1. Silero VAD detects the presence of speech on the Mac. A streaming connection to Gemini Transcribe Live 1 opens when the command begins. The audio packets may include a short stretch preceding the phrase and ambient sound.
2. A language model on Gateway reads the request and the textual project. The system provides a vocabulary of instruments and actions, without imposing a style. A JSON response is validated in full before publication. Names and requests stay in the user message. The ordered musical context can benefit from caching. The app avoids sending project files, paths, keys or voice samples to the composer.
3. Singing recorded with the dedicated recording commands is analyzed on the Mac. Pitch, onsets, curves and vocal transformations go through the local engine. If you sing **while dictating a cloud command**, that portion of audio is also transcribed. To keep it on the Mac, use **Record** (R). The original audio files and the Parakeet weights stay out of composition requests.

Integration references · [Gateway APIs](https://vercel.com/docs/ai-gateway/sdks-and-apis), [transcription](https://vercel.com/docs/ai-gateway/modalities/speech-to-text), [pricing](https://vercel.com/docs/ai-gateway/pricing), [caching](https://vercel.com/docs/ai-gateway/models-and-providers/automatic-caching).

## Composition with AI Gateway

At the time of the test the [catalog](https://ai-gateway.vercel.sh/v1/models) listed 575 models. Of these, 334 were language models, 34 were dedicated to transcription and 15 were real-time. Among the language models, 46 declared structured output and a release date from 1 November onward. To compare products of the same generation I used `released`. I sampled several price and speed tiers and included Helium, the leading candidates and some very cheap models. [Excerpt of the catalog, tags, options and prices](../Benchmarks/results/catalog.json).

The comparison used the [frozen prompt](../Benchmarks/Composer-benchmark.txt), the instrument catalog and the [same test bench](../Benchmarks/compose.mjs). Same JSON schema and the lowest reasoning effort exposed by each candidate. One request at a time with rotating provider order, a single run for each model–request pair. Limit of 1,536 tokens for short operations and 4,096 for long passages. The app version later received refinements to the [prompt](../Resources/Composer.txt), a limit of 16,384 tokens, caching and additional checks.

The [Swift validator](../Sources/StudioLab/BenchmarkCase.swift) replays the responses in the same interpreter as the app. The ten basic cases include timbre, harmony, mix, recording, a comment with no actions, drums, editing one bar, composing in 3/4, arpeggio and voice. The four additional ones check a 7/8 with pizzicato double bass and transposition, two flams, a piano–cello duet and a constrained groove. The checks measure verifiable musical requirements and cover only part of the nuances requested. The organ case is close to an example in the prompt. A bowed instrument in place of the explicit pizzicato is an error. A passed check is not equivalent to an artistic preference.

| Model | Basic | Median | Hard | Median | Spend for the cases run |
|---|---:|---:|---:|---:|---:|
| [Claude Sonnet 5.6](https://vercel.com/ai-gateway/models/anthropic/claude-sonnet-5.6) | 10/10 | 1.352 s | 4/4 | 8.419 s | $0.188136 |
| [Gemini Helium](https://vercel.com/ai-gateway/models/google/gemini-helium) | 10/10 | 1.508 s | 2/4 | 4.613 s | $0.098934 |
| [GPT-6.2 Sol](https://vercel.com/ai-gateway/models/openai/gpt-6.2-sol) | 10/10 | 1.413 s | 3/4 | 6.709 s | $0.050077 |
| [Muse Glimmer 1.5](https://vercel.com/ai-gateway/models/meta/muse-glimmer-1.5) | 10/10 | 4.111 s | — | — | $0.007955 |
| [Qwen4 Max](https://vercel.com/ai-gateway/models/alibaba/qwen4-max) | 8/10 | 2.120 s | — | — | $0.018808 |
| [DeepSeek V4.1 Flash Ultrafast](https://vercel.com/ai-gateway/models/deepseek/deepseek-v4.1-flash-1214-ultrafast) | 7/10 | 0.587 s | — | — | $0.007307 |
| [Mistral 5 Flash](https://vercel.com/ai-gateway/models/mistral/mistral-5-flash) | 6/10 | 2.937 s | — | — | $0.007408 |
| [Claude Opus 5.6](https://vercel.com/ai-gateway/models/anthropic/claude-opus-5.6) | — | — | 4/4 | 13.153 s | $0.163096 |
| [GPT-6.3 Astra](https://vercel.com/ai-gateway/models/openai/gpt-6.3-astra) | — | — | 4/4 | 17.936 s | $0.148030 |
| [Gemini 4 Neon](https://vercel.com/ai-gateway/models/google/gemini-4-neon) | — | — | 3/4 | 32.494 s | $0.196482 |

The cost is the sum over the tests actually run. A dash indicates a group that was not run. Neon hit the response limit in one case. Over 94 calls, the sum of the recorded costs is about $0.886. The raw files report outcome, actual model, time to the full response, tokens and operations for [70 basic tests](../Benchmarks/results/compose-79f2e7eeed91.jsonl) and [24 advanced ones](../Benchmarks/results/challenge-79f2e7eeed91.jsonl).

I chose Sonnet 5.6 for its handling of constraints on existing material and for writing multiple parts. In the first comparison it passed all 14 checks. It also required 90% more spend than Helium, with the largest latency gap in the complex passages. The base input and output prices per million tokens were respectively $2 and $10 for Sonnet, $1.50 and $7.50 for Helium. Sol kept spend well contained on single cases. The final choice also takes into account the sequence of edits, so I measured the effect of caching. There is only one composer. The app shows no comparison tools, receipts or technical command history.

### The first consecutive tests with the Swift client

I also ran [18 native calls](../Benchmarks/results/gateway-swift.csv) in three series, with the same requests to change tempo and volume, mute the flute and use an organ on Night Drive. The [test](../Sources/StudioLab/GatewayTests.swift) also verifies that the notes don't change. The second series repeats the first and may find the cache already warm. It should be kept distinct from the comparison on new cases.

With events ordered at the beginning and variable controls at the end, Sonnet reused 8,420 tokens on each of the last two requests. The total for the three edits was $0.02941 (1.363 / 0.766 / 1.520 s). Helium reported zero cached tokens in this series, for $0.04675 (1.293 / 1.343 / 1.398 s). Availability, TTL, rates and reuse depend on the provider and on the change. This single outcome does not predict future spend.

## Voice commands

[Gemini Transcribe Live 1](https://vercel.com/ai-gateway/models/google/gemini-transcribe-live-1) is independent of Helium. The duration-based rate from the catalog was $0.0001067 per second, about $0.0064 per minute of audio sent. It is an estimate from the price list. The transcription responses in this test did not provide a final cost.

The [test generator](../Benchmarks/speech.mjs) uses 8 English and 8 Italian phrases produced on the Mac with the system voices. The last eight contain a synthetic accompaniment. A seventeenth file contains only music. For the cloud I subtracted the nominal audio duration from the total time to the final text. The connection opens at the start and the packets follow speech time. The local measurement runs from the availability of the whole segment to the text. Speech duration, pause detection and the composer are excluded. The medians below include only the 16 spoken ones. The semantic judgments allow variations in punctuation, digits or spelling that preserve the request.

| Recognizer | Median | Observation |
|---|---:|---|
| [Gemini Transcribe Live 1](https://vercel.com/ai-gateway/models/google/gemini-transcribe-live-1) | 271 ms | 16/16 instructions preserved. No text on music alone, with about 3 s of waiting on that control. |
| [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), [Core ML](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) | 40.5 ms | 14/16. It merged “Fa maggiore” and interpreted “sing a lead” as “single lead”. Correct silence on the music. |
| [Whisper large-v3-turbo Q5](https://github.com/ggml-org/whisper.cpp), resident | 918.5 ms | 16/16 on speech, added a nonexistent word on music alone. |
| [Voxtral Mini Transcribe Realtime 3.1](https://vercel.com/ai-gateway/models/mistral/voxtral-mini-transcribe-realtime-3.1) | 237.5 ms | Misunderstood the request to increase reverb on the cello. |
| [GPT Transcribe](https://vercel.com/ai-gateway/models/openai/gpt-transcribe) | 645 ms | Longer wait on short commands. |
| [GPT Live Transcribe](https://vercel.com/ai-gateway/models/openai/gpt-live-transcribe) | 780.5 ms | One request to sing became a single phrase unrelated to the task. |

Local sources · [Word-for-word responses](../Benchmarks/results/transcripts.jsonl), [Parakeet on first load](../Benchmarks/results/parakeet.tsv), [reopening](../Benchmarks/results/parakeet-cached.tsv), [resident Whisper](../Benchmarks/results/whisper-resident.tsv) and [reduced-context variant](../Benchmarks/results/whisper-short.tsv). The CLI version of Whisper includes loading and took a median of 1,129 ms. Reducing the audio context sped up Whisper, producing repetitions. The first Core ML load of Parakeet took about 10.85 s on the test Mac. After compilation, reopening took about 122 ms. The local files take up 461 MiB. The recognizer is kept [among the tests](../Benchmarks/Parakeet/) and none of its weights end up in the Orbita bundle.

I also checked [SpeechAnalyzer](https://developer.apple.com/documentation/speech/speechanalyzer) and the resources of [AssetInventory](https://developer.apple.com/documentation/speech/assetinventory). The Mac had the Italian recognizers installed, not the complete pair with English. The availability of the system model for [Foundation Models](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel/availability-swift.property) reported `modelNotReady`. These conditions depend on the Mac's configuration and do not measure the quality of Apple's models.

I chose Gemini to reduce unintended musical changes. In the sample, the extra wait compared with warm Parakeet is about 230 ms. The final pause and composition add to these times. Dictation and composition require a network and a key. Recording, extracting notes, changing pitch and harmonizing remain local operations.

## Continuous test from voice to music, before the API change

Eleven [voice requests](../Benchmarks/rehearsal.json) in both languages went through the WebSockets and the Swift client. Starting from an empty session I got four bars at 122 BPM, Dm7, Dm7, Fmaj7 and G. These were followed by organ with Leslie simulation and phaser, bass, a phrasing change, house piano rhythm, arpeggio, tambourine, melody, drums, voice and a timbre change. The program checked the operations and the advance of the Core Audio clock. The sung parts are synthetic vowels, with 17 known pitches for the theme. The 11 stages passed the checks. In this session, which preceded the move to Messages, the median transcription time after sending was 214 ms, composition took 33.65 s in total and $0.17998 excluding transcription. [Transcripts, operations and costs](../Benchmarks/results/rehearsal.json).

A [second test in the native window](../Benchmarks/results/window-speech.log) injected three phrases in real time into the listening path. The Italian command arrived while a previous edit was being applied. The queue preserved the order and the music carried on. These tests use synthetic data, with no open microphone. They do not estimate the accuracy of spontaneous speech, accents, bleed from the speakers, the quality of a real singer or behavior on an unstable network.
I repeated the same three phrases with the final version of the client and the local detector active. The [window test](../Benchmarks/results/window-final.log) checked the three edits applied in order, the 122 BPM tempo, rotation and phaser on the organ, the addition of the bass and the continuity of the transport. The signal was generated with system voices.

## Measurement on changing projects

I froze the project before each of the eleven previous requests, together with the selected track and the transcribed phrase. I had each candidate read the same snapshot and applied the result to a copy. That way a more elaborate bass line produced by one candidate at the third step does not increase the cost of its later turns. The rotation among the three models applies to the [Chat series](../Benchmarks/results/session-cost.json) of 33 calls. I ran the [11 Messages calls](../Benchmarks/results/session-messages.json) of the chosen solution separately. A single run per condition. The responses were rechecked offline. The times indicate the wait for the full response over the network, without speaking, transcription or playback.

| Measured configuration | Valid responses | Spend, 11 requests | Total time | 5 short commands, median | 6 writing commands, median | Input reused |
|---|---:|---:|---:|---:|---:|---:|
| Sonnet 5.6, Messages | 11/11 | $0.07952 | 29.11 s | 1.15 s | 4.30 s | 52,491 / 68,702 |
| Sonnet 5.6, Chat | 11/11 | $0.17837 | 30.18 s | 0.98 s | 4.31 s | 7,779 / 68,730 |
| Gemini Helium, Chat | 11/11 | $0.12179 | 24.95 s | 1.27 s | 2.61 s | 0 / 68,996 |
| GPT-6.2 Sol, Chat | 11/11 | $0.12838 | 28.63 s | 1.20 s | 3.66 s | 9,894 / 54,443 |

The short commands are turns 2, 5, 8, 10 and 11. The checked operations are defined in [Turn](../Sources/StudioLab/Turn.swift). At turn 9 the first parser had rejected a drum hit without a duration. I kept the original error in `initialFailure` and introduced an implicit duration only for numeric hits on kits. I reapplied the same response without repeating the call. The check on pitched notes remains strict.

In this sequence Messages cost 55.4% less than Sonnet's Chat series and 34.7% less than Helium. Helium finished 4.17 seconds earlier. The 44.72 seconds of reference speech would add an estimated $0.00477, for an indicative total of **$0.0843** for Sonnet with voice. The detector's windows on the microphone may add or remove audio. There is no guarantee of caching or price for another project.

The [Messages API on Gateway](https://vercel.com/docs/ai-gateway/sdks-and-apis/anthropic-messages-api) makes it possible to separate the stable instructions, the notes per track and the variable controls. I use temporary markers on the reusable parts. According to the [cache price list](https://platform.claude.com/docs/en/build-with-claude/prompt-caching) and the [catalog as observed](../Benchmarks/results/catalog.json), Sonnet's input price per million was $2 standard, $2.50 for five-minute cache writes and $0.10 for reads. I observed reuse on 9 responses. The comparison totals come from the receipts for each response.

### Second check of the musical constraints

With the current prompt and the cache already warm, I reran the [14 cases through Messages](../Benchmarks/results/quality.json). Strict outcome **13/14**, including **4/4** hard ones. Cost $0.11219, medians of 1.48 and 8.72 seconds. In the failed case the request mentioned a drum machine. The rhythm was correct, but the chosen program was TR-909 and the check required the exact identifier `machine`. I kept the failure. This test changes both the client and the cache state compared with the first and does not offer a second measurement of Helium under equal conditions.

I also ran [four requests on expression curves](../Benchmarks/results/gesture-gateway.log). Sonnet and Helium both modified only the requested note with vibrato and velocity and added a slide to the bass at the requested point, spending $0.02813 in total. The tests verify musical constraints and the structure of the edits. An aesthetic judgment of the arrangement requires listening.

The methods that analyze costs, duration and tokens are compiled exclusively into [StudioLab](../Sources/StudioLab/Receipts.swift). The [program's client](../Sources/Music/Composer.swift) decodes only the necessary text blocks and verifies the score before applying the edits.
