# Biome music (MIDI engine)

LÖVE has no native MIDI playback, so the game includes a small runtime MIDI
engine:

- `engine/audio/midi.lua` parses Standard MIDI Files (format 0/1, tempo map,
  running status, programs, volume/pan controllers, sustain pedal).
- `engine/audio/soundfont.lua` reads the bundled SF3 soundfont
  (`voice-crystal.sf3`): it parses the preset/instrument/sample zones and lazily
  decodes each sample's embedded Ogg Vorbis stream through LÖVE.
- `engine/audio/synth.lua` synthesizes the notes into stereo audio using those
  soundfont samples (presets, key/velocity zones, tuning, loops, envelopes,
  pan and attenuation). A small additive-synth wavetable path stays as a
  fallback for hosts where decoding is unavailable.
- `engine/audio/midi_source.lua` turns the rendered audio into a looping
  `love.Source` and caches it per file; the loaded soundfont and its decoded
  samples are shared across all tracks.
- `src/data/biomes.lua` maps each biome to its `.mid` file with `music_file`.

Editing or replacing a `.mid` file changes what plays in game, with no
pre-render step. Replacing `voice-crystal.sf3` changes the instrument sound
used at runtime.

| Biome | Track key | MIDI source |
| --- | --- | --- |
| Meadow | `meadow` | `meadow.mid` |
| Desert (sand) | `desert` | `SoffQoffWord - Glide Toward The Sky [Life V1].mid` |
| Tundra | `tundra` | `tundra.mid` |
| Wetland | `wetland` | `wetland.mid` |
| Rockland | `rockland` | `rockland.mid` |

The `.ogg` files with the same track keys are pre-rendered fallbacks: if a
MIDI file cannot be parsed or synthesized, `engine/assets.lua` loads the
matching `.ogg` instead. They were rendered with the included
`voice-crystal.sf3` soundfont using FluidSynth.
