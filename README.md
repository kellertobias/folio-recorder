# Folio Recorder

Record an audiobook chapter on a Mac, click when a line goes wrong, then repeat the phrase. Folio finds the repeated words and compares the two recordings to place the edit. The original audio stays available for review.

[Download Folio Recorder for Apple silicon](https://github.com/kellertobias/folio-recorder/releases/latest) · [Recording guide](docs/recording.md)

![Folio's native editor showing three matched retakes, the discarded passages in red, replacement waveforms below and two chapter markers](docs/retakes.png)

The screenshot shows a synthetic English reading. A single click marks the first mistake. Two double clicks follow as the narrator retries a second sentence. Folio combines overlapping cuts so the final reading uses the last attempt.

## Recording and editing

- Choose a mono input channel, hardware rate, buffer size and headphone device. Monitoring runs in Core Audio. The direct path uses one interface for both input and output.
- Press **M** for a named marker or **E** to flag a retake. A physical clicker works through the mic. Whisper processes short passages locally in German or English.
- Add a chapter manuscript as pasted text, TXT or RTF. Follow the reading beneath the waveform and compare misreads with the expected words. Folio aligns both takes to the text, then checks the audio for a join.
- Compare **Original** and **Edited** playback. Audition each join, move either edge and bypass a correction. Uncertain matches stay in **Review**.
- Press **N** after a cough, or Option-drag across a sound to cut it. **Trim silence** shortens pauses according to your duration and level settings.
- Save a **.folio** project with the original audio, markers, edits and recording history. Append the next take or undo the last one.
- Export a mono WAV with named cues or a separate marker CSV. Folio switches to RF64 when a recording or export outgrows standard RIFF.

## Mac requirements

The release targets Apple silicon and macOS 14 or newer. Testing used macOS 27.2.1. The build is ad hoc signed and has no Apple notarization. macOS may block a downloaded copy. The source build below creates a locally signed app.

The ZIP includes [whisper.cpp](https://github.com/ggml-org/whisper.cpp/tree/v1.9.5) and the multilingual [Whisper base model](https://huggingface.co/ggerganov/whisper.cpp). Their license texts ship in the app's Resources folder. Transcription runs offline.

## Build and test

The build uses Apple's command line tools with the macOS 26 or 27 SDK, CMake and Python 3. From a checkout on Apple silicon, run the following commands. The build script downloads the engine source and model, checks their SHA-256 digests and creates the app in the temporary directory.

```sh
cache="$(mktemp -d /private/tmp/folio.XXXXXX)"
bash prepare.sh "$cache"
open "$cache/Folio Recorder.app"
```

Run `bash test.sh "$cache"` for monitoring, editing, project history and WAV tests. The speech tests use ffmpeg and the Samantha and Anna voices from macOS to generate local fixtures. Voice revisions can change the results. The repository contains no recordings.

Run `LONG_TEST=1 bash test.sh "$cache"` for the additional [large-file test](LongTests.swift). Allow 9 GB of free space. It runs 30 minutes of generated audio through the recorder's writer and scanner, extends the file with a sparse region, appends across the RIFF limit, reopens and exports it. This test runs faster than real time and uses no microphone.

To rebuild with the model and engine from an existing release, use `bash rebuild.sh "/Applications/Folio Recorder.app"`.

## License

Folio Recorder is available under the [MIT License](LICENSE). New builds include a copy in `Contents/Resources/Folio-Recorder-LICENSE.txt`. The bundled whisper.cpp engine and Whisper model retain their own MIT notices in `Contents/Resources/engine/`.
