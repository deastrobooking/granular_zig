"""Render the built VST3 with Pedalboard. Run from the repository root."""
from pathlib import Path
import wave

import numpy as np
from pedalboard import load_plugin

rate = 48000
plugin = load_plugin(str(Path("zig-out/Grain.vst3").resolve()))
assert plugin.is_instrument
print(plugin.name, len(plugin.parameters), "parameters")
notes = [(bytes([0x90, 60, 100]), 0.1), (bytes([0x80, 60, 0]), 0.45)]
for source in ["Classic", "Glass", "Choir", "Tape strings", "Sub drone", "Bowed metal"]:
    plugin.source = source
    a = plugin(notes, duration=0.6, sample_rate=rate, buffer_size=512)
    assert not a[:, :4800].any()
    assert np.isfinite(a).all() and 0.01 < np.max(np.abs(a)) <= 1
    print(source, "peak", round(float(np.max(np.abs(a))), 3))

plugin.host_sync = False
plugin.source = "Glass"
plugin.scatter = 10
plugin.density = 67
plugin.reverb = 46
plugin.delay = 25
plugin.master = 73
events = []
for i, chord in enumerate([(52, 59, 67), (53, 60, 69), (50, 57, 65), (52, 59, 67)]):
    for j, key in enumerate(chord):
        events.append((bytes([0x90, key, 104 - j * 9]), 2 * i + j * 0.18))
        events.append((bytes([0x80, key, 0]), 2 * i + 1.85))
intro = plugin(sorted(events, key=lambda event: event[1]), duration=9, sample_rate=rate)
plugin.source = "Tape strings"
plugin.cloud = True
plugin.beats = True
plugin.chord_seq = True
plugin.rhythm_loop = True
plugin.tempo = 120
plugin.beat_level = 145
plugin.gate_vca = True
plugin.attack = 20
plugin.release = 44
groove = plugin([], duration=16, sample_rate=rate)
assert np.std(groove) > 0.01 and np.std(intro) > 0.01
intro[:, -rate:] += groove[:, :rate]
audio = np.concatenate((intro, groove[:, rate:]), axis=1)
audio[:, -rate:] *= np.linspace(1, 0, rate)
assert np.isfinite(audio).all()
pcm = (audio.T * (29000 / np.max(np.abs(audio)))).astype("<i2")
with wave.open("zig-out/Grain-demo.wav", "wb") as file:
    file.setparams((2, 2, rate, len(pcm), "NONE", ""))
    file.writeframes(pcm.tobytes())
