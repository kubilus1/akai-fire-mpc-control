# Akai Fire Controller Script for MPC (MPC 3.11.0+)

Custom controller script for using an **Akai Fire** USB controller (`FL STUDIO FIRE`, Scripting Interface v1.0) with **any MPC running MPC 3.11.0+**, bringing clip launching, step/grid sequencing, 64-pad drumming, melodic play, and Q-Link/mix control inspired by the Akai Force, MPC X, and MPC Live III workflows.

For an interactive visual diagram of every mode, knob bank, LED state, OLED layout, and workflow, open the **[live guide on GitHub Pages](https://kubilus1.github.io/akai-fire-mpc-control/)** (or local **[docs.html](docs.html)** in a browser).

> **Compatibility:** Designed to work with any MPC running **MPC 3.11.0+**. Tested on hardware so far on an original **MPC Live I (Gen 1)**; the optional prebuilt `native/clipbridge_lua.so` helper targets Gen 1 (`armv7`).
>
> **Use at your own risk:** This is an unofficial community project provided as-is, without warranty of any kind, and is not affiliated with Akai Professional or inMusic. Back up your projects before installing custom scripts or optional addins.

## Files

| File | Purpose |
| --- | --- |
| `akaiFire.ini` | MPC 3.11 controller manifest (`FL STUDIO FIRE`, `scriptVersion=1.0`) |
| `akaiFire.lua` | Controller script (current banner: **`FIRE READY V18`**) |
| `native/` | Optional ARMv7 native helper (`clipbridge_lua.c`, `build.sh`, `test_bridge.py`, `clipbridge_lua.so`) for 2-way **MPC Clip Bridge** note sync |
| `docs.html` | Self-contained interactive HTML visual guide & hardware inspector |
| `ROADMAP.md` | Future sequencer mode ideas (polyrhythm, polyphony/chords, Euclidean, mod lanes) |
| `tools/validate_script.py` | Local static validator (API allowlist, `MAXVARS`, symbol checks, OLED math) |
| `tools/check_controller_script.py` | Official inMusic strict validator (symlink into `tools/mpc-sdk`) |

## Quick Start & Installation

1. Download **`akaiFire.ini`** and **`akaiFire.lua`** from the [repository](https://github.com/kubilus1/akai-fire-mpc-control) (or clone it).
2. Copy both files into your MPC's **`MPC Documents/Devices/`** folder (see **Install Paths by Device** below).
3. On your MPC, open **Preferences → Enhancements** and enable **Unverified Controller Scripts**.
4. Connect the Akai Fire via USB. The OLED displays **`FIRE READY V18`** (and MPC flashes a ready toast once popups close).
5. Quick tour: **`PERFORM`** (Clip Matrix ↔ Track Control) · **`SELECT`** (Prev/Next Track) · **`STEP` ×2** (Grid Seq) · **`BANK`** (4 Knob Modes).

### Install Paths by Device

Keep `akaiFire.ini`, `akaiFire.lua`, and optional `clipbridge_lua.so` in the **same folder** — exact mount paths differ across MPC models and transfer methods:

- **USB Drive / Controller Mode (any MPC):** `<Internal or SD/SATA>/MPC Documents/Devices/`
- **SSH — Gen 1 MPC Live / One / X:** `/sdcard/MPC Documents/Devices/` *(hardware-verified on MPC Live I)*
- **SSH — Newer MPCs (NVMe / SATA / UserData):** `/nvme/MPC Documents/Devices/`, `/storage/MPC Documents/Devices/`, or `/data/UserData/MPC Documents/Devices/`
- **MPC Desktop:** `~/Documents/MPC Documents/Devices/` (macOS) or `Documents\MPC Documents\Devices\` (Windows)

> **Optional native helper (`native/clipbridge_lua.so`):** The script works 100% standalone with zero extra installs. Placing `native/clipbridge_lua.so` next to `akaiFire.lua` enables controller-agnostic external MIDI keyboard Hold-Step chord capture (via ALSA Sequencer, even without the daemon), auto-enables the Clip Matrix outline box on Load #1, and — when paired with **[mpc-clip-bridge](https://github.com/stampman3000-jpg/mpc-clip-bridge)** v1.5.0+ — adds live 2-way reading & editing of pre-existing MPC notes inside **Grid Sequencer (`DSEQ*` / `MSEQ*` / `PSEQ*`)**.

When updating to a newer version, replace the files in your `Devices/` folder and reboot the MPC (or run `systemctl restart acvs` over SSH). For hot-reloading without rebooting during development, see **Development, Validation & Hot-Reload Testing** below.

## 4 Mode Buttons / 6 Streamlined Modes

| Button | Tap Action | `SHIFT` + Button | `ALT` + Button |
| --- | --- | --- | --- |
| **PERFORM** | Toggle **Clip Matrix** (Orange) ↔ **Track Control** (Red) | Toggle Normal ↔ Master Matrix | Arrange |
| **STEP** | Toggle **Step Sequencer** (Orange) ↔ **Grid Sequencer `DSEQ` / `MSEQ`** (Red; **`SHIFT+ALT+STEP`**: Chord `PSEQ`) | Grid View | Track Mute |
| **DRUM** | Toggle **64-Pad Virtual Pads** (Orange) ↔ **Live Perf Hub `DPRF` 8+8 / `ARPP`** (Red; **`SHIFT+ALT+DRUM`**: **Main Mode**) | Pad Mixer | Pad Mute |
| **NOTE** | Toggle **Isomorphic 4ths** (Orange) ↔ **2-Octave Piano** (Red; Drum tracks auto-show **`DPRF`**) | Track Edit | Pad Perform |

### PERFORM — Clip Matrix (Orange) & Track Control (Red)

- **Clip Matrix** (16×4 launch grid):
  - Auto-jumps the MPC screen to **Clip Matrix**; tapping **PERFORM** while on another screen returns to **Clip Matrix** first before toggling to **Track Control**.
  - **Tap Pad**: Launch clip. **`ALT` + Pad**: Select clip & track. **`SHIFT + ALT` + Pad**: Create / delete clip. **Tap Row 1 `+` pad** (dim white pad right after last active track): Open **New Track** popup (falls back to creating a Drum track; **`SHIFT`**: Plugin, **`ALT`**: Keygroup, **`SHIFT + ALT`**: Audio).
  - **`Hold REC` + Pad**: Arm & queue/start **Overdub** (`+ SHIFT` = **Record**).
  - **`Hold STOP` + Pad**: Stop all clips on that track.
  - **`SOLO 1–4` (4 round left-side buttons)**: **Launch entire row / scene** (`SHIFT`: select row; `ALT`: Insert Row & Capture).
  - **`PAT ▲/▼`**: Scroll scenes, keeping all 4 Fire rows visible on the MPC screen (`SHIFT`: bank by 4). **`GRID ◄/►`**: Pan the 8-column MPC screen window across the Fire's 16 tracks first, then scroll both together (`SHIFT`: jump by 8 tracks).
- **Track Control** (16 visible normal tracks):
  - **Row 1**: Select Track (moves `RecArm` along automatically when exactly one track is armed; dim white **`+` pad** after last active track adds a track) · **Row 2**: Mute · **Row 3**: Solo · **Row 4**: Rec Arm
  - **`ALT` + Pad**: Stop that track's clips.
  - **`SOLO 1–4`**: Stop All Clips / Unmute All / Unsolo All / Disarm All (visible 16 tracks).
  - **`PAT ▲/▼`**: Still scrolls scenes, keeping all 4 Fire rows visible on screen (`SHIFT`: bank by 4). **`GRID ◄/►`**: Pans the 8-column screen window across Fire's 16 tracks first, then scrolls both (`SHIFT`: jump by 8 tracks).

### STEP — Native MPC 16-Step Sequencer (Orange)

Auto-opens MPC's **Step Sequencer** screen on entry, stays locked on **Step Sequencer** even during `REC`/`OVERDUB`, and restores your previous screen on exit.

- **Row 1 (Steps 1–16)**: Toggles steps left-to-right (non-mirrored) using `pads.Press(1..16, vel)` / `Release(1..16)` at the velocity picked on Row 4. Keep MPC Step Sequencer velocity on *As Played* with Full Level off to hear velocity levels. Mirrors live MPC physical pad colours.
- **Row 2 (Always-On Pad Select)**: Uses **zero-flash `fKey4` (`PAD SEL`)** on the active MPC pad bank so the screen never flashes to `Main Mode`, and falls back seamlessly to a fast `Main Mode` hop when picking pads in a different bank (`A–H`). Auditions at the **current velocity set on Row 4** (`ALT` + Row 2 selects silently at `1%`). During `REC`/`OVERDUB` it safely calls `RecordOff()` before selecting and restores `Record()` / `Overdub()` after returning so zero ghost notes are recorded. On Drum tracks, the active white LED follows `currentInstrument.Index`.
- **Row 3 (Track Select)**: Select Track (`1–16`, auto-following single `RecArm`).
- **Row 4 (Velocity Bar)**: 16-level **Step Velocity Bar** (`6%–100%`; bright white = active level, blue → green → amber → red gradient below).
- **`GRID ◄/►`**: **`BAR -` / `BAR +`** (`fKey2` / `fKey3`). **`SHIFT + GRID ◄/►`**: Step through MPC Step Sequencer banks **`A–H`** (`CurrentBank`, matching the `< >` arrows next to *Time Div*).
- **`PAT ▲/▼`**: Prev / Next Row 2 Drum Bank (`A–H`). **`SHIFT + PAT ▲/▼`**: **`PAD -` / `PAD +`** (`fKey5` / `fKey6`).
- **`SOLO 1–4`**: **`STEP <` / `STEP >` / Toggle Loop / Toggle TC** (`STEP < / >` steps banks `A–H` next to *Time Div*).
  - **`SHIFT + SOLO 1–4`**: TC division `1/8`, `1/16`, `1/16T`, `1/32`.
  - **`ALT + SOLO 1–4`**: **`PAD -` / `PAD +` / Undo / Redo** (`fKey5`/`fKey6` + Undo/Redo).

> **Step Sequencer softkeys (`fKey1–fKey6`):** On MPC's Step Sequencer screen, `fKey1..fKey6` map directly to **`TC`, `BAR-`, `BAR+`, `PAD SEL`, `PAD-`, `PAD+`** — giving native bar paging, pad stepping, and zero-flash same-bank lane selection without touchscreen coordinate hacks.

### STEP (Toggle, Red) — Grid Sequencer (`DSEQ` / `MSEQ` / `PSEQ`)

Tap **`STEP`** a second time to switch to the **Grid Sequencer**, which writes real, sample-accurate MPC MIDI events directly into **Grid View** and automatically adapts to the selected track type. On non-Drum tracks, **`SHIFT + ALT + STEP`** toggles between the default **Piano-Roll Grid (`MSEQ`)** and the **Chord Sequencer (`PSEQ`)**.

- **On `Drum` tracks (`DSEQ` — 128-Pad Drum Grid Sequencer, sparse storage up to 256+ bars)**:
  - **Fixed screen-matched order** across all **128 drum pads (`A01–H16`, 32 pages of 4)**: bottom row (`SOLO 4`) = lowest pad (`A01` on `P1`), top row (`SOLO 1`) = highest pad (`A04` on `P1`), matching MPC's on-screen **Grid View** bottom-to-top. Zero `Main Mode` flash.
  - **`SHIFT` + Pad**: Set that lane's independent polymetric loop length (`1–8192`; tap again to return to `AUTO`).
  - **`ALT` + Pad**: Toggle accent velocity (`100%` ↔ `55%`).
  - **Hold Step + 4 Fire Knobs**: Velocity (`5–100%`) · Probability (`10–100%`) · Ratchet (`x1–x8`) · Micro-timing Nudge (`-60..+60` ticks).
  - **Hold Step + Tap MPC Live Pad**: Captures your live MPC pad velocity onto that step (lanes stay in fixed screen order).
  - **`SOLO 1–4`**: Select visible lane (`SHIFT`: clear lane · `ALT`: cycle Euclidean fill `4/5/7/8/11/16` on active bar/length).
  - **`GRID ◄/►`**: Page left/right across the full clip/sequence length (up to **256+ bars / 8,192 steps**; `SHIFT`: step resolution `1/8` / `1/16` / `1/32`). **`PAT ▲/▼`**: Explicit 4-pad pages (`▲` = higher page, `▼` = lower page: `P1 A01–A04` → `P2 A05–A08` → … → `P32 H13–H16`; `SHIFT`: rotate active lane; `SHIFT + SELECT`: lane length).
- **On `Plugin` / `Keygroup` / `MIDI` / `CV` tracks — Default: Piano-Roll Grid (`MSEQ`, Middle C start)**:
  - **Fixed screen-matched chromatic order** across **MIDI `0–127` (`C-2..G8`, 32 pages of 4)**, starting at **Middle C (`P16 C3–D#3`, `C3` on the bottom row)**. Color-coded: **`C` roots = Blue**, **sharps = Purple**, **naturals = Teal**.
  - **Same intuitive controls as `DSEQ`**: `GRID ◄/►` pages across the full clip/sequence length (up to **256+ bars / 8,192 steps**; `SHIFT`: `1/8 · 1/16 · 1/32`), `PAT ▲/▼` pages 4 chromatic notes (`▲` higher, `▼` lower; `SHIFT`: rotate; `SHIFT + SELECT`: length), `SHIFT + Pad` sets polymetric length (`1–8192` / `AUTO`), **`ALT + Pad`** toggles `115%` legato slide (amber tint), **Hold Step + 4 Fire Knobs** = Velocity · Probability · **Gate (`25–400%`)** · Nudge, **Hold Step + MPC Live Pad** (or **any external USB / DIN MIDI keyboard** when `clipbridge_lua.so` is present) stamps played notes/chords at played velocity, `SOLO 1–4` selects lane (`SHIFT`: clear · `ALT`: Euclidean).
- **On `Plugin` / `Keygroup` / `MIDI` / `CV` tracks — Chord Sequencer (`PSEQ`, press `SHIFT + ALT + STEP`)**:
  - **Row 1**: 16 steps of the active bar (`SHIFT`: loop length `1–8192` / `AUTO` · `ALT`: toggle `115%` legato slide).
  - **Row 2**: 16 scale-locked degrees (edits held step, or sets brush degree).
  - **Row 3**: Chord & Scale controls (see **Row 3 Pad Key** below).
  - **Row 4**: 16-level Velocity Bar (`6%–100%`).
  - **Hold Row 1 Step + 4 Fire Knobs**: Voicing (`1–8`) · Strum (`0–60` ticks) · Gate (`25–400%`) · Probability (`10–100%`).
  - **Hold Row 1 Step + Tap 1–6 MPC Live Pads (or any USB / DIN MIDI keyboard with `clipbridge_lua.so`)**: Stamps arbitrary custom polyphonic chords at played velocity onto that step.
  - **`SOLO 1–4`**: Gate preset (`50/90/115/200%`) / Strum preset (`0/15/30/50t`) / Loop (`SHIFT`: clear) / Mutate (`SHIFT`: rotate +1).
  - **`GRID ◄/►`**: Page left/right across the full clip/sequence length (up to **256+ bars / 8,192 steps**; `SHIFT`: step resolution `1/8` / `1/16` / `1/32`). **`PAT ▲/▼`**: Octave (`SHIFT`: root semitone).

**`PSEQ` Row 3 Pad Key (left → right, pads 1–16):**

| Pad(s) | Label | Meaning |
| --- | --- | --- |
| `1–8` | `1`, `P5`, `TR`, `7`, `9`, `S2`, `S4`, `D2` | Chord voicing: Single Note, Power 5th, Triad, 7th, 9th, Sus2, Sus4, Drop-2 |
| `9–11` | `I0`, `I1`, `I2` | Chord inversion: Root position (`0`), 1st (`1`), 2nd (`2`) |
| `12–13` | `O-`, `O+` | Octave down / up (`1–6`; edits held step or brush) |
| `14` | `RT` | **Scale Root** — cycles `C → C# → D → … → B` across the pattern |
| `15` | `SC` | **Scale Type** — cycles `Minor`, `Major`, `Dorian`, `Phryg` (Phrygian), `PentMn` (Pentatonic Minor), `Chrom` (Chromatic) |
| `16` | `MUT` | **Mutate** — generates a new scale-locked pattern on the active bar |

*Note: In pure Lua (stock MPC), MPC 3.11's `events` API creates/edits/deletes notes written by the script without reading back pre-existing hand-recorded notes. Install the optional **Clip Bridge** helper below to unlock live 2-way note display and editing inside `DSEQ*` / `MSEQ*` / `PSEQ*`.*

## Optional: 2-Way Clip Bridge Sync (`DSEQ*` / `MSEQ*` / `PSEQ*`)

`akaiFire.lua` runs cleanly without any native libraries. If you also want Grid Sequencer to **read and edit pre-existing notes recorded on the MPC**, it includes optional asynchronous support for **[mpc-clip-bridge](https://github.com/stampman3000-jpg/mpc-clip-bridge)** (protocol v2, verified on Gen 1 MPC OS `3.11.0.12`).

### Step 1 — Install `mpc-clip-bridge` on your MPC Live (Gen 1 ARMv7)

This upstream addin creates `/run/mpc-ext.sock` inside MPC:

1. On your MPC Live, enable **Preferences → Enhancements → Developer Mode** (starts SSH as `root`; check the MPC's IP in Wi-Fi/Ethernet settings).
2. Download the **Gen 1 ARMv7** archive (`MPC-Clip-Bridge-1.5.0-mpc-armv7.zip`) from [mpc-clip-bridge v1.5.0](https://github.com/stampman3000-jpg/mpc-clip-bridge/releases/tag/v1.5.0) and unzip it on your computer.
3. Copy and install it over SSH:
   ```bash
   scp -r MPC-Clip-Bridge-1.5.0 root@<mpc-ip>:/tmp/
   ssh -t root@<mpc-ip> "sh /tmp/MPC-Clip-Bridge-1.5.0/install.sh"
   ```
4. Verify it responds (`ready=1` once a project is open):
   ```bash
   ssh root@<mpc-ip> "/data/mpc-addins/clip-bridge/mpc-clip-ctl hello"
   ```

### Step 2 — Copy `native/clipbridge_lua.so` next to `akaiFire.lua`

No installer or config is needed for `clipbridge_lua.so`—`akaiFire.lua` automatically looks for it in **its own exact folder** at load time:

```bash
# Copy to /tmp first, then mv into place to avoid overwriting a mapped .so live (SIGBUS)
# Adjust the destination path to match where your akaiFire.ini & akaiFire.lua live
scp akaiFire.ini akaiFire.lua native/clipbridge_lua.so root@<mpc-ip>:/tmp/
ssh root@<mpc-ip> 'mv /tmp/akaiFire.ini /tmp/akaiFire.lua /tmp/clipbridge_lua.so "/sdcard/MPC Documents/Devices/"'
```

*(Or copy `native/clipbridge_lua.so` over USB / Controller Mode into the same folder where you already keep `akaiFire.ini` and `akaiFire.lua`.)*

Then restart the MPC app cleanly over SSH (avoids the Preferences-toggle crash):

```bash
ssh root@<mpc-ip> "systemctl restart acvs"
```

### How to verify

- Open a project and enter Red **Grid Sequencer** (`STEP` toggle).
- The Fire OLED briefly displays **`CLIP BRIDGE ON`** and appends **`*`** to the mode label (**`DSEQ*`**, **`MSEQ*`**, or **`PSEQ*`**).
- Pre-existing notes in the selected clip/sequence light up immediately on the 16×4 grid.
- If either `clipbridge_lua.so` or `mpc-clip-bridge` is missing, `akaiFire.lua` silently falls back to standard pure-Lua mode with zero errors or overhead.

### Notes, live logs & rollback

- **Cold reboot behavior:** `/run` is tmpfs, so `mpc-clip-bridge` stops loading after a full power-off unless you re-run its `install.sh` (or install OpenMPC's *Addin Restore*). When absent, `akaiFire.lua` simply drops the `*` and keeps running in pure-Lua mode.
- **MPC OS updates:** Re-run `mpc-clip-bridge`'s `install.sh` after any firmware update (it checks the binary's GNU Build ID before hooking).
- **Live Lua logs over SSH:**
  ```bash
  ssh root@<mpc-ip> "journalctl -f -t az01-launch-MPC"
  ```
- **Temporary kill switch / uninstall:**
  ```bash
  # Disable temporarily without uninstalling:
  ssh root@<mpc-ip> "touch /data/mpc-addins/clip-bridge/disabled && systemctl restart acvs"
  # Full uninstall:
  ssh -t root@<mpc-ip> "sh /data/mpc-addins/clip-bridge/uninstall.sh"
  ```

### Rebuilding `clipbridge_lua.so` from source

```bash
bash native/build.sh host && python3 native/test_bridge.py   # Host mock-socket test
bash native/build.sh armv7                                   # Gen 1 MPC ARMv7 cross-compile (Docker)
```

### DRUM — 64-Pad Virtual Pads (Orange) & Live Performance Hub (Red)

Plain **`DRUM`** toggles never change the MPC screen (safe to use while in **Grid View**). Use **`SHIFT + ALT + DRUM`** when you explicitly want to jump to **Main Mode**.

- **Orange (`MODE_DRUM` — 64-Pad Virtual Pads)**: Four side-by-side 4×4 MPC pad banks (`A–D` or `E–H`), direct low-latency virtual pad mapping mirroring live MPC kit colours (`PADS` on melodic tracks). **`SOLO 1–4`** selects active bank; **`PAT ▲/▼`** switches `A–D` ↔ `E–H`; **`GRID ◄/►`** steps `A–H`.
- **Red on Drum tracks (`DPRF` — 8+8 Drum 16-Level + Note Repeat)**:
  - **Left half (`Cols 0–7`)**: Two full 4×4 drum banks live side-by-side (`A+B`, `C+D`, `E+F`, or `G+H`). **`SOLO 1–4`** jumps directly between the 4 bank pairs.
  - **Right half Row 0 (`Cols 8–15`)**: Live roll/repeat rates **`1/4` · `1/8` · `1/8T` · `1/16` · `1/16T` · `1/32` · `1/32T` · `1/64`** (`SHIFT`: enable Repeat).
  - **Right half Row 1 (`Cols 8–15`)**: **`ON/OFF`** · **`HOLD ROLL`** *(momentary)* · **`LATCH`** (`SHIFT`: Reset/Add) · **`RPT/RHY`** · **`PAT −`** · **`PAT +`** · **`VEL MODE`** · **`16-LVL` popup** (`SHIFT`: **Arpeggiator** popup).
  - **Right half Rows 2–3 (`Cols 8–15`)**: **16-Level Fixed Velocity** (`6%–100%`) triggering the active drum pad via `PressVirtual` / `ReleaseVirtual`.
- **Red on Melodic tracks (`ARPP` — Live Arpeggiator Deck + 32-Pad Strip)**:
  - **Row 0**: **`ON/OFF` · `LATCH` · `RST/ADD` · `ARP UI` · Action (`ARP`/`RPT`/`RHY`/`PAT`) · Rates (`1/4`–`1/64`)**.
  - **Row 1**: **Octaves (`1–4`) · Presets (`1–6`) · `PAT −/+` · Velocity Mode (`AS PLY`/`ACCNT`/`FULL`/`HALF`)**.
  - **Rows 2–3**: **32-pad zero-latency Isomorphic 4ths playable strip** (Blue `C` roots, White naturals, Purple sharps) so you can hold chords with one hand while shaping the arp with the other.

### NOTE — Isomorphic 4ths (Orange) / 2-Octave Stacked Piano (Red)

Both layouts start at `A01` (lowest register) and play bottom-to-top via direct virtual pad mapping. On **Drum tracks**, `NOTE` automatically switches to **`DPRF` (8+8 Drum 16-Level + Note Repeat)** and restores your melodic layout as soon as you select a Plugin/Keygroup/MIDI track.

- **Isomorphic 4ths**: Row step `+5` semitones across 4 rows (always painted **Blue `C` / White naturals / Purple sharps**).
- **2-Octave Stacked Piano**: Bottom 2 rows = lower 2 octaves (white/black rows), top 2 rows = upper 2 octaves; gap pads are muted.
- **`PAT ▲/▼`**: ±12 semitones (`SHIFT`: ±1 semitone). **`GRID ◄/►`**: ±12 semitones (`SHIFT`: MPC `Oct -` / `Oct +`).
- **`SOLO 1–4`**: Stop Track Clips / Mute / Solo / Rec Arm (`SHIFT`: 4 quick note-range pages).

## 4 Touch-Sensitive Knobs & 4 `BANK` Modes

Capacitive touch updates the OLED immediately with the parameter name and live value. Hold **`SHIFT`** while turning for fine adjustment. In Grid Sequencer, holding any step still overrides all 4 knobs for per-step P-Locks.

| `BANK` LED | Mode | Knobs 1–4 | `ALT + BANK` (Sub-page) |
| --- | --- | --- | --- |
| **`CHANNEL`** *(default)* | **Context-Smart** | **Clip/Track**: Vol · Pan · Send 1 · Send 2 (`ALT`: Send 3/4) · **Step**: TC Div · TC Swing · Pad Vol · Pad Pan (`ALT`: Step Vel · TC Shift · Trk Vol · Trk Pan) · **Grid `DSEQ`/`MSEQ`**: Euc Hits · Lane Len · Rotate · Pad/Trk Vol (`ALT`: Swing · Shift · Pan · Send 1) · **Chord `PSEQ`**: Scale · Chord · Gate · Strum (`ALT`: Root · Oct · Prob · Vol) · **Drum (`DRUM`)**: Pad Vol/Pan · Trk Vol/Send 1 (`ALT`: Arp) · **Drum Perf (`DPRF`)**: Pad Vol/Pan · Arp Len/Swing (`ALT`: Arp Var/Oct · Trk Vol/Send 1) · **Note / `ARPP`**: Arp (`ALT`: Track Mix) | Toggle **Pad/Layer Mix** lock |
| **`MIXER`** | **4-Track Faders** | Simultaneous **Volume** for 4 tracks (`T1–T4`, …, `T13–T16`; hold `ALT`: **Pan**) | Cycle fader banks `T1–4` → `T13–16` |
| **`USER 1`** | **Groove TC / Arp** | **TC**: Time Div · Swing · Shift · Strength · **Arp**: Variation · Octaves · Note Len · Swing (`ALT` flips TC ↔ Arp) | Toggle default **TC** ↔ **Arp** |
| **`USER 2`** | **Q-Links 1–16** | Direct infinite-CC MPC Q-Links (`1–4`, `5–8`, `9–12`, `13–16`) | Cycle Q-Link banks `1–4` → `13–16` |

- **`BANK`**: Cycle the 4 modes (`CHANNEL` → `MIXER` → `USER 1` → `USER 2`).
- **`SHIFT + BANK`**: Toggle Clip Matrix aperture **Follow TUI** on/off.

## Global MPC X / Live III Shortcuts, Transport & Encoder

| Control | Tap | `SHIFT` | `ALT` | `SHIFT + ALT` |
| --- | --- | --- | --- | --- |
| **PLAY** | Play / Pause | Play from Start | Toggle Loop | — |
| **STOP** | Stop (or Jump to Start); *Hold + Clip* = Stop Track Clips | Stop All Clips | Cycle Global Automation | — |
| **REC** | Overdub-first toggle; *Hold + Clip* = Overdub Clip | Record toggle; *Hold + Clip* = Record Clip | Toggle Arp / Note Repeat | Cycle Arp Action |
| **PAT / SONG** | Metronome toggle; *Hold + SELECT* = BPM (`SHIFT`: 0.1 BPM); *Hold + REC* = **Retrospective Record** | Undo | Redo | Toggle TC |
| **BROWSER** | Toggle Browser (restores previous screen) | Sounds | Track Mixer ↔ Pad Mixer | Sample Edit |
| **GRID ◄ / ►** | Mode-specific (see above) | Mode-specific | Prev / Next Track | — |
| **PAT ▲ / ▼** | Mode-specific (see above) | Mode-specific | Prev / Next Plugin Preset (OLED readout) | — |
| **SELECT (Press)** | Data Dial Press | Tap Tempo | Jump to Clip Matrix | — |

**SELECT Encoder (Rotate):**
- **Unshifted (Every Mode)**: Prev / Next Track (fast coalesced jump, follows single `RecArm`).
- **Hold `PAT / SONG` + Rotate**: Adjust BPM (`1.0` BPM steps; `SHIFT`: `0.1` BPM).
- **While `ALT` held / Popup open / Browser open**: MPC Data Dial twist.
- **`SHIFT` + `SELECT`**:
  - **PERFORM**: Scroll scenes.
  - **STEP (Orange)**: Step Sequencer bank `A–H`.
  - **STEP (Red / Grid Seq)**: `DSEQ`/`MSEQ` lane length `1–64/AUTO` · Chord `PSEQ` root note `C–B`.
  - **DRUM**: Toggle `A–D` ↔ `E–H` (`DPRF`: step bank pairs `A+B..G+H`).
  - **NOTE / `ARPP`**: ±1 semitone.

## OLED Display (128×64)

- **Row 0**: Active mode + transport icon (`>`, `R`, `O`) + BPM
- **Row 1**: Current track number & name (or 1.5s notification banner)
- **Row 2**: Knob mode / bank + active parameter name (`[FINE]` / `MIX S3/4` indicators)
- **Row 3**: Active parameter value (or contextual mode footer: lane/bank/velocity or clip aperture range)

## Known Limitations & Beta Flags

- **Clip Matrix aperture outline box (`C.ENABLE_APERTURE_OVERLAY = false`):** Disabled by default in pure-Lua mode because MPC 3.11.0 crashes (`SIGSEGV`) if `akaiFire.clipMatrixAperture.Show()` is called after a Preferences hot-reload (firmware dangling-pointer bug). When `native/clipbridge_lua.so` is installed, it tracks the MPC PID (`fire_cb_is_first_load`) so the outline box **auto-enables on every fresh boot / `systemctl restart acvs`** and **auto-skips after Preferences hot-reloads**. Without Clip Bridge, set `C.ENABLE_APERTURE_OVERLAY = true` in `akaiFire.lua` only if you always reload via reboot / `systemctl restart acvs`.
- **No pure-Lua reload-count detection:** MPC creates a fresh sandboxed `lua_State` on every reload with no filesystem persistence (`mpc.filesystem` is empty on Gen 1 standalone), so pure Lua alone cannot detect whether a prior `Show()` already ran in the current MPC process.
- **Live `.so` updates:** Do not overwrite `clipbridge_lua.so` in place over SSH while `acvs` is running (can trigger `SIGBUS`). Copy to `/tmp` and `mv` into place, then run `systemctl restart acvs` (or reboot).

## Development, Validation & Hot-Reload Testing

Run both validators from the repository root after editing `akaiFire.lua` or `akaiFire.ini`:

```bash
python3 tools/check_controller_script.py --strict akaiFire.ini
python3 tools/validate_script.py
```

### Hot-Reload Without Rebooting (Gen 1 MPC 3.11.0 Workaround)

Toggling **Unverified Controller Scripts** OFF/ON in Preferences can crash MPC 3.11.0 if done too quickly or left in Preferences. To hot-reload reliably while testing without rebooting (tested on Gen 1 MPC Live):

1. Press **`MENU`** on the MPC and open **Preferences → Enhancements**.
2. Toggle **Unverified Controller Scripts** **OFF**.
3. **Wait (~10 s) until the Akai Fire OLED screen goes blank** (ensures teardown completes).
4. Toggle **Unverified Controller Scripts** **ON**.
5. Immediately press **`MAIN`** on the MPC as your very next action.

Both waiting for the blank Fire screen and returning straight to **`MAIN`** first appear critical. Rebooting, continuing after MPC's crash recovery, or restarting via Developer Mode SSH (`systemctl restart acvs`) also load updated scripts cleanly.
