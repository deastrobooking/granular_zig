# Grain 0.3.0

Grain is a **CLAP and VST3 granular instrument**. Turn one recording into a sustained chord and a 16-pad drum kit, then play them together or sequence each part independently.

[User guide](#user-guide) · [MIDI and keyboard](#midi-and-keyboard) · [Troubleshooting](#troubleshooting) · [Build and test](#build-and-test) · [Feature roadmap](docs/feature-roadmap.md)

## Features

- **Granular synthesis** — Play six factory recordings or import your own. Layer tiny fragments of sound called grains. Freeze the playhead or stretch a recording to fit the song.
- **Sampler and sequencer** — Make 16 slices using equal divisions, transient detection or hand-edited markers. Add accents, repeated hits and swing to a 16-step pattern.
- **Harmony and movement** — Choose from 11 scales, program up to eight chords and route two LFOs, an envelope, random values and an eight-step modulation lane to ten destinations.
- **Performance and effects** — Override grain settings on individual steps. Shape the sound with a low-pass filter, drive, reverb, tempo-synced delay and beat repeat.
- **Project recall** — Store eight named variations, embed recordings in the DAW project and undo up to 16 editor actions. Copy a setup as a short text code and paste it into another Grain.

## Coding stack

| Layer | Implementation |
| --- | --- |
| Language and build | **Zig 0.17.1** and the Zig build system. The repository includes the audio assets and plug-in interface declarations. There are no external Zig package dependencies. |
| Plug-in formats | Native CLAP and VST3 adapters share one stereo engine. Both accept 32-bit and 64-bit host audio buffers and expose 74 instrument parameters. |
| Audio engine | Zig DSP with a pool of 192 playback voices, interpolated sample playback, feedback reverb and a peak limiter. |
| Editor and import | Zig draws the interface at Retina resolution with embedded typefaces. On macOS, AppKit and Core Graphics display it, and AudioToolbox decodes files. Windows and Linux use the host's parameter editor. |
| Project data | Immutable stereo PCM recordings, reference-counted on the main thread. A three-buffer exchange passes edits to the audio thread. |
| Testing and tools | Zig tests for both formats, an Objective-C macOS test host and an optional Python demo using Pedalboard and NumPy. Chrome is only needed to regenerate factory sounds. |

## User guide

[Install](#install) · [First sound](#first-sound) · [Cloud](#shape-the-cloud) · [Slices](#turn-one-recording-into-a-kit) · [Beats](#program-a-beat) · [Steps](#change-grains-on-individual-steps) · [Pitch](#play-a-chord-progression) · [Motion and Rack](#add-movement) · [FX](#mix-and-repeat) · [Bank](#save-and-recall-sounds) · [Share codes](#share-a-setup)

### Install

Unpack the archive for your platform. Choose the format your DAW supports, copy the complete plug-in into a folder your DAW scans, then rescan and load **Grain** on an instrument track. Keep the contents of each bundle together.

| Format | macOS per-user destination |
| --- | --- |
| `Grain.vst3` | `~/Library/Audio/Plug-Ins/VST3/` |
| `Grain.clap` | `~/Library/Audio/Plug-Ins/CLAP/` |

The universal macOS build targets macOS 12 or later on Apple Silicon and Intel. It is ad hoc signed for development.

**The illustrated guide uses the macOS editor.** On Windows and Linux, use your DAW's parameter panel to choose factory sounds, adjust synthesis and effects, and control playback. File import, detailed pattern editing and the visual slot bank require the macOS editor.

### First sound

1. Arm the track, leave **Cloud** and **Beats** off and play a MIDI chord. Try **Glass** for a bell-like attack or **Tape strings** for a sustained pad. Without a keyboard, click the waveform on the Cloud tab for a short burst.
2. Release the keys and turn on **Cloud** in the top bar. Grains play on their own, even while the DAW is stopped.
3. Drag across the waveform to move the playback position. Drag upward to widen the area that grains come from. Turn on **Freeze** to hold the scan at one spot.
4. Turn on **Beats** in the top bar to hear the factory rhythm. Turn it off again to hear the cloud alone. Chord changes, synced modulation and stretching keep time.

![Grain on macOS with the Classic waveform, note strip, playback switches and Cloud controls](docs/Grain.png)

**Top-bar switches control playback. Tabs choose what to edit.** Clicking **Cloud** or **Beats** starts it at once. With **Host sync** on, both lock to the song when the DAW plays and stop when it stops. A dimmed button is on and waiting for playback. Click it to play without the DAW. Turn it off to run at the **Tempo** on Beats, initially 118 BPM. The host still needs to process audio. The line above the waveform names the current chord, bar, step and source.

| To do this | Use |
| --- | --- |
| Change a knob | Drag up or right, scroll over it, or click it and press the arrow keys. Hold Shift while dragging for fine control. |
| Restore a default | Double-click or right-click the knob. On a Mac trackpad, Control-click works as a right-click. |
| Pick from a menu | Click it and choose, or scroll over it to step through the options. |

Resize the window to scale the whole editor.

### Shape the cloud

| To hear | Try on Cloud |
| --- | --- |
| Distinct grains | Lower **Density** and shorten **Grain size**. Density ranges from 2 to 120 grains per second and size from 10 to 500 ms. |
| A continuous texture | Lengthen the grains, raise **Density** and soften their edges with **Fade in** and **Fade out**. |
| A repeating two-bar recording | Click **Clean stretch setup**, set **Fit to** to **2 bars** and start playback with **Cloud** on. This sets **Pitch mode** to **Fixed**. |
| Backward motion | Enable **Stretch**, choose **Speed** under **Fit to** and drag **Speed** below zero. **Reverse** separately controls the chance that each grain plays backward. |

**Position** sets the starting area, **Spray** spreads grains around it and **Scan** moves that area when Stretch is off. **Mutate** in the top bar changes several synthesis and effects controls together. Use **Undo** to compare the result with the previous sound.

### Turn one recording into a kit

You can follow these steps with a factory source. To use your own recording, drop a file onto the waveform or choose **Cloud → Load sound**. Check the retained duration and any trimming in the footer, then choose **Import** or **Cancel**.

Grain accepts files that Core Audio can decode. It keeps up to 60 seconds for a cloud source or 15 seconds for a direct pad import, converted to 44.1 kHz, 16-bit stereo PCM. Up to half a second of silence at the start is removed, so pads respond at once.

![Slices showing the waveform markers, selected slice, destination pads and tuning controls](docs/Slices.png)

1. **Tune the recording.** On **Slices**, set **Sample root** to the note you recorded and adjust **Fine tune** by ear. The default is MIDI note 60. **Detect** estimates a steady pitch and leaves the tuning unchanged if the result is uncertain. The musical key lives on **Pitch**.
2. **Choose cuts.** **Equal** divides the recording into 16 equal parts. **Transient** looks for a nearby attack around each division. Click a slice number or right-click the waveform to audition a slice.
3. **Refine a cut.** Click **Zoom** to magnify the selected slice. Pan with the arrows, drag near a boundary to move it and click **Listen** to check the result.
4. **Assign the audio.** Pick a slice, then a destination in the **Pad** row. Click **Slice to this pad** for one assignment or **Apply all 16** to map slices 1–16 to pads 1–16. Right-click a pad number to protect its sound from chopping.
5. **Shape the hit.** Select the pad and adjust **Fade** or **Reverse**. If you move a marker later, apply the slice again to update the pad.

For a quick kit, use **Chop whole** on **Beats**. **Chop playhead** uses the area around the playhead, and **Grab cloud** assigns a short region to the selected pad. **Keep used** returns every pad without hits to its factory drum and keeps the chops you are playing. To replace just one pad with a file, drop it directly on that pad or select it and click **Load pad**.

### Program a beat

On **Beats**, click a pad to select and hear it. Clicking higher on the pad plays it louder. Each pad has its own 16 steps. To hear a newly sliced kit in order, click **In order**, enable the top-bar **Beats** switch and start playback. In order replaces the existing hit pattern.

To build a rhythm from the factory kit, click **Clear all**, then enter these hits. Step 1 is the leftmost button.

| Pad | Steps | Variation |
| --- | --- | --- |
| 1 · Kick | 1, 5, 9, 13 | Click step 1 again to accent it. |
| 2 · Snare | 5, 13 | Raise **FX send** for a roomier snare. |
| 5 · Closed hat | 3, 7, 11, 15 | Click the small box under step 15 once for a double hit. |

Click a step to cycle through normal, accent and off. Shift-click goes straight to an accent and right-click clears the step. The box below each step sets one to four hits. Adjust **Swing** for the whole pattern. **Clear row** affects the selected pad's hits, **Quarters** fills or clears the four main beats and **New beat** writes a fresh pattern for the whole kit. **Reset kit** restores all factory pads and clears their steps.

Each pad has its own **Level**, **Pitch**, **Decay**, **Pan** and **FX send**. **Beat level** controls the whole kit, including the cloud pad and effects sends.

Select a pad, click **Swap with**, then click a second pad to exchange their sounds and patterns. **Restore** returns the selected pad to its factory sound.

### MIDI and keyboard

On MIDI channel 10, notes 36–51 trigger pads 1–16. Other notes play the cloud. Held MIDI notes take priority over automatic chord selection.

With the **Beats** tab focused, use these computer keys. The table mirrors the pad grid from top to bottom.

| Pads | Computer keys | Channel 10 MIDI notes |
| --- | --- | --- |
| 13–16 | `1` `2` `3` `4` | 48–51 |
| 9–12 | `Q` `W` `E` `R` | 44–47 |
| 5–8 | `A` `S` `D` `F` | 40–43 |
| 1–4 | `Z` `X` `C` `V` | 36–39 |

Hold Shift to play an accent. **Rec** writes pad clicks and computer-key hits to the nearest step while the clock runs. To record an external MIDI performance, arm the instrument track and record in your DAW.

These shortcuts work on every tab, except where the Beats tab uses the same key for a pad. Plain letters on the other tabs and Space go to the DAW, so Ableton Live's computer MIDI keyboard can play Grain.

| Key | Action |
| --- | --- |
| `Shift+P` / `Return` | Start or stop **Cloud** / **Beats** |
| Hold `Shift+T` | Repeat a slice of the mix |
| `Shift+F` | Freeze the playhead |
| `Shift+G` / `Shift+R` | New chord / Mutate |
| `1`–`8` | Load a slot. With Shift, save to it |
| Arrow keys | Adjust the last knob you clicked |

### Change grains on individual steps

Open **Steps** to give individual hits their own settings. These overrides, called step locks, affect **Rhythm loop** grains and sequenced cloud pad hits. The factory cloud pad is pad 16.

1. Enable **Cloud** and **Lock to loop**, set **Grid** to **1/16** and start the transport.
2. Select step 1, drag **Position** near the start and click **Preview step**.
3. Select step 9, move **Position** near the end, set **Pitch** to +12 and click **Forward** so that it reads **Reverse**. Preview again to hear the tail an octave higher.
4. Use the labels below the controls to toggle individual locks. The four marks below each step show which settings are active. Right-click the step to clear them all.

Unlocked steps use the current cloud controls. **Loop length** and **Loop seed** set the repeating rhythm variation. The 16 step locks repeat each bar.

### Play a chord progression

On **Pitch**, choose **Root**, **Scale** and **Pitch → Chord**. Release held MIDI notes and turn on **Lock to beat**. Select a numbered chord, then click notes in the strip above the tabs to build it. Repeat for the next chord.

Clicking a note also plays it. A chord holds up to eight notes, and adding a ninth releases the oldest. Notes light up as grains play them, and a white underline marks the active chord. Set **Bars per chord** to one, two or four. Click the dot on a chord to include or skip it. **Solo** isolates the selected chord and **Loop all** restores the full sequence. **Follow** keeps the selection on the chord you hear. **New progression** generates a new set of eight chords.

### Add movement

- **Motion** gives each low-frequency oscillator (LFO) a target, shape, speed and depth. For a slow sweep, set **LFO 1 target** to **Position**, choose **Sine**, set **LFO 1 sync** to **2 bars** and raise **Depth**.
- **Rack** connects five sources to ten destinations. Click a jack to connect or disconnect a source. The knob below each column sets the amount and direction for that destination. The **STEP** row uses the eight **CV** sliders.
- For a pulsing cloud, program the **Gate** lane on Beats. Lighting a step turns the **VCA** on. On Rack, set **Trigger** to **Gate lane** and adjust **Gate length** and **Release**. This works with the drum sequence off.

### Mix and repeat

On **FX**, choose a **Window** to shape each grain's edges and **Scatter to** to constrain pitch variations to the scale or chord. Use **Lowpass** and **Drive** to shape the cloud, then add **Reverb** and **Delay**. **Delay sync** offers straight, triplet (**T**) and dotted (**D**) divisions. Choose **Free** to use **Delay time**.

Hold **Shift+T** or the **Hold repeat** button to capture and repeat a short piece of the mix. While the clock runs, the repeat starts on the next sixteenth note. Release it to resume playback. Use the **Stutter** lane on Beats to program repeats.

### Save and recall sounds

Open **Bank** and choose what each slot should remember.

| Mode | What happens on recall |
| --- | --- |
| **Full sound** | Restores the recording, pad sounds, slices, tuning, pattern and controls. Use it to switch between different recordings. |
| **Shared kit** | Restores the pattern and settings while keeping the current recording, tuning, slice markers and pad sounds. Use it to compare rhythms on the same kit. |

Click **Store** beside a slot, or click **Save** in the top bar and pick a number. Click the slot name, type a new name and press Return. Use **Recall** or click a filled number to load it. Right-click a number to clear it. Recalling a slot leaves **Master** and **Bypass** where they are.

**Save the DAW project to keep your bank.** The project embeds each referenced recording once, even when several pads and slots share it. **Undo** and **Redo** cover 16 editor actions, including slot overwrites, sample replacement and knob drags. History clears when the project reloads.

### Share a setup

Click **Share** in the top bar, then **Copy this setup** or **Copy all slots**. Paste the code into a message, or open Grain in another project, copy the code and choose **Share → Paste a code**.

A code holds settings, patterns and chords. **It does not contain audio.** If the setup uses your own recording, the code selects a factory sound and the affected pads play their factory drums. Codes work between copies of Grain with the same version. Codes from the original web synth are not compatible. **Undo** reverses a paste.

### Troubleshooting

| Symptom | What to check |
| --- | --- |
| Grain is silent | Select a factory **Source**, check **Master** and **Bypass**, then play a MIDI note. If **Cloud** or **Beats** is dimmed, start the DAW or click the button. To play notes from the computer keyboard in Ableton Live, arm the track and turn on Live's computer MIDI keyboard with `M`. |
| The pads play by hand but the pattern is silent | Enable top-bar **Beats**, turn off **Steps → Mute beats** and check the pad's **Mute** and **Beat level**. Mute beats stops programmed hits while live pads and existing tails can sound. |
| The cloud ignores my progression | Release any held MIDI keys. After **Clean stretch setup**, switch **Pitch** on the Pitch tab from **Fixed** back to **Chord**. |
| A slice still plays its old boundaries | Select the slice and pad, check **Protect**, then click **Slice to this pad** again. |
| The host lists 106 parameters | VST3 adds 32 hidden MIDI assignments for channel-specific All Notes Off and All Sounds Off. Some hosts include them in the total. |
| A prototype session will not load | Grain 0.2.0 and later use `GRAIN002`. They cannot read projects saved by the 0.1 prototype. |

## Build and test

Use Zig 0.17.1. All required assets and ABI declarations are included. The macOS build uses the system frameworks and codesign.

```sh
zig build -Doptimize=ReleaseFast
zig build test --summary all
zig build preview -- 0
./tools/package-macos.sh
zig build -Dtarget=x86_64-linux -Doptimize=ReleaseFast -p zig-out/linux
zig build -Dtarget=x86_64-windows -Doptimize=ReleaseFast -p zig-out/windows
```

The native build produces `zig-out/Grain.clap` and `zig-out/Grain.vst3`. Preview writes `zig-out/Grain.bmp` and accepts tab numbers 0–8. Add `live` after the number to render the editor while it plays. The optional checks below require the [CLAP headers](https://github.com/free-audio/clap), [clap-validator](https://github.com/free-audio/clap-validator), or Python with Pedalboard and NumPy.

```sh
clap-validator validate "$PWD/zig-out/Grain.clap"
clang -fobjc-arc -framework AppKit -I/path/to/clap/include tools/smoke.m -o zig-out/smoke
python3 tools/demo.py
zig-out/smoke "$PWD/zig-out/Grain.clap/Contents/MacOS/Grain" "$PWD/zig-out/Grain-demo.wav"
```

The demo renders 24 seconds from the built VST3 to `zig-out/Grain-demo.wav`. It opens with MIDI chords through Glass and moves into Tape strings with a gated beat.

## Implementation and credits

The instrument follows [bilee’s GRAIN revision 13](https://github.com/bilee/grain-synth/tree/d60a2456e18bfd8199132cdc3801e925e4370f4a). The embedded textures and kit were rendered from its offline Web Audio recipes. To regenerate them, run `python3 tools/bake.py "/path/to/GRAIN — granular cloud synth (13).html"` with Chrome installed. The effects and grain envelopes have their own sound. Browser share codes and web storage are separate from the native project format.

The editor embeds glyphs from JetBrains Mono and Major Mono Display under the [SIL Open Font License](docs/FONT-LICENSE.txt). To bake them again, run `tools/font.py`.

The build layout, plug-in bindings, editor surface, automation queue and host tests adapt [Chrono](https://github.com/deastrobooking/Chrono/tree/1e75acb). The [Steinberg interface license](docs/VST3-LICENSE.txt) ships in the VST3 bundle. The reference repository did not include an explicit license for its sounds. Confirm redistribution permission with the author before publishing the bundled renders.
