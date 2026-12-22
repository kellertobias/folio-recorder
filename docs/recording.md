# Recording with Folio

**Record** starts a chapter. **Append** continues at the end of the current recording, wherever the playhead is. **Save** creates a portable project you can reopen in Folio.

## Returning to a project

Folio autosaves edits as you work and saves again when you close the window or quit. Closing while recording stops the take. If the project cannot be saved, Folio keeps the window open and shows the error.

On the next launch, **Continue** restores the last project, playhead, timeline view, selected retake and playback mode. Recording and playback stay stopped. **New Project** opens an empty editor and leaves the previous recording in place. **Open Other** lets you choose another project. Opening a `.folio` file from Finder skips the prompt.

On the first launch after upgrading from an older version, Folio offers the most recently saved project in its autosave folder. If there is no previous project, Folio starts with an empty editor.

## Microphone and headphones

Choose the input channel that carries your mic. For the shortest software monitoring path, use the same interface for input and output. Start with wired headphones at low volume. If your interface already feeds your mic to your headphones, leave software monitoring off.

**Check input** requests microphone access and runs the meter without writing audio. The monitor switch routes the mic to the output device's first pair of channels. The slider changes the live feed. Adjust recording gain on the interface. A red **CLIP** indicates a peak near full scale.

**Record at** selects a supported hardware rate. **Device** keeps the current setting. Try 48 kHz and a 64-frame buffer first. If you hear gaps, increase the buffer. The footer shows input buffer duration. Total delay also depends on the output and converters.

Rate and buffer changes affect other apps sharing the device. Folio attempts to restore previous settings on stop.

## Recording controls

Shortcuts work outside text fields. Press Return to finish typing.

| Key | Action |
| --- | --- |
| R | Record, pause, resume or append |
| Space | Stop recording or toggle playback |
| Escape | Stop input and playback |
| M | Add a marker at the playhead. Rename it in the Markers list. |
| E | Flag an error. You can also place the playhead on a missed click after recording. |
| N | Cut an isolated sound just before the playhead |
| Option-drag | Select a precise noise cut on the stopped waveform |
| Command + Z | Undo the last recording or append |
| Shift + Command + Z | Restore the last undone recording |
| Command + N | Start a new chapter |
| Command + S | Save the project |
| Shift + Command + S | Save as a new project |
| Command + O | Open a project or a legacy session folder |

## Reading with a manuscript

1. Choose **English** or **Deutsch** under **Retake detection**. Select **Add manuscript**. Paste the chapter or open a plain text or RTF file, then click **Use manuscript**. Folio stores the text and recognized words in the project. Anyone you share the project with can read them. WAV exports include only the audio and markers.
2. Select **Read** beneath the waveform for a larger view of the next lines. **Show edits** brings back the markers and retake list. The reader follows your last recognized position. It displays the words in groups and omits the original page layout.
3. When you misread, click once or twice or press **E**. Pause briefly, then repeat the phrase from a natural break. Include several surrounding words. If the script says “Golden birds flew over the quiet river” and you say “Silver birds,” restart with “Golden birds flew over the quiet river.” The more words the readings share, the easier it is to identify the passage.
4. Folio compares both readings to the same part of your manuscript. **Script** means it found a match and an acoustic join, and enabled the edit. A worse reading, repeated passage or uncertain boundary can leave the retake in **Review**. Listen to the join before export. A difference in the transcript alone never triggers a cut.

**Heard** shows Whisper’s estimate of the original speech, including discarded words. **Script** highlights the corresponding manuscript word. Amber marks a possible difference or skipped word. Hover to see the timestamp and expected text. Click a heard word while stopped to seek to it. Switch to **Original** to hear discarded speech. At 15 seconds or closer, labels appear under the waveform where space permits. Zoom in for more detail.

Recognition runs on this Mac in short sections, generally 5–12 seconds plus processing time during continuous recording. Stopping finishes the last section. Highlighting and timestamps are approximate. Names, similar sounds and short phrases can confuse the recognizer. Matching a changed opening works best with a short pause before the phrase.

For an existing recording, add the manuscript and select **Recheck automatic retakes with this manuscript** to analyze previous suggestions. This preserves manually adjusted, bypassed and noise edits. **Edit manuscript** lets you update or remove the text. Removing it also clears the word display and cached transcript. Existing cuts stay in place.

## Retakes and noise

Choose **English** or **Deutsch** before recording. With **Detect clicker** enabled, click once or twice after a mistake. Leave a short pause and repeat several words. Lower the click threshold if Folio misses quiet clicks. Raise it if ordinary speech triggers retakes.

Matching starts after about eight seconds of new audio or when recording stops. Folio compares the two readings for a quiet join. The red overlay shows removed audio. Lower lanes show replacement takes. The timeline and marker list use the original recording time.

**Matched** edits apply automatically. **Review** keeps the original audio until you apply the suggestion. **Recheck** replaces the selected suggestion with a fresh analysis. Use it for older retakes. The small play button auditions an enabled cut. Drag the cut or either edge, or use **In**, **Move** and **Out** for 20 ms adjustments. **Bypass** disables a cut. The trash icon in Retakes removes that edit.

A click or **E** after an isolated noisy burst can remove the burst without repeated text. Detection relies on quiet boundaries and the sound's periodicity. A voiced cough or a sound touching speech can be ambiguous. Press **N** immediately after a cough to request a noise cut. For a precise correction, stop and Option-drag over just the unwanted sound.

**Trim silence** applies to edited playback and export. **Longer than** sets the minimum pause duration. **Below** sets the peak level that counts as silence. **Keep** leaves room at both ends of a pause, split equally. Cyan shading shows the proposed cuts. Disable trimming to restore all pauses.

## Project files

Folio autosaves recordings under `~/Music/Folio Recordings`. **Save** creates a named `.folio` package and continues editing that copy. The original autosave remains available. **Open** also accepts a legacy folder with `Session.json` and `Original.wav`.

A recording runs from Record or Append until Stop. Pausing and resuming belong to the same recording. Older sessions without take history count as one recording. Undo survives reopening. Recording again after an undo replaces the undone audio and clears redo. Use Save As first to keep both versions.

**Delete** in the footer asks for confirmation before moving the current recording and its edits to Trash. An imported file stays in its original location. Import reads the first channel.

## Export and long sessions

The master stores mono 32-bit float audio at the input rate. At 48 kHz, allow about 691 MB per hour for the master plus space for the export. Folio uses RF64 above the RIFF size limit. Check RF64 support in the receiving editor before committing to a long workflow.

**Export WAV** writes enabled edits and named markers to one file. Markers in removed audio move to the join. **Export CSV** lists original and edited times. WAV cues use 32-bit sample offsets. If a cue exceeds that range, choose a lower export rate and save the marker list as CSV.

Check your first export in the receiving editor before relying on cue transfer. Logic Pro import and physical monitoring delay have not been verified.
