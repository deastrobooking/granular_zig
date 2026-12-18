# Grain feature roadmap

**Review date** 17 December 2026 · **Baseline** [Grain 0.1.0 at 2d0889a](https://github.com/deastrobooking/granular_zig/tree/2d0889a) · **Status** First upgrades implemented in 0.2.0, editor rebuilt in 0.3.0

[Open the sortable upgrade list as CSV](feature-upgrades.csv) · [Jump to the product comparison](#comparison-research)

## Version 0.3.0

The editor now follows the design of the original GRAIN web synth, and the features it had that the plug-in lacked were added. The [playing guide](../README.md) covers them. Share codes deliver the settings part of item 13, without samples. Hit recording now snaps to the nearest step, which is a first part of item 8. No ranked item is complete in this version.

## Version 0.2.0

Items 1–7 and 12 are implemented. The [playing guide](../README.md) covers the three new editor pages. The measurements below refer to the original 0.1.0 review. Items 8–11 and 13–18 remain proposals.

## Product direction

**Let one recording become both the harmony and the drums of a track.** Grain already has the ingredients. A musician can stretch a recording into a pad, cut it across 16 keys, program a rhythm and play chords against it. The biggest opportunity is to let the musician keep editing the relationship between those parts.

**First release goal** — Load a break, keep the cloud in sync with the DAW while the kit is silent, move a slice boundary by ear, then save two variations and recover either one. The next release should let the player sequence where each grain starts and drag the result back to the DAW.

The ranking favors changes that remove a demonstrated obstacle, benefit both the cloud and the pads, or unlock several later features. It assumes the macOS editor is the first target. If Windows or Linux is a launch requirement, move item 16 into the first release. The order is a product recommendation based on testing and documentation. It has not been validated with customer interviews.

## Ranked upgrade list

Each row describes a proposed feature and a test for deciding when it works. **M** spans several components, and **L** requires new storage, scheduling, host integration or DSP architecture. These are relative estimates.

### First release · Make edits safe and timing predictable

| Rank | Upgrade | What the musician should be able to do | Effort |
| --- | --- | --- | --- |
| 1 | **Independent clock and pad mute** | Run Fit, synced LFOs, chords, gate and CV without firing pads. Mute all sequenced pad triggers, including the cloud pad. Existing tails can decay. Seek to bar five and hear the correct chord and modulation phase. | M |
| 2 | **Undo, redo and safe kit changes** | Undo Chop, Swap, Mutate, Clear All and Kit Reset in one action each, including the original audio. A failed load or chop leaves all 16 pads unchanged. One slider drag takes one undo. | M |
| 3 | **Editable slices** | Drop a recording, zoom the waveform, choose equal, transient or manual cuts and audition before applying. Move a boundary, adjust fades, reverse one hit and send slices to selected pads without overwriting protected pads. Save one copy of the source. | L |
| 4 | **Reliable slot recall** | Choose between sharing the current kit and saving a complete sound. Save A, load a different source into B and recall A after reopening the DAW. Both sounds must play without the original files. Label each slot with a name and recall mode. | L |
| 5 | **Sample tuning and import feedback** | Set source root and fine tuning, with an optional detected pitch for tonal material. Keep the musical key separate. Show duration and any trimming before import. An uncertain estimate leaves the user's tuning alone. | M |
| 6 | **Overlapping MIDI notes** | Play the same pitch on two channels or with distinct note IDs. Release the newer note and hear the older one continue. Verify note-off, choke and all-notes-off in both formats. | M |

The first release uses the new GRAIN002 format. It intentionally drops the prototype format.

### Second release · Give the cloud a rhythm of its own

| Rank | Upgrade | What the musician should be able to do | Effort |
| --- | --- | --- | --- |
| 7 | **Per-step grain settings** | On step 1 play the first slice forward. On step 9 play its tail in reverse an octave up. Lock position or slice, size, pitch and reverse to each hit. The next unlocked hit uses the current knob values. Show and clear locks in the grid. | M |
| 8 | **Expressive pad sequencer** | Set hit velocity, probability, timing offset and conditions such as every fourth pass. Record channel-10 MIDI into the pattern. Add 1–4 pages of 16 steps, copy a page and vary the last bar. A fixed seed repeats the same decisions after a seek. | L |
| 9 | **Resample and export** | Capture the last 1, 2 or 4 bars of cloud, pads or full mix. Audition, save a WAV, drag it to the DAW or feed it back into a pad. Export pad notes as MIDI with swing, velocities and ratchets. At 120 BPM in 4/4, a one-bar 48 kHz loop contains 96,000 frames before optional tails. | L |
| 10 | **Performance macros and gesture recording** | Assign four host-automatable macros to several destinations with independent signed ranges. Record a waveform gesture for one cycle, replay it in time and clear it without moving the underlying controls. | M |
| 11 | **Quantized scenes and selective variation** | Queue a slot for the next bar. Keep the current sample or mixer settings when switching patterns. Lock the kick and chord sequence, vary the remaining parts, then compare or undo. No second kick at the boundary. | M |
| 12 | **More precise grain and delay controls** | Select a grain window, constrain scatter to the current scale or chord, and sync delay to straight, dotted or triplet divisions. | M |

**Signature feature** — Link the markers from item 3 to item 7. A pad and a cloud step can reference the same slice. Moving the marker changes both. A **Detach** action freezes one version. This gives slicing a direct musical purpose beyond distributing hits across pads.

### Later releases · Expand where and how Grain can be played

| Rank | Upgrade | What the musician should be able to do | Effort |
| --- | --- | --- | --- |
| 13 | **Portable presets and browser** | Search by name, tag and source, preview at a matched level, and export a preset with its samples. Start with a small bank demonstrating the same recording as a pad, kit and combined track. Depends on 4. | M |
| 14 | **MPE and note expression** | Bend one note of a chord while pressure changes its density and slide moves its read position. Keep ordinary MIDI behavior intact. Depends on 6 and independent note modulation. | L |
| 15 | **Live input and freeze** | Capture the last few seconds of an external track, freeze it and slice it while playback continues. Prototype an optional input or separate effect build. Preserve the original instrument IDs and routing. | L |
| 16 | **Full Windows and Linux editors** | Load audio, edit steps and reopen a saved project in a native window on each platform. Reuse the Zig drawing surface, add window and file adapters, and test keyboard focus, scaling and drag-and-drop. | L |
| 17 | **Separate audio outputs** | Route cloud, kit and wet returns to separate DAW channels. Make the default stereo mix sound identical with the extra buses disabled. Define how master repeat and limiting apply to stems. | L |
| 18 | **Two-source morphing** | Blend two recordings along a saved path with independent tuning and scan. Compare against two Grain instances for sound, CPU and recall before adding more layers or spectral decomposition. | L |

## What the review found

I reviewed the shared engine, project storage, host adapters and editor. All 12 existing Zig test executions passed. I also ran temporary checks against a clean copy of the same commit. The measurements describe the 0.1.0 baseline and these settings.

| Finding | Evidence and how to reproduce | Roadmap consequence |
| --- | --- | --- |
| Beats also controls musical time | At 48 kHz, run a playing 120 BPM transport for 96,000 frames from beat zero with Chord Seq enabled. With Beats off, phase stayed at 0 with no active bar. With Beats on, it advanced 16 sixteenths. See [clock](https://github.com/deastrobooking/granular_zig/blob/2d0889a/src/engine.zig#L295) and [render loop](https://github.com/deastrobooking/granular_zig/blob/2d0889a/src/engine.zig#L454). | Separate clock advancement from the decision to trigger pads. |
| Zero Beat Level can still produce sound | Same run with default pattern, Cloud off and Beat Level 0. Peak absolute sample was 0.163. Muting pad 16 reduced it to 0.005. Also turning off reverb and delay reduced it to zero. The [cloud pad](https://github.com/deastrobooking/granular_zig/blob/2d0889a/src/engine.zig#L261) plays through the grain bus and the [FX sends](https://github.com/deastrobooking/granular_zig/blob/2d0889a/src/effects.zig#L75-L90) precede the dry kit fader. | Add an explicit pad mute. Have the cloud pad and sends follow Beat Level. |
| Chopping doubles the audio payload | Load 60 seconds of 44.1 kHz stereo 16-bit audio into an empty sample pool and save. State grew from 10,593,076 bytes to 21,177,588 bytes after [Chop 16](https://github.com/deastrobooking/granular_zig/blob/2d0889a/src/editor.zig#L353). | Store immutable source audio once. Save sample IDs, frame bounds and fades for each cut. |
| Slots remember settings while samples remain shared | Save a 60-second source to slot 1, replace it with a one-second file, then recall slot 1. The source still held 44,100 frames. This matches the documented [patch model](https://github.com/deastrobooking/granular_zig/blob/2d0889a/src/project.zig#L84-L92). | Preserve shared-kit behavior as an explicit choice and add complete recall. |
| Two equal pitches can collapse into one | Start MIDI note 60 on two channels with different IDs. The engine reported one held note, then zero after releasing only the second. [Note handling](https://github.com/deastrobooking/granular_zig/blob/2d0889a/src/engine.zig#L237) indexes held notes by pitch. | Track channel, pitch and available note ID before adding expressive control. |

The [current recorder](https://github.com/deastrobooking/granular_zig/blob/2d0889a/src/editor.zig#L190) writes editor hits to the displayed step. The [MIDI input path](https://github.com/deastrobooking/granular_zig/blob/2d0889a/src/plugin.zig#L86) plays pads directly. The [current pad data](https://github.com/deastrobooking/granular_zig/blob/2d0889a/src/project.zig#L30) stores 16 hit states and repeat counts per row. The eight-bar chord progression and eight memory slots already exist. Extend those structures where appropriate and label pattern length, chord duration and slot selection separately.

## Comparison research

These are documented capabilities from manufacturers. The last column is a recommendation for Grain. This comparison covers workflows and controls, without claiming a listening comparison or a market share ranking.

| Reference | Documented capability | What to take into Grain |
| --- | --- | --- |
| [Roland P-6](https://www.roland.com/global/products/p-6/) and [sequencer manual](https://static.roland.com/manuals/p-6/en-US/112170507114050443.html) | Granular playback, internal resampling and 64-step patterns with recorded motion, probability and microtiming. | Closest overall workflow. Make a loop playable as a new sound immediately. **8–10** |
| [Ableton Simpler slicing controls](https://www.ableton.com/en/manual/using-push-2/#slicing-mode) | Transient sensitivity and slicing at beat divisions. | Let users see and correct proposed cuts before replacing pads. **3** |
| [Arturia Efx FRAGMENTS](https://www.arturia.com/products/software-effects/efx-fragments/overview) | Grain capture can align to transients or a time grid. Macros can move multiple parameters. | Use the same timing landmarks for grain starts and slices. **3, 7, 10** |
| [Audio Damage Quanta 2](https://www.audiodamage.com/products/ad055-quanta-2) | Attempts source pitch detection, stores the sample in presets and exposes four assignable macros. | Separate tuning from song key and make a saved sound portable. **4, 5, 10, 13** |
| [Elektron Digitakt II manual, §10.8.1](https://www.elektron.se/media/2026/10/Digitakt-2-User-Manual_ENG_OS1.17_260930.pdf#page=47) | Per-step parameter settings can change a sound for an individual trigger. | Let the player audition one altered hit without changing the entire pattern. **7** |
| [XLN Audio Life](https://www.xlnaudio.com/products/life) and [export guide](https://support.xlnaudio.com/hc/en-us/articles/15212544310813-Exporting-audio-MIDI) | Analyzes recordings into slices and exports beats, individual sounds, stems and MIDI by drag-and-drop. | Offer audio for the exact performance and MIDI for editing. **3, 9, 17** |
| [Output Portal grain controls](https://support.output.com/en/articles/10297851-grain-controls) | Pitch follows selected intervals, chords or scales. Delay time and playback speed can follow musical divisions. | Make scatter and delay predictable when a user chooses a key and tempo. **12** |
| [Ableton Granulator III](https://www.ableton.com/en/packs/granulator-iii/) | Real-time audio capture and per-note MPE control of bend, grain position and size. | Test whether performers prefer internal resampling or external capture before adding a new audio input. **9, 14, 15** |
| [Glitchmachines Palindrome 2](https://glitchmachines.com/products/palindrome/) | A drawn path controls the blend of four granular samplers. | Start by recording gestures on the waveform already in Grain. Test two sources later. **10, 18** |
| [Dawesome Novum](https://www.tracktion.com/products/novum) | Decomposes a recording into six independently adjustable layers. | Defer spectral processing until musicians can save, edit and exchange a single-source performance reliably. **18** |

## Engineering decisions before the next release

- **State and audio ownership.** Grain 0.2.0 stores pad regions and full slots as references to pooled audio. The main thread owns sample lifetimes, edit history and analysis. New project data is validated before replacing the current session. Tests cover one-copy chopping, independent slot recall, failed loads and sustained notes during unrelated edits.
- **VST3 MIDI.** The controller implements [Steinberg’s IMidiMapping interface](https://github.com/steinbergmedia/vst3_pluginterfaces/blob/master/vst/ivsteditcontroller.h) to receive [channel mode controllers 120 and 123](https://github.com/steinbergmedia/vst3_pluginterfaces/blob/master/vst/ivstmidicontrollers.h) through parameter queues.
- **Reuse Chrono selectively.** Review [session history](https://github.com/deastrobooking/Chrono/blob/1e75acbbf8c8d0abaa2cde8b07e56fbaf0560d4a/src/session.zig) for grouping drag edits, [motion](https://github.com/deastrobooking/Chrono/blob/1e75acbbf8c8d0abaa2cde8b07e56fbaf0560d4a/src/motion.zig) for repeatable rhythm changes and [MIDI export](https://github.com/deastrobooking/Chrono/blob/1e75acbbf8c8d0abaa2cde8b07e56fbaf0560d4a/src/export.zig) for file writing. Grain also needs audio ownership and sample-accurate triggering.
- **Keep export honest.** Capture the actual rendered signal for audio. Export the realized pad triggers for MIDI, including random decisions. MIDI alone cannot preserve grain texture or effect tails. Start with internal capture because the [current instrument](https://github.com/deastrobooking/granular_zig/blob/2d0889a/src/vst3.zig#L182) has no audio input.
- **Test the release with real sessions.** Use a drum break with uneven onsets, a sustained pitched note and a field recording. Compare 44.1, 48 and 96 kHz at 64 and 512 frames. Check transport jumps, loop boundaries, project reopen and editor-closed rendering in a VST3 host and a CLAP host. Log peak CPU and state bytes before raising the 192-voice limit.

## First musician test

Give a producer a four-bar recording and ask them to build a synced cloud and a beat from it, keep one pad untouched, repair a bad cut and recall both variations after reopening the project. Record time to first usable loop, accidental replacements and whether they can silence the kit without stopping chord changes. If the producer gets stuck before editing a slice, resolve that interaction before adding more synthesis modes.
