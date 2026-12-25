# Akai Fire Controller Script for MPC Live (MPC 3.11.0+)

Streamlined **Akai Force + MPC Live III / MPC X companion** script for the **Akai Fire** USB controller (`FL STUDIO FIRE`, Scripting Interface v1.0) running on **MPC 3.11.0+**.

For an interactive visual diagram of every mode, knob bank, LED state, OLED layout, and workflow, open **[docs.html](docs.html)** in a browser.

## Files

| File | Purpose |
| --- | --- |
| `akaiFire.ini` | MPC 3.11 controller manifest (`FL STUDIO FIRE`, `scriptVersion=1.0`) |
| `akaiFire.lua` | Controller script (current banner: **`FIRE READY V13`**) |
| `docs.html` | Self-contained interactive HTML visual guide & hardware inspector |
| `ROADMAP.md` | Future sequencer mode ideas (polyrhythm, polyphony/chords, Euclidean, mod lanes) |
| `tools/validate_script.py` | Local static validator (API allowlist, `MAXVARS`, symbol checks, OLED math) |
| `tools/check_controller_script.py` | Official inMusic strict validator (symlink into `tools/mpc-sdk`) |

## Installation & Safe Reloading

1. Copy **`akaiFire.ini`** and **`akaiFire.lua`** to **`Internal/MIDI Control/`** (or `[SD/SATA]/MIDI Control/`) on your MPC Live.
2. On the MPC Live, open **Preferences → MIDI/Sync** and enable **Unverified Controller Scripts**.
3. Connect the Akai Fire via USB. The OLED displays **`FIRE READY V13`** on load.

> **Known MPC 3.11.0 firmware quirk:** On Gen 1 MPC Live, toggling **Unverified Controller Scripts** OFF/ON in Preferences to hot-reload a script can crash MPC 3.11.0 (even with the Fire unplugged and zero `:listen` hooks). After copying an updated script, rebooting—or continuing after MPC's crash recovery—loads the new version cleanly.

## 4 Mode Buttons / 6 Streamlined Modes

| Button | Tap Action | `SHIFT` + Button | `ALT` + Button |
| --- | --- | --- | --- |
| **PERFORM** | Toggle **Clip Matrix** (Orange) ↔ **Track Control** (Red) | Toggle Normal ↔ Master Matrix | Arrange |
| **STEP** | Toggle **Native 16-Step Seq** (Orange) ↔ **Track-Aware Creative Seq** (Red) | Grid View | Track Mute |
| **DRUM** | **64-Pad Virtual Pads** (Orange) | Pad Mixer | Pad Mute |
| **NOTE** | Toggle **Isomorphic 4ths** (Orange) ↔ **2-Octave Piano** (Red) | Track Edit | Pad Perform |

### PERFORM — Clip Matrix (Orange) & Track Control (Red)

- **Clip Matrix** (16×4 launch grid):
  - Auto-jumps the MPC screen to **Clip Matrix**; tapping **PERFORM** while on another screen returns to **Clip Matrix** first before toggling to **Track Control**.
  - **Tap Pad**: Launch clip. **`ALT` + Pad**: Select clip & track. **`SHIFT + ALT` + Pad**: Create / delete clip.
  - **`Hold REC` + Pad**: Arm & queue/start **Overdub** (`+ SHIFT` = **Record**).
  - **`Hold STOP` + Pad**: Stop all clips on that track.
  - **`SOLO 1–4`**: Launch scene (`SHIFT`: select scene; `ALT`: Insert Row & Capture).
  - **`PAT ▲/▼`**: Scroll scenes (`SHIFT`: bank by 4). **`GRID ◄/►`**: Scroll tracks (`SHIFT`: bank by 16).
- **Track Control** (16 visible normal tracks):
  - **Row 1**: Select Track · **Row 2**: Mute · **Row 3**: Solo · **Row 4**: Rec Arm
  - **`ALT` + Pad**: Stop that track's clips.
  - **`SOLO 1–4`**: Stop All Clips / Unmute All / Unsolo All / Disarm All (visible 16 tracks).
  - **`PAT ▲/▼`**: Still scrolls scenes (`SHIFT`: bank by 4). **`GRID ◄/►`**: Scroll tracks (`SHIFT`: bank by 16).

### STEP — Native MPC 16-Step Sequencer (Orange)

Auto-opens MPC's **Step Sequencer** screen on entry, stays locked on **Step Sequencer** even during `REC`/`OVERDUB`, and restores your previous screen on exit.

- **Row 1 (Steps 1–16)**: Toggles steps left-to-right (non-mirrored) using `pads.Press(1..16, vel)` / `Release(1..16)` at the velocity picked on Row 4. Keep MPC Step Sequencer velocity on *As Played* with Full Level off to hear velocity levels. Mirrors live MPC physical pad colours.
- **Row 2 (Always-On Pad Select)**: Selects the drum pad (`A01–H16`) via a fast `Main Mode` hop that preserves your active step page bank. Auditions at the **current velocity set on Row 4** (`ALT` + Row 2 selects silently at `1%`). During `REC`/`OVERDUB` it safely calls `RecordOff()` before selecting and restores `Record()` / `Overdub()` after returning so zero ghost notes are recorded. On Drum tracks, the active white LED follows `currentInstrument.Index`.
- **Row 3 (Track Select)**: Select Track (`1–16`).
- **Row 4 (Velocity Bar)**: 16-level **Step Velocity Bar** (`6%–100%`; bright white = active level, blue → green → amber → red gradient below).
- **`GRID ◄/►`**: Step through MPC Step Sequencer banks **`A–H`** (`CurrentBank`, matching the `< >` arrows next to *Time Div*; `SHIFT`: bank tracks by 16).
- **`PAT ▲/▼`**: Prev / Next Row 2 Drum Bank (`A–H`).
- **`SOLO 1–4`**: **Undo / Redo / Toggle Loop / Toggle TC** (`SHIFT + SOLO 1–4`: set TC division `1/8`, `1/16`, `1/16T`, `1/32`). *(MPC 3.11 has no API for the touchscreen `Bar -/+` page buttons; use Red `STEP` / `DSEQ`/`PSEQ` for 4-bar paging.)*

> **Note on MPC's touchscreen `Pad Sel` button:** MPC 3.11 does not expose a direct Lua API to toggle the Step Sequencer's on-screen `Pad Sel` button (`mpc.stepSequencerControl` has no members and `currentInstrument.Index` is read-only), and Gen 1 MPC Live has no physical `F1–F6` keys—hence the fast `Main Mode` hop used on Row 2.

### STEP (Toggle, Red) — Track-Aware Creative Sequencer (`DSEQ` / `PSEQ`)

Tap **`STEP`** a second time to switch to the custom Lua sequencer that writes real, sample-accurate MPC MIDI events (visible live in **Grid View**) and automatically adapts to the selected track type:

- **On `Drum` tracks (`DSEQ` — 16-Lane, 4-Bar Polyrhythmic Drum Sequencer)**:
  - **4 visible rows** show 4 lanes at a time out of **16 lanes** (defaulting to `A01–A16`, zero `Main Mode` flash), across **4 bars (64 steps)**. Any lane can be reassigned across `A01–H16` with `SELECT` or Hold-Step + MPC Live Pad.
  - **`SHIFT` + Pad**: Set that lane's independent polymetric loop length (`1–64`; tap again to return to `AUTO`).
  - **`ALT` + Pad**: Toggle accent velocity (`100%` ↔ `55%`).
  - **Hold Step + 4 Fire Knobs**: Velocity (`5–100%`) · Probability (`10–100%`) · Ratchet (`x1–x8`) · Micro-timing Nudge (`-60..+60` ticks).
  - **Hold Step + Tap MPC Live Pad**: Assigns that drum pad to the lane and captures your live MPC pad velocity.
  - **`SOLO 1–4`**: Select active lane in the visible window (`SHIFT`: clear lane · `ALT`: cycle Euclidean fill `4/5/7/8/11/16` on active bar/length).
  - **`GRID ◄/►`**: Page left/right across **Bars `1–4`** (`S1–16` … `S49–64`; `SHIFT`: step resolution `1/8` / `1/16` / `1/32`). **`PAT ▲/▼`**: Explicit 4-lane pages (`▲` = higher page, `▼` = lower page: `P1 L1–4` → `P2 L5–8` → `P3 L9–12` → `P4 L13–16`; `SHIFT`: rotate active lane).
- **On `Plugin` / `Keygroup` / `MIDI` / `CV` tracks (`PSEQ` — 4-Bar Polyphonic Melodic & Chord Sequencer)**:
  - **Row 1**: 16 steps of the active bar (`SHIFT`: loop length `1–64` / `AUTO` · `ALT`: toggle `115%` legato slide).
  - **Row 2**: 16 scale-locked degrees (edits held step, or sets brush degree).
  - **Row 3**: Chord & Scale controls (see **Row 3 Pad Key** below).
  - **Row 4**: 16-level Velocity Bar (`6%–100%`).
  - **Hold Row 1 Step + 4 Fire Knobs**: Voicing (`1–8`) · Strum (`0–60` ticks) · Gate (`25–400%`) · Probability (`10–100%`).
  - **Hold Row 1 Step + Tap 1–6 MPC Live Pads**: Stamps arbitrary custom polyphonic chords at played velocity onto that step.
  - **`SOLO 1–4`**: Gate preset (`50/90/115/200%`) / Strum preset (`0/15/30/50t`) / Loop (`SHIFT`: clear) / Mutate (`SHIFT`: rotate +1).
  - **`GRID ◄/►`**: Page left/right across **Bars `1–4`** (`S1–16` … `S49–64`; `SHIFT`: step resolution `1/8` / `1/16` / `1/32`). **`PAT ▲/▼`**: Octave (`SHIFT`: root semitone).

**`PSEQ` Row 3 Pad Key (left → right, pads 1–16):**

| Pad(s) | Label | Meaning |
| --- | --- | --- |
| `1–8` | `1`, `P5`, `TR`, `7`, `9`, `S2`, `S4`, `D2` | Chord voicing: Single Note, Power 5th, Triad, 7th, 9th, Sus2, Sus4, Drop-2 |
| `9–11` | `I0`, `I1`, `I2` | Chord inversion: Root position (`0`), 1st (`1`), 2nd (`2`) |
| `12–13` | `O-`, `O+` | Octave down / up (`1–6`; edits held step or brush) |
| `14` | `RT` | **Scale Root** — cycles `C → C# → D → … → B` across the pattern |
| `15` | `SC` | **Scale Type** — cycles `Minor`, `Major`, `Dorian`, `Phryg` (Phrygian), `PentMn` (Pentatonic Minor), `Chrom` (Chromatic) |
| `16` | `MUT` | **Mutate** — generates a new scale-locked pattern on the active bar |

*Note: MPC 3.11's `events` API creates/edits/deletes notes written by the script, without reading back pre-existing hand-recorded notes. Use **Native Step Seq (Orange)** to edit existing patterns and **Creative Seq (Red)** to build new polyrhythmic, probability/ratchet, Euclidean, or chord patterns.*

### DRUM — 64-Pad Virtual Pads (Orange)

- Four side-by-side 4×4 MPC pad banks (`A–D` or `E–H`), direct low-latency virtual pad mapping mirroring live MPC kit colours.
- **`SOLO 1–4`**: Select active bank inside the visible group.
- **`PAT ▲/▼`**: Switch `A–D` ↔ `E–H`. **`GRID ◄/►`**: Prev / Next bank (`A–H`).

### NOTE — Isomorphic 4ths (Orange) / 2-Octave Stacked Piano (Red)

Both layouts start at `A01` (lowest register) and play bottom-to-top via direct virtual pad mapping.

- **Isomorphic 4ths**: Row step `+5` semitones across 4 rows.
- **2-Octave Stacked Piano**: Bottom 2 rows = lower octave (white/black rows), top 2 rows = upper octave; gap pads are muted.
- **`PAT ▲/▼`**: ±12 semitones (`SHIFT`: ±1 semitone). **`GRID ◄/►`**: ±12 semitones (`SHIFT`: MPC `Oct -` / `Oct +`).
- **`SOLO 1–4`**: Stop Track Clips / Mute / Solo / Rec Arm (`SHIFT`: 4 quick note-range pages).

## 4 Touch-Sensitive Knobs & 3 Knob Modes

Capacitive touch updates the OLED immediately with the parameter name and live value. Hold **`SHIFT`** while turning for fine adjustment.

- **`BANK`**: Cycle Q-Link banks `1–4` → `5–8` → `9–12` → `13–16` (or snap back to Q-Links from either mix mode).
- **`ALT + BANK`**: Cycle **Q-Links** → **Track Mix** → **Pad/Layer Mix**.
  - **Track Mix**: Selected track Volume / Pan / Send 1 / Send 2 (`ALT`: Send 3 / Send 4).
  - **Pad/Layer Mix**: Current pad/instrument Volume & Pan + current track Volume & Pan.
- **`SHIFT + BANK`**: Toggle Clip Matrix aperture **Follow TUI** on/off.

## Global MPC X / Live III Shortcuts, Transport & Encoder

| Control | Tap | `SHIFT` | `ALT` | `SHIFT + ALT` |
| --- | --- | --- | --- | --- |
| **PLAY** | Play / Pause | Play from Start | Toggle Loop | — |
| **STOP** | Stop (or Jump to Start); *Hold + Clip* = Stop Track Clips | Stop All Clips | Cycle Global Automation | — |
| **REC** | Overdub-first toggle; *Hold + Clip* = Overdub Clip | Record toggle; *Hold + Clip* = Record Clip | Toggle Arp / Note Repeat | Cycle Arp Action |
| **PAT / SONG** | Metronome toggle; *Hold + SELECT* = BPM (`SHIFT`: 0.1 BPM) | Undo | Redo | Toggle TC |
| **BROWSER** | Toggle Browser (restores previous screen) | Sounds | Track Mixer ↔ Pad Mixer | Sample Edit |
| **GRID ◄ / ►** | Mode-specific (see above) | Mode-specific | Prev / Next Track | — |
| **PAT ▲ / ▼** | Mode-specific (see above) | Mode-specific | Prev / Next Plugin Preset (OLED readout) | — |
| **SELECT (Press)** | Data Dial Press | Tap Tempo | Jump to Clip Matrix | — |

**SELECT Encoder (Rotate):**
- **Hold `PAT / SONG` + Rotate**: Adjust BPM (`1.0` BPM steps; `SHIFT`: `0.1` BPM).
- **While `ALT` held / Popup open / Browser open**: MPC Data Dial twist.
- **PERFORM**: Prev / Next Track (`SHIFT`: scroll scenes).
- **STEP (Orange)**: Drum Bank `A–H` (`SHIFT`: Step Sequencer bank `A–H`).
- **STEP (Red)**: Drum `padIdx` (`SHIFT`: lane length `1–16`) · Poly scale type (`SHIFT`: root note `C–B`).
- **DRUM**: Pad Bank `A–H` (`SHIFT`: toggle `A–D` ↔ `E–H`).
- **NOTE**: ±12 semitones (`SHIFT`: ±1 semitone).

## OLED Display (128×64)

- **Row 0**: Active mode + transport icon (`>`, `R`, `O`) + BPM
- **Row 1**: Current track number & name (or 1.5s notification banner)
- **Row 2**: Knob mode / bank + active parameter name (`[FINE]` / `MIX S3/4` indicators)
- **Row 3**: Active parameter value (or contextual mode footer: lane/bank/velocity or clip aperture range)

## Validation

Run both validators from the repository root after editing `akaiFire.lua` or `akaiFire.ini`:

```bash
python3 tools/check_controller_script.py --strict akaiFire.ini
python3 tools/validate_script.py
```
