# Roadmap — Future Sequencer Modes & Ideas

Ideas to explore beyond the current **V17** Native MPC 16-Step Sequencer (`STEP`) and Grid Sequencer (`DSEQ` / `MSEQ` / `PSEQ`), tailored to the **Akai Fire (16×4 pads, 4 touch knobs, OLED)** paired with **MPC Live (MPC 3.11.0+)**.

---

## MPC 3.11 `events` API Notes & Constraints

Custom Lua sequencer modes can write real, sample-accurate MIDI and automation events directly into the selected clip or current sequence via `mpc.clipMatrix.selectedClip.events` / `mpc.currentSequence.events`:

- **Available operations**: `CreateNoteEvent(note, timeCode, velocity, length, probability)`, `DeleteEvent`, `MoveEvent` (micro-timing / strum), `SetNote`, `SetNoteVelocity`, `SetNoteRatchet` (`1–8`), `SetEventStart` / `SetEventEnd` (gate & legato/slide), plus `CreateTrackAutomationEvent`, `CreateProgramAutomationEvent`, and `CreateInstrumentAutomationEvent`.
- **Key constraint**: MPC 3.11 has no general note-list getter (e.g., no `GetNoteEvents()`), so a script can only track/edit events **it created**.
  - **Practical split**: Keep **Native MPC Step Seq** for editing pre-existing recorded patterns, and use a **custom Lua sequencer mode** (toggled on `STEP`) for generating new polyrhythmic, Euclidean, ratchet/probability, chord, and mod-lane patterns that remain permanently saved as normal MPC MIDI notes visible in **Grid View**.
- **Track-type awareness**: `mpc.tracks.currentTrack.Type.value` exposes `"Drum"`, `"Keygroup"`, `"Clip"`, `"Plugin"`, `"MIDI"`, `"CV"`, `"Audio"`, etc., so a single toggled creative sequencer mode can automatically adapt its grid layout to the active track type.

---

## 1. Track-Type-Aware Creative Sequencer (`STEP` Toggle) — ✅ Implemented in V10

Toggles **`STEP`** between **Native MPC Step Seq (Orange)** and **Creative Lua Sequencer (Red)**, automatically adapting to the selected track and opening **Grid View** (with Hold-Step 4-knob p-locks & Hold-Step + Tap MPC Live Pad capture):

### On `"Drum"` Tracks — 4-Lane Polyrhythmic Drum Sequencer *(SQ-64 / OXI Multitrack / Hapax style)*
- **Grid**: All **4 rows = 4 simultaneous drum pads** across 16 steps (e.g., Kick / Snare / Closed Hat / Open Hat, or any 4 assignable pads) — zero `Main Mode` screen flashing.
- **Per-lane polymetric length (`1–16`)**: `SHIFT` + step sets that lane's loop length independently (e.g., 5-step rimshot or 7-step hat against a 16-step kick), tiled cleanly across the clip/bar.
- **Hold-step parameter locks (4 Fire knobs)**:
  - **Knob 1**: Velocity
  - **Knob 2**: Probability (`0–100%`)
  - **Knob 3**: Ratchet (`1–8` rolls)
  - **Knob 4**: Micro-timing nudge (`MoveEvent`) or Gate length

### On `"Plugin"` / `"Keygroup"` / `"MIDI"` / `"CV"` Tracks — Polyphonic Melodic & Chord Sequencer *(OXI One Chord / Mono / TB-303 style)*
- **Row 1**: 16-step Gate / Trigger strip (hold a step to edit with the 4 knobs).
- **Row 2**: Scale degree / Chord root picker (locked to selectable scales: Minor, Major, Dorian, Phrygian, Pentatonic, etc.).
- **Row 3**: Voicing / Inversion / Octave selector (or **Slide / Legato** extending note end slightly past the next step for acid basslines).
- **Row 4**: Velocity / Probability / Gate meter.
- **4 Knobs (held step or track default)**: Voicing / Chord Type · Strum micro-timing · Gate length · Probability.
- **Hybrid custom-chord capture**: **Hold a step on the Fire + tap up to N pads on the MPC Live** (in Main/Pad Perform mode) to stamp arbitrary polyphonic chords at played velocity onto that step.
- **One-button Mutate / Generate**: Instant basslines or chord progressions written straight into the clip.

---

## 2. Euclidean Groove Generator *(OXI One / Hapax / Torso T-1 style)*

Fast, playable generative rhythm engine writing real editable MIDI notes into MPC's clip:

- **Grid**: 4 independent drum/percussion lanes showing the live Euclidean hit pattern + playhead.
- **4 Knobs (for the selected row)**:
  - **Knob 1**: Hits / Pulses (`0–16`)
  - **Knob 2**: Steps / Length (`1–16`)
  - **Knob 3**: Rotation / Phase (`0–15`)
  - **Knob 4**: Probability / Accent spread
- **`SOLO 1–4`**: Select active row (`SHIFT`: mutate/randomize or clear lane). Turning any knob regenerates clip events live as it loops.

---

## 3. Fire + MPC Live Hardware-Combo Mode *(Unique to This Setup)*

Leverages having **two physical surfaces** simultaneously:

- Keep the **MPC Live** in **Grid View** or **Main Mode** so its 16 large velocity-sensitive pads stay live.
- Use the **Akai Fire** as a dedicated 16-step strip + step editor: **hold Step `1–16` on the Fire and tap a pad on the MPC Live** to stamp that drum sound (or chord!) at played velocity directly onto that step with zero screen switching or flashing.
- Pair the 4 Fire touch knobs directly with **`mpc.sequencer.arpeggiator`** controls (`Action`, `Variation 0–8`, `Octaves`, `Accent/Non-Accent Probability`, `Note Length`, `Swing`).

---

## 4. Stepped Automation / Mod-Lane Sequencer *(Elektron / Hapax / OXI Mod Lanes style)*

- Uses `CreateTrackAutomationEvent` / `CreateInstrumentAutomationEvent` to paint **16-step quantized parameter locks** (filter cutoff, resonance, send throws, pan jumps) directly into the clip alongside your note pattern.

---

## 5. Zero-Flash Step Sequencer `Pad Sel` — ✅ Implemented in V17

- Uses **`mpc.controlSurface.fKey4` (`PAD SEL`)** directly on the active bank (`fKey1..fKey6` map to `TC`, `BAR-`, `BAR+`, `PAD SEL`, `PAD-`, `PAD+` on MPC's Step Sequencer screen), eliminating the `Main Mode` flash without fragile `mpc.tui` touchscreen coordinate clicking. Cross-bank picks (`B–H`) still use the fast `Main Mode` hop fallback.

## 6. Optional 2-Way Clip Bridge Note Sync — ✅ Implemented in V17

- Optional ARMv7 helper (`native/clipbridge_lua.so`) loaded via `package.loadlib()` connects asynchronously on a background `pthread` to **[mpc-clip-bridge](https://github.com/stampman3000-jpg/mpc-clip-bridge)** (`/run/mpc-ext.sock`, protocol v2) so Grid Sequencer (`DSEQ*` / `MSEQ*` / `PSEQ*`) reads and edits pre-existing MPC clip notes when installed, and silently stays in pure-Lua mode when absent.

---

## How Hardware Sequencers Handle Polyphony on Compact Grids

| Sequencer | Approach to Polyphony | Trade-off on a 16×4 Grid (Akai Fire) |
| --- | --- | --- |
| **OXI One** | Dedicated **Chord Mode** (1 step = root + voicing + inversion + spread/strum) & **Poly Mode** (per-step note stacks via hold-step) | **Best primary fit**: maps cleanly to 4 rows + 4 knobs |
| **Squarp Hapax** | Compact 16×8 piano roll with vertical scrolling + chord/isomorphic views & hold-step editing | Only 4 vertical rows on Fire makes raw piano-roll scrolling cramped |
| **Korg SQ-64** | 16-step row + hold-step chord entry (up to 8 notes per step) on a separate keyboard/pitch view | Great inspiration for **Hold-Step + Tap MPC Pads** |
| **Elektron (Digitakt / Digitone / Syntakt)** | **Trig + Note Stack**: hold a step, enter up to 4 notes/chords + shared p-locks (velocity, length, micro-timing, probability) | Very fast on hardware when paired with MPC Live's 16 pads |
| **Synthstrom Deluge** | Full scrollable X/Y piano roll across a large pad matrix | Better suited to 16×8+ grids than Fire's 16×4 matrix |

**Recommended direction for Fire + MPC Live:** Combine **OXI One-style Chord/Scale-Degree entry** (fast with one hand directly on the Fire's 16×4 grid) with **Elektron / SQ-64-style Hold-Step + Tap MPC Live Pads** (arbitrary polyphonic chords & velocity capture using the MPC's own 16 pads).

---

## Known MPC 3.11 Limitations & Future Re-enables

- **Clip Matrix aperture outline box (`C.ENABLE_APERTURE_OVERLAY = false`):** Pure-Lua default is off because MPC 3.11.0 hits a `SIGSEGV` when `akaiFire.clipMatrixAperture.Show()` is called on a reloaded script instance after toggling **Unverified Controller Scripts** OFF/ON in Preferences. When `native/clipbridge_lua.so` is installed, `fire_cb_is_first_load` automatically enables the outline box on Load #1 (fresh boot / `systemctl restart acvs`) and skips it on hot-reload Load #2+. Re-enable full-time in pure Lua once Akai fixes aperture teardown across script reloads.
