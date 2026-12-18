# Grain 0.2.0

A stereo granular instrument in Zig for **CLAP and VST3**. Play it from MIDI, let a cloud drift through a recording, or cut the source into 16 pads and sequence them. Both formats run the same engine and support 32-bit and 64-bit host buffers.

[Feature roadmap and product comparison](docs/feature-roadmap.md)

![Grain on macOS showing the Classic waveform and Cloud controls](docs/Grain.png)

## First sound

1. Load **Grain** on an instrument track. Arm the track and play a chord. The source defaults to MIDI note 60. Try **Glass** for bell tones or **Tape strings** for a pad.
2. For continuous sound, enable **Cloud** in the top bar and start the DAW transport. Enable **Beats** to add the sequencer. Turn off **Host sync** for the internal clock at 118 BPM. Your host must still be processing audio.
3. Click the waveform to trigger a burst. Drag horizontally for position and vertically for spray. **Freeze** holds the scan while grains continue to play.
4. Drop a recording onto the waveform or click **Load sound**. Check its length in the footer and click **Import**. Try **Clean stretch** and set **Fit to** to two bars. The clock runs with Beats off, so chords, synced LFOs, Fit, gate and CV keep moving without drums.

The switches at the top control playback. The tabs below the waveform choose what to edit. Click a choice to advance, right-click to go back. Drag a parameter slider to edit it or right-click to restore its default.

## Install

Copy each complete bundle to the corresponding folder. Rescan plug-ins in your host. Ableton Live users should choose the VST3 bundle.

| Format | macOS per-user destination |
| --- | --- |
| Grain.vst3 | `~/Library/Audio/Plug-Ins/VST3/` |
| Grain.clap | `~/Library/Audio/Plug-Ins/CLAP/` |

The universal archive targets macOS 12 or later on Apple Silicon and Intel. The bundles are ad hoc signed for development. The custom editor uses AppKit. Windows and Linux builds use the host editor. There are 74 instrument controls. VST3 also declares 32 hidden MIDI controller assignments for channel-specific All Notes Off and All Sounds Off. Some hosts count these in their parameter total. Detailed pattern editing and sample import require the macOS editor.

## Turn one recording into a kit

![Grain slice editor with adjustable cut markers](docs/Slices.png)

1. Open **Slices**. Choose the source and set **Sample root** and **Fine cents**. **Detect** estimates the note and applies a tuning correction if the first few windows agree. For noisy or changing pitches, set tuning by ear. The musical key on Pitch stays independent.
2. Choose **Equal** or **Transient**. Drag near a boundary to move it. **Zoom** centers on the selected slice and the arrows pan the view. Right-click a slice or click its number to audition it.
3. Choose a pad, then click **To pad**. **Apply all** maps the 16 slices to matching pads. Right-click a pad number to protect it from chopping. Adjust **Fade ms** and **Reverse** for individual hits. Changing a marker leaves the assigned pads alone until you apply it.
4. On **Beats**, click **Sequence** to play the slices in order. **Mute sequence** on Steps stops sequenced pad hits while allowing live pads and existing tails. Beat level controls the whole kit including sends and the cloud pad.
5. **Undo** and **Redo** cover the last 16 editor actions, including sample replacement, kit edits, slot overwrites and complete slider drags. History stays in memory until the project is loaded again.

## Playing and editing

- **Cloud** offers six factory recordings and one imported recording. Size spans 10–500 ms and density spans 2–120 grains per second. **Rhythm loop** schedules grains on the beat grid with a repeatable seed. **Stretch** controls how fast the playhead moves independently of pitch. Negative speed scans backward.
- **Beats** has 15 drum sounds and a cloud burst pad. Click a pad to audition and select it. Click a step to cycle through normal, accent and off. Right-click to set one to four repeats. **Record** writes pad clicks and keyboard hits to the current step. MIDI channel 10, notes 36–51, triggers pads directly. Other notes play the cloud. With Beats focused, use Z X C V, A S D F, Q W E R and 1 2 3 4 from bottom row to top.
- **Grab** assigns the current region to one pad. **Chop 16** assigns equal slices to unprotected pads. **Chop zone** uses the spray region. **Sequence** sets a diagonal pattern so the slices play in order. **Swap** exchanges the selected pad and the next one clicked. **Restore** reloads one factory sound. **Kit reset** clears pad edits and steps.
- **Pitch** offers eleven scales. Click the note strip to edit the cloud chord. With **Chord seq** enabled, choose one of eight bars to edit its chord. The smaller buttons select bars for playback. The blue underline shows sounding scale degrees. MIDI notes take priority over automatic pitch selection.
- **Motion** gives each LFO a shape, free rate or beat division, target and depth. **Rack** adds a gate envelope, clocked random source, eight-step CV lane and a five-by-ten routing matrix. Click an intersection to connect or disconnect. The slider below each column controls the signed amount. Enable **Gate VCA** for rhythmic amplitude shaping.
- **Steps** lets each of the 16 positions override grain position, size, pitch and direction for cloud pad hits and Rhythm loop grains. The four indicators below each step show active overrides. Click the corresponding label to toggle one, **Preview** to hear it, or right-click a step to clear all four. Pitch is in semitones relative to the tuned source.
- **FX** offers smooth, linear and cosine windows. **Scatter to** can constrain pitch changes to a scale or chord. **Delay sync** selects straight, triplet (T) or dotted (D) divisions. Choose Free to use Delay time. The rest of the page controls the cloud filter and drive, stereo reverb, filtered delay and beat repeat. Hold **T** or **Repeat** to capture and loop the mix. Use the Stutter lane on Beats for programmed repeats.
- **Bank** has eight named slots. **Full sound** stores the complete patch with all audio. **Shared kit** recalls the sequence and settings while keeping the current recording, tuning, slices and pad sounds. Click **Store** or use **Save** and a numbered slot. Click a name to type a new one, then press Return. Click a slot to recall it or right-click its number to clear it.
- **Import** accepts files supported by Core Audio. Drop onto a Beats pad for a direct pad replacement. The confirmation shows the retained duration and flags trimming at 60 seconds for a cloud source or 15 seconds for a pad. Audio is converted to stereo 44.1 kHz 16-bit PCM. The DAW project embeds each referenced recording once, including recordings held by full slots.

This build starts a new project format, `GRAIN002`. Projects created with the 0.1 prototype cannot be opened in this build.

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

The native build produces `zig-out/Grain.clap` and `zig-out/Grain.vst3`. Preview writes `zig-out/Grain.bmp` and accepts tab numbers 0–8. The optional checks below require the [CLAP headers](https://github.com/free-audio/clap), [clap-validator](https://github.com/free-audio/clap-validator), or Python with Pedalboard and NumPy.

```sh
clap-validator validate "$PWD/zig-out/Grain.clap"
clang -fobjc-arc -framework AppKit -I/path/to/clap/include tools/smoke.m -o zig-out/smoke
python3 tools/demo.py
zig-out/smoke "$PWD/zig-out/Grain.clap/Contents/MacOS/Grain" "$PWD/zig-out/Grain-demo.wav"
```

The demo renders 24 seconds from the built VST3 to `zig-out/Grain-demo.wav`. It opens with MIDI chords through Glass and moves into Tape strings with a gated beat.

## Implementation and credits

The instrument follows [bilee’s GRAIN revision 13](https://github.com/bilee/grain-synth/tree/d60a2456e18bfd8199132cdc3801e925e4370f4a). The embedded textures and kit were rendered from its offline Web Audio recipes. To regenerate them, run `python3 tools/bake.py "/path/to/GRAIN — granular cloud synth (13).html"` with Chrome installed. The browser is only needed for regeneration. The Zig engine uses a bounded 192-voice pool, interpolated PCM playback, a feedback reverb and a peak limiter. The effects and grain envelopes have their own sound. Browser share codes and web storage are separate from the native project format.

The build layout, plug-in bindings, editor surface, automation queue and host tests adapt [Chrono](https://github.com/deastrobooking/Chrono/tree/1e75acb). The [Steinberg interface license](docs/VST3-LICENSE.txt) ships in the VST3 bundle. The reference repository did not include an explicit license for its sounds. Confirm redistribution permission with the author before publishing the bundled renders.
