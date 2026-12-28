-----------------------------------------------------------------------------------------------
-- akaiFire.lua
--
-- Akai Force + MPC Live III / MPC X companion script for the Akai Fire on MPC Live (3.11.0+).
-- Scripting interface version: 1.0
--
-- Pad Grid Modes (4 Mode buttons):
--   PERFORM (toggle) : Clip Matrix Launch (Orange) <-> Track Control Strip (Red)
--   STEP (toggle)    : Step Sequencer (Orange) <-> Grid Sequencer DSEQ/MSEQ (Red; SHIFT+ALT+STEP: Chord PSEQ)
--   DRUM (toggle)    : 64-Pad Virtual Pads (Orange) <-> Live Performance Hub DPRF/ARPP (Red)
--                      (SHIFT+ALT+DRUM: Main Mode)
--   NOTE (toggle)    : Isomorphic 4ths (Orange) <-> 2-Octave Stacked Piano (Red)
--                      (Auto-switches to DPRF 16-Level + Roll on Drum tracks)
--
-- Knobs (BANK cycles Q-Links 1-16; ALT+BANK cycles Q-Links -> Track Mix -> Pad/Layer Mix):
--   Q-Link Mode      : Direct infinite-CC Q-Links with capacitive touch OLED readout
--   Track Mix Mode   : Selected track Volume, Pan, Send 1/2 (ALT: Send 3/4)
--   Pad Mix Mode     : Current pad/instrument Volume & Pan + track Volume & Pan
--
-- OLED Display (128x64):
--   Row 0 : Mode + Transport icon + BPM
--   Row 1 : Current track name (or 1.5s status notification)
--   Row 2 : Knob mode / bank + active parameter name
--   Row 3 : Active parameter value (or mode / aperture / pad bank position)
-----------------------------------------------------------------------------------------------

----------------------------------------- CONSTANTS -------------------------------------------

local deviceName = "akaiFire";         -- must match filename and .ini script=; also listener id
local midiChannel = 0;                 -- zero-based: 0 = MIDI channel 1
local midiPortIndex = 0;               -- matches first output= line in akaiFire.ini

local C = {};                          -- constants
local S = {};                          -- shared mutable state
local F = {};                          -- internal helper functions

-- Encoders (relative two's complement: 1-63 CW, 127-64 CCW)
C.CC_KNOB_1 = 0x10;
C.CC_KNOB_2 = 0x11;
C.CC_KNOB_3 = 0x12;
C.CC_KNOB_4 = 0x13;
C.KNOB_CCS = { C.CC_KNOB_1, C.CC_KNOB_2, C.CC_KNOB_3, C.CC_KNOB_4 };
C.CC_SELECT = 0x76;

-- Encoder touch & press notes
C.NOTE_TOUCH_1 = 0x10;
C.NOTE_TOUCH_2 = 0x11;
C.NOTE_TOUCH_3 = 0x12;
C.NOTE_TOUCH_4 = 0x13;
C.TOUCH_NOTES = { C.NOTE_TOUCH_1, C.NOTE_TOUCH_2, C.NOTE_TOUCH_3, C.NOTE_TOUCH_4 };
C.NOTE_SELECT_PRESS = 0x19;

-- Bank button & indicator LEDs (CC 0x1B bitmask 0x10..0x1F)
C.NOTE_BANK = 0x1A;
C.CC_BANK_LEDS = 0x1B;
C.BANK_LED_OFF = 0x10;
C.BANK_LED_MODES = { 0x11, 0x12, 0x14, 0x18 }; -- CHANNEL, MIXER, USER 1, USER 2

-- Navigation buttons (Red LEDs: 0=off, 1=dim, 2=bright)
C.NOTE_PAT_UP = 0x1F;
C.NOTE_PAT_DOWN = 0x20;
C.NOTE_BROWSER = 0x21;
C.NOTE_GRID_LEFT = 0x22;
C.NOTE_GRID_RIGHT = 0x23;

-- Row / Solo buttons (Green LEDs: 0=off, 1=dim, 2=bright)
C.NOTE_ROW_1 = 0x24;
C.NOTE_ROW_2 = 0x25;
C.NOTE_ROW_3 = 0x26;
C.NOTE_ROW_4 = 0x27;
C.ROW_NOTES = { C.NOTE_ROW_1, C.NOTE_ROW_2, C.NOTE_ROW_3, C.NOTE_ROW_4 };

-- Rectangular row indicator LEDs (CC: 0=off, 1=dim red, 2=dim green, 3=bright red, 4=bright green)
C.CC_ROW_LED_1 = 0x28;
C.CC_ROW_LED_2 = 0x29;
C.CC_ROW_LED_3 = 0x2A;
C.CC_ROW_LED_4 = 0x2B;
C.ROW_LED_CCS = { C.CC_ROW_LED_1, C.CC_ROW_LED_2, C.CC_ROW_LED_3, C.CC_ROW_LED_4 };

-- Mode buttons (Dual Red/Orange: 0=off, 1=dim red, 2=dim orange, 3=bright red, 4=bright orange)
C.NOTE_STEP = 0x2C;
C.NOTE_NOTE = 0x2D;
C.NOTE_DRUM = 0x2E;
C.NOTE_PERFORM = 0x2F;

-- Modifiers
C.NOTE_SHIFT = 0x30;               -- Red/Orange
C.NOTE_ALT = 0x31;                 -- Orange: 0=off, 1=dim, 2=bright

-- Transport buttons
C.NOTE_PATTERN = 0x32;             -- Green/Orange
C.NOTE_PLAY = 0x33;                -- Green/Orange
C.NOTE_STOP = 0x34;                -- Orange: 0=off, 1=dim, 2=bright
C.NOTE_REC = 0x35;                 -- Red/Orange

-- Generic button LED values
C.LED_OFF = 0;
C.LED_DIM = 1;
C.LED_BRIGHT = 2;
C.DUAL_OFF = 0;
C.DUAL_DIM_PRIMARY = 1;            -- dim red (or dim green on PLAY/PATTERN)
C.DUAL_DIM_ORANGE = 2;
C.DUAL_BRIGHT_PRIMARY = 3;         -- bright red (or bright green on PLAY/PATTERN)
C.DUAL_BRIGHT_ORANGE = 4;

-- Rectangular row LED values
C.RECT_OFF = 0;
C.RECT_DIM_RED = 1;
C.RECT_DIM_GREEN = 2;
C.RECT_BRIGHT_RED = 3;
C.RECT_BRIGHT_GREEN = 4;

-- Static button notes mapped for the entire lifetime of the script
C.BUTTON_NOTES = {
    C.NOTE_TOUCH_1, C.NOTE_TOUCH_2, C.NOTE_TOUCH_3, C.NOTE_TOUCH_4,
    C.NOTE_SELECT_PRESS, C.NOTE_BANK,
    C.NOTE_PAT_UP, C.NOTE_PAT_DOWN, C.NOTE_BROWSER, C.NOTE_GRID_LEFT, C.NOTE_GRID_RIGHT,
    C.NOTE_ROW_1, C.NOTE_ROW_2, C.NOTE_ROW_3, C.NOTE_ROW_4,
    C.NOTE_STEP, C.NOTE_NOTE, C.NOTE_DRUM, C.NOTE_PERFORM,
    C.NOTE_SHIFT, C.NOTE_ALT,
    C.NOTE_PATTERN, C.NOTE_PLAY, C.NOTE_STOP, C.NOTE_REC
};

-- 16x4 RGB Pad Matrix
C.FIRST_PAD_NOTE = 54;             -- 0x36 (top-left)
C.NUM_PADS = 64;                   -- 0x36..0x75 (padIndex 0..63)
C.PAD_COLS = 16;
C.PAD_ROWS = 4;

-- Pad Modes (streamlined Force + MPC Live III / X workflow)
C.MODE_CLIP = "clip";              -- Clip Matrix Launch (PERFORM primary)
C.MODE_TRACK = "track";            -- 16x4 Track Control Strip (PERFORM toggle)
C.MODE_STEP = "step";              -- Native MPC 16-Step Sequencer (STEP primary)
C.MODE_SEQ = "seq";                -- Track-Aware Creative Sequencer (STEP toggle)
C.MODE_DRUM = "drum";              -- 64-Pad MPC Virtual Pads (DRUM primary)
C.MODE_PERF = "perf";              -- Track-Aware Live Perf Hub: DPRF 8+8 / ARPP (DRUM toggle)
C.MODE_NOTE_4TH = "note_4th";      -- Isomorphic 4ths Grid (NOTE primary)
C.MODE_NOTE_PIANO = "note_piano";  -- 2-Octave Stacked Piano Grid (NOTE toggle)

-- Knob Modes (BANK cycles 4 LEDs: CHANNEL / MIXER / USER 1 / USER 2; ALT+BANK cycles sub-pages)
C.KNOB_MODE_SMART = 0;             -- CHANNEL: Context-Smart (ALT+BANK: Pad/Layer Mix lock)
C.KNOB_MODE_MIXER = 1;             -- MIXER  : 4-Track Live Faders (ALT: Pan, ALT+BANK: T1-4..T13-16)
C.KNOB_MODE_GROOVE = 2;            -- USER 1 : Groove TC / Arp Sculptor (ALT: flip, ALT+BANK: lock)
C.KNOB_MODE_QLINK = 3;             -- USER 2 : Q-Links 1-16 (ALT+BANK: banks 1-4)
C.KNOB_TC_DIVS = { "1/8", "1/8T", "1/16", "1/16T", "1/32", "1/32T", "1/64" };

-- Note Mode Page Presets (SOLO 1 = highest, SOLO 4 = lowest)
C.NOTE_4TH_PAGES = { 84, 48, 24, 0 };
C.NOTE_PIANO_PAGES = { 72, 48, 24, 0 };

-- Piano layout key offsets across 16 columns (-1 = gap with no black key)
C.PIANO_WHITE_OFFSETS = { 0, 2, 4, 5, 7, 9, 11, 12, 14, 16, 17, 19, 21, 23, 24, 26 };
C.PIANO_BLACK_OFFSETS = { -1, 1, 3, -1, 6, 8, 10, -1, 13, 15, -1, 18, 20, 22, -1, 25 };

-- Step & Arp presets
C.STEP_TIME_DIVS = { "1/8", "1/16", "1/16T", "1/32" };
C.ARP_ACTION_NAMES = { "ARP", "NOTE RPT", "RHYTHM", "PATTERN" };
C.PERF_RATE_DIVS = { "1/4", "1/8", "1/8T", "1/16", "1/16T", "1/32", "1/32T", "1/64" };
C.PERF_TRIPLET_IDX = { [3] = true, [5] = true, [7] = true };
C.PERF_VEL_MODES = { 0, 2, 3, 5 };
C.PERF_VEL_LABELS = { "AS PLAYED", "ACCENTED", "FULL VEL", "HALF VEL" };

-- Creative Sequencer (DSEQ / PSEQ) constants
C.SEQ_DIV_NAMES = { "1/8", "1/16", "1/32" };
C.SEQ_DIV_PULSES = { 480, 240, 120 };
C.SEQ_EUCLID_HITS = { 4, 5, 7, 8, 11, 16 };
C.SEQ_DRUM_LANES = 128;
C.SEQ_LANE_PAGES = 32;
C.SEQ_MEL_DEFAULT_PAGE = 15;       -- P16 = MIDI 60..63 (C3..D#3, Middle C on bottom row)
C.SEQ_MAX_STEPS = 8192;
C.SEQ_MAX_PAGES = 512;
C.SEQ_LANE_COLORS = {
    { 127, 24, 0 },
    { 127, 88, 0 },
    { 0, 96, 127 },
    { 110, 0, 127 },
};
C.NOTE_NAMES = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" };
C.SEQ_SCALES = {
    { name = "Minor", iv = { 0, 2, 3, 5, 7, 8, 10 } },
    { name = "Major", iv = { 0, 2, 4, 5, 7, 9, 11 } },
    { name = "Dorian", iv = { 0, 2, 3, 5, 7, 9, 10 } },
    { name = "Phryg", iv = { 0, 1, 3, 5, 7, 8, 10 } },
    { name = "PentMn", iv = { 0, 3, 5, 7, 10 } },
    { name = "Chrom", iv = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 } },
};
C.SEQ_CHORD_NAMES = { "1-NOTE", "POW 5", "TRIAD", "7TH", "9TH", "SUS2", "SUS4", "DROP2" };
C.SEQ_GATE_PRESETS = { 50, 90, 115, 200 };
C.SEQ_STRUM_PRESETS = { 0, 15, 30, 50 };

-- Shared lookup tables
C.SHARP_SEMITONES = { [1] = true, [3] = true, [6] = true, [8] = true, [10] = true };
C.BANK_NAMES = { "A", "B", "C", "D", "E", "F", "G", "H" };

-- Timing & Feature Flags
C.STARTUP_BANNER = "FIRE READY V18";
-- C.ENABLE_APERTURE_OVERLAY = false; -- Pure-Lua default; auto-enabled on Load #1 when clipbridge_lua.so is present
C.ENABLE_APERTURE_OVERLAY = false; -- Pure-Lua default; auto-enabled on Load #1 when clipbridge_lua.so is present -- Disabled: MPC 3.11.0 SIGSEGV on Show() after hot-reload
C.TIMER_INTERVAL_MS = 50;
C.TRACK_SCROLL_COALESCE_MS = 55;
C.REC_ARM_FOLLOW_DELAY_MS = 180;
C.ADD_TRACK_FALLBACK_MS = 250;
C.BLINK_PERIOD_MS = 250;
C.LANE_SELECT_DELAY_MS = 50;
C.LANE_SELECT_TIMEOUT_MS = 500;
C.OLED_NOTIFY_MS = 1500;
C.OLED_KEEPALIVE_MS = 3000;
C.MAX_OLED_STRIPES_PER_TICK = 2;
C.OLED_STRIPE_SIZE = 147;
C.OLED_NUM_STRIPES = 8;
C.OLED_WIDTH = 128;

-- Optional MPC Clip Bridge helper (zero-symbol IPC via clipbridge_lua.so if present)
C.CB_POLL_SEQ_MS = 250;
C.CB_POLL_IDLE_MS = 1500;
C.CB_CMD_TIMEOUT_MS = 2000;
C.OLED_HEIGHT = 64;

-- Modal/save/export popups that Fire navigation must never auto-dismiss
C.BLOCKING_POPUPS = {
    ["Preferences"] = true,
    ["Save"] = true,
    ["Progress"] = true,
    ["MPC Question"] = true,
    ["MPC Dialogue"] = true,
    ["Audio Mixdown Export"] = true,
    ["Save Drum Pads as Stems"] = true,
    ["Audio Clip Export"] = true,
    ["MIDI Clip Export"] = true,
    ["All Clips Export"] = true,
};

-- Mixer & Tempo tuning
C.MIXER_STEP_COARSE = 0.02;
C.MIXER_STEP_FINE = 0.004;
C.BPM_MIN = 30.0;
C.BPM_MAX = 300.0;

-- Akai Fire SysEx headers (leading F0 and trailing F7 omitted per MPC API)
C.SYSEX_PADS_HEADER = string.char(0x47, 0x7F, 0x43, 0x65);
C.SYSEX_OLED_HEADER = string.char(0x47, 0x7F, 0x43, 0x0E, 0x01, 0x17);

-- Akai Fire 8x7 OLED pixel-remap matrix (from DrivenByMoss FireDisplay.java)
C.OLED_BIT_MUTATE = {
    { 13, 19, 25, 31, 37, 43, 49 },
    {  0, 20, 26, 32, 38, 44, 50 },
    {  1,  7, 27, 33, 39, 45, 51 },
    {  2,  8, 14, 34, 40, 46, 52 },
    {  3,  9, 15, 21, 41, 47, 53 },
    {  4, 10, 16, 22, 28, 48, 54 },
    {  5, 11, 17, 23, 29, 35, 55 },
    {  6, 12, 18, 24, 30, 36, 42 }
};

-- Compact 5x7 ASCII bitmap font (5 columns per glyph, bit 0 = top row, bit 6 = bottom row)
C.FONT_5X7 = {
    [" "] = { 0x00, 0x00, 0x00, 0x00, 0x00 },
    ["!"] = { 0x00, 0x00, 0x5F, 0x00, 0x00 },
    ["\""] = { 0x00, 0x07, 0x00, 0x07, 0x00 },
    ["#"] = { 0x14, 0x7F, 0x14, 0x7F, 0x14 },
    ["$"] = { 0x24, 0x2A, 0x7F, 0x2A, 0x12 },
    ["%"] = { 0x23, 0x13, 0x08, 0x64, 0x62 },
    ["&"] = { 0x36, 0x49, 0x55, 0x22, 0x50 },
    ["'"] = { 0x00, 0x05, 0x03, 0x00, 0x00 },
    ["("] = { 0x00, 0x1C, 0x22, 0x41, 0x00 },
    [")"] = { 0x00, 0x41, 0x22, 0x1C, 0x00 },
    ["*"] = { 0x14, 0x08, 0x3E, 0x08, 0x14 },
    ["+"] = { 0x08, 0x08, 0x3E, 0x08, 0x08 },
    [","] = { 0x00, 0x50, 0x30, 0x00, 0x00 },
    ["-"] = { 0x08, 0x08, 0x08, 0x08, 0x08 },
    ["."] = { 0x00, 0x60, 0x60, 0x00, 0x00 },
    ["/"] = { 0x20, 0x10, 0x08, 0x04, 0x02 },
    ["0"] = { 0x3E, 0x51, 0x49, 0x45, 0x3E },
    ["1"] = { 0x00, 0x42, 0x7F, 0x40, 0x00 },
    ["2"] = { 0x42, 0x61, 0x51, 0x49, 0x46 },
    ["3"] = { 0x21, 0x41, 0x45, 0x4B, 0x31 },
    ["4"] = { 0x18, 0x14, 0x12, 0x7F, 0x10 },
    ["5"] = { 0x27, 0x45, 0x45, 0x45, 0x39 },
    ["6"] = { 0x3C, 0x4A, 0x49, 0x49, 0x30 },
    ["7"] = { 0x01, 0x71, 0x09, 0x05, 0x03 },
    ["8"] = { 0x36, 0x49, 0x49, 0x49, 0x36 },
    ["9"] = { 0x06, 0x49, 0x49, 0x29, 0x1E },
    [":"] = { 0x00, 0x36, 0x36, 0x00, 0x00 },
    [";"] = { 0x00, 0x56, 0x36, 0x00, 0x00 },
    ["<"] = { 0x08, 0x14, 0x22, 0x41, 0x00 },
    ["="] = { 0x14, 0x14, 0x14, 0x14, 0x14 },
    [">"] = { 0x00, 0x41, 0x22, 0x14, 0x08 },
    ["?"] = { 0x02, 0x01, 0x51, 0x09, 0x06 },
    ["@"] = { 0x32, 0x49, 0x79, 0x41, 0x3E },
    ["A"] = { 0x7E, 0x11, 0x11, 0x11, 0x7E },
    ["B"] = { 0x7F, 0x49, 0x49, 0x49, 0x36 },
    ["C"] = { 0x3E, 0x41, 0x41, 0x41, 0x22 },
    ["D"] = { 0x7F, 0x41, 0x41, 0x22, 0x1C },
    ["E"] = { 0x7F, 0x49, 0x49, 0x49, 0x41 },
    ["F"] = { 0x7F, 0x09, 0x09, 0x09, 0x01 },
    ["G"] = { 0x3E, 0x41, 0x49, 0x49, 0x7A },
    ["H"] = { 0x7F, 0x08, 0x08, 0x08, 0x7F },
    ["I"] = { 0x00, 0x41, 0x7F, 0x41, 0x00 },
    ["J"] = { 0x20, 0x40, 0x41, 0x3F, 0x01 },
    ["K"] = { 0x7F, 0x08, 0x14, 0x22, 0x41 },
    ["L"] = { 0x7F, 0x40, 0x40, 0x40, 0x40 },
    ["M"] = { 0x7F, 0x02, 0x0C, 0x02, 0x7F },
    ["N"] = { 0x7F, 0x04, 0x08, 0x10, 0x7F },
    ["O"] = { 0x3E, 0x41, 0x41, 0x41, 0x3E },
    ["P"] = { 0x7F, 0x09, 0x09, 0x09, 0x06 },
    ["Q"] = { 0x3E, 0x41, 0x51, 0x21, 0x5E },
    ["R"] = { 0x7F, 0x09, 0x19, 0x29, 0x46 },
    ["S"] = { 0x46, 0x49, 0x49, 0x49, 0x31 },
    ["T"] = { 0x01, 0x01, 0x7F, 0x01, 0x01 },
    ["U"] = { 0x3F, 0x40, 0x40, 0x40, 0x3F },
    ["V"] = { 0x1F, 0x20, 0x40, 0x20, 0x1F },
    ["W"] = { 0x3F, 0x40, 0x38, 0x40, 0x3F },
    ["X"] = { 0x63, 0x14, 0x08, 0x14, 0x63 },
    ["Y"] = { 0x07, 0x08, 0x70, 0x08, 0x07 },
    ["Z"] = { 0x61, 0x51, 0x49, 0x45, 0x43 },
    ["["] = { 0x00, 0x7F, 0x41, 0x41, 0x00 },
    ["\\"] = { 0x02, 0x04, 0x08, 0x10, 0x20 },
    ["]"] = { 0x00, 0x41, 0x41, 0x7F, 0x00 },
    ["^"] = { 0x04, 0x02, 0x01, 0x02, 0x04 },
    ["_"] = { 0x40, 0x40, 0x40, 0x40, 0x40 }
};

------------------------------------- SHARED VARIABLES ----------------------------------------

S.isLoaded = false;
S.readyToastPending = false;
S.pendingTrackDelta = 0;
S.lastTrackScrollTime = 0;
S.pendingRecArmFollow = false;
S.addTrackPending = false;
S.addTrackReqTime = 0;

-- Lookup tables built in resetState()
S.rowIndexForNote = {};
S.knobIndexForCC = {};
S.touchIndexForNote = {};

-- Modifiers
S.shiftHeld = false;
S.altHeld = false;
S.patternHeld = false;
S.selectTurnedWhilePattern = false;
S.recHeld = false;
S.clipQueuedWhileRec = false;
S.stopHeld = false;
S.trackStoppedWhileStop = false;

-- Modes & banking
S.padMode = C.MODE_CLIP;
S.lastPerformMode = C.MODE_CLIP;
S.lastStepMode = C.MODE_STEP;
S.lastDrumMode = C.MODE_DRUM;
S.lastNoteMode = C.MODE_NOTE_4TH;
S.noteBaseOffset = 0;              -- 0-based starting virtual pad in NOTE modes (0 = A01)
S.padMappingKind = "none";         -- none | script | virtual | hybrid
S.knobMode = C.KNOB_MODE_QLINK;    -- 0 = Q-Link, 1 = Track Mix, 2 = Pad/Layer Mix
S.qlinkBank = 0;                   -- 0..3 (Q-Links 1-4 .. 13-16)
S.drumBankGroup = 0;               -- 0 = A-D (vp 0..63), 1 = E-H (vp 64..127)
S.drumPerfPair = 0;                -- 0 = A+B, 1 = C+D, 2 = E+F, 3 = G+H
S.perfHeldVelPad = nil;            -- { vp1, col, row } while holding a 16-level vel pad
S.perfMomentaryRoll = nil;         -- { prevEnabled, prevAction } while holding HOLD ROLL pad
S.apertureFollowsTUI = false;
S.apertureShown = false;
S.allowApertureOverlay = false;
S.previousScreenMode = "Clip Matrix";
S.lastNormalTrackName = "";
S.lastMasterTrackName = "";

-- Native MPC Step Sequencer state
S.modeBeforeStep = "";
S.nativeStepLane = 0;              -- 0..127 (0-based virtual pad index)
S.nativeStepBank = 0;              -- 0..7 (pad bank A..H)
S.stepVelocityLevel = 16;          -- 1..16 (Row 4 velocity meter, 16 = 100%)
S.laneSelectStage = 0;             -- 0 = idle, 2..4 = fast Main Mode lane-select hop
S.laneSelectTime = 0;
S.laneSelectTargetBank = 0;
S.laneSelectTargetPad = 1;         -- 1..16 (1-based for pads.Press/Release)
S.laneSelectVelocity = 0.01;
S.laneSelectRestoreRec = 0;        -- 0 = none, 1 = restore Record(), 2 = restore Overdub()
S.savedStepPageBank = 0;

-- Track-Aware Grid Sequencer state (DSEQ / MSEQ / PSEQ)
S.seqPatterns = {};
S.seqPolyChordMode = false;        -- false = MSEQ piano-roll grid (default), true = PSEQ chord seq
S.seqHeldStep = nil;
S.seqPrevMpcPadDown = {};
S.seqRng = 1234567;

-- Tracked mappings for exact cleanup
S.mappedScriptKnobCCs = {};
S.mappedQLinkCCs = {};
S.mappedVirtualPadNotes = {};
S.mappedScriptPadNotes = {};
S.cachedNumQLinks = 0;
S.pollCache = {};

-- LED & OLED diff caches
S.sentButtonLEDs = {};
S.desiredPadR = {};
S.desiredPadG = {};
S.desiredPadB = {};
S.sentPadR = {};
S.sentPadG = {};
S.sentPadB = {};
S.oledStripes = {};
S.sentOledStripes = {};
S.oledDirty = true;
S.keepaliveStripe = 1;

-- Blink & OLED timestamps (all initialized from timer.Now() in OnLoad)
S.blinkState = false;
S.lastBlinkTime = 0;
S.lastOledSendTime = 0;
S.notifyText = nil;
S.notifyStartTime = 0;

-- Displayed parameter info on OLED
S.activeParamName = "";
S.activeParamValue = "";
S.lastTouchedKnob = 1;             -- 1..4

----------------------------------------- FUNCTIONS -------------------------------------------

-- General utilities

function F.elapsedMs(since)
    -- timer.Now() is a signed 32-bit ms clock; mask modulo 2^32 for wrap-around safety.
    return (akaiFire.timer.Now() - since) & 0xFFFFFFFF;
end

function F.clamp(val, minVal, maxVal)
    if val < minVal then
        return minVal;
    elseif val > maxVal then
        return maxVal;
    end
    return val;
end

function F.decodeRelativeCC(value)
    if value == 0 then
        return 0;
    elseif value < 64 then
        return value;
    end
    return value - 128;
end

function F.isPopupOpen()
    local popup = mpc.engineMode.CurrentPopup.value;
    return popup ~= nil and popup ~= "" and popup ~= "No Popup";
end

function F.isPreferencesOpen()
    return mpc.engineMode.CurrentPopup.value == "Preferences";
end

function F.isBlockingPopup()
    local popup = mpc.engineMode.CurrentPopup.value;
    return popup ~= nil and C.BLOCKING_POPUPS[popup] == true;
end

function F.closeDismissiblePopup()
    if not F.isPopupOpen() then
        return true;
    end
    if F.isBlockingPopup() then
        return false;
    end
    pcall(mpc.ui.popups.CloseCurrentPopup);
    return true;
end

function F.padNoteToCoords(note)
    local padIndex = note - C.FIRST_PAD_NOTE;
    local row = padIndex // C.PAD_COLS;
    local col = padIndex % C.PAD_COLS;
    return padIndex, col, row;
end

function F.drumCoordsToVirtualPad(col, row)
    local block = col // 4;
    local localCol = col % 4;
    local localRow = (C.PAD_ROWS - 1) - row;
    return S.drumBankGroup * 64 + block * 16 + localRow * 4 + localCol;
end

function F.argbToRgb7(argb, fallbackR, fallbackG, fallbackB)
    if type(argb) ~= "number" or argb == 0 then
        return fallbackR or 0, fallbackG or 0, fallbackB or 0;
    end
    local r = ((argb >> 16) & 0xFF) // 2;
    local g = ((argb >> 8) & 0xFF) // 2;
    local b = (argb & 0xFF) // 2;
    if r == 0 and g == 0 and b == 0 then
        return fallbackR or 0, fallbackG or 0, fallbackB or 0;
    end
    return r, g, b;
end

function F.scaleRgb(r, g, b, factor)
    return F.clamp(math.floor(r * factor + 0.5), 0, 127),
           F.clamp(math.floor(g * factor + 0.5), 0, 127),
           F.clamp(math.floor(b * factor + 0.5), 0, 127);
end

function F.formatDb(db)
    if type(db) ~= "number" or db <= -99.9 then
        return "-INF dB";
    end
    return string.format("%.1f dB", db);
end

function F.formatPan(pan)
    if type(pan) ~= "number" then
        return "C";
    end
    local centered = math.floor((pan - 0.5) * 100 + 0.5);
    if centered == 0 then
        return "C";
    elseif centered < 0 then
        return string.format("L%d", -centered);
    end
    return string.format("R%d", centered);
end

function F.formatPercent(val)
    if type(val) ~= "number" then
        return "0%";
    end
    return string.format("%d%%", math.floor(val * 100 + 0.5));
end

function F.getLanePadLabel(laneIdx)
    local clamped = F.clamp(laneIdx or 0, 0, 127);
    local bankIdx = clamped // 16;
    local padNum = (clamped % 16) + 1;
    return C.BANK_NAMES[bankIdx + 1] .. string.format("%02d", padNum);
end

function F.getStepVelocity()
    return F.clamp(S.stepVelocityLevel, 1, 16) / 16.0;
end

function F.getStepVelocityPercent()
    return math.floor(F.getStepVelocity() * 100 + 0.5);
end

function F.stepNativeBank(delta)
    local cur = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
    local nextBank = F.clamp(cur + delta, 0, 7);
    mpc.controlSurface.pads.CurrentBank.value = nextBank;
    local firstStep = nextBank * C.PAD_COLS + 1;
    F.showNotify(string.format("STEPS %d-%d (%s)", firstStep, firstStep + C.PAD_COLS - 1, C.BANK_NAMES[nextBank + 1]));
end

function F.getCurrentDrumLane()
    if mpc.tracks.currentTrack.Type.value ~= "Drum" then
        return nil;
    end
    return F.clamp(mpc.tracks.currentTrack.currentInstrument.Index.value or 0, 0, 127);
end

function F.tapControlButton(btn)
    btn.Press();
    btn.Release();
end

function F.isStepPadSelActive()
    local yellow = 0;
    for i = 0, 15 do
        local r, g, b = F.argbToRgb7(mpc.controlSurface.pads[i].Colour.value, 0, 0, 0);
        if r > 50 and g > 50 and b < 14 then
            yellow = yellow + 1;
        end
    end
    return yellow >= 8;
end

function F.restoreLaneSelectRec()
    if S.laneSelectRestoreRec == 1 then
        S.laneSelectRestoreRec = 0;
        mpc.sequencer.Record();
    elseif S.laneSelectRestoreRec == 2 then
        S.laneSelectRestoreRec = 0;
        mpc.sequencer.Overdub();
    end
end

function F.showNotify(text)
    S.notifyText = tostring(text or "");
    S.notifyStartTime = akaiFire.timer.Now();
    S.oledDirty = true;
    mpc.ui.ShowTUIFeedback("Akai Fire: " .. S.notifyText);
end

function F.getNormalTrackCount()
    local count = F.clamp(mpc.tracks.normalTracks.Count.value or 0, 0, 128);
    while count < 128 do
        local name = mpc.tracks.normalTracks[count].Name.value;
        if name == nil or name == "" then
            break;
        end
        count = count + 1;
    end
    return count;
end

function F.getMasterTrackCount()
    local count = F.clamp(mpc.tracks.masterTracks.Count.value or 0, 0, 128);
    while count < 128 do
        local name = mpc.tracks.masterTracks[count].Name.value;
        if name == nil or name == "" then
            break;
        end
        count = count + 1;
    end
    return count;
end

function F.resolveCurrentNormalTrackIndex()
    local count = F.getNormalTrackCount();
    if count <= 0 then
        return -1;
    end
    local curName = mpc.tracks.currentTrack.Name.value;
    local curIdx = mpc.tracks.currentTrack.Index.value;
    if curIdx >= 0 and curIdx < count then
        if mpc.tracks.normalTracks[curIdx].Name.value == curName then
            return curIdx;
        end
    end
    for i = 0, count - 1 do
        if mpc.tracks.normalTracks[i].Name.value == curName then
            return i;
        end
    end
    return -1;
end

function F.resolveCurrentMasterTrackIndex(normalCount)
    local count = F.getMasterTrackCount();
    if count <= 0 then
        return -1;
    end
    local curName = mpc.tracks.currentTrack.Name.value;
    local rawIdx = (mpc.tracks.currentTrack.Index.value or -1) - (normalCount or F.getNormalTrackCount());
    if rawIdx >= 0 and rawIdx < count then
        if mpc.tracks.masterTracks[rawIdx].Name.value == curName then
            return rawIdx;
        end
    end
    for i = 0, count - 1 do
        if mpc.tracks.masterTracks[i].Name.value == curName then
            return i;
        end
    end
    return -1;
end

function F.findTrackNameInPool(pool, count, wantName)
    if wantName == nil or wantName == "" or count <= 0 then
        return nil;
    end
    for i = 0, count - 1 do
        local name = pool[i].Name.value;
        if name == wantName then
            return name;
        end
    end
    return nil;
end

function F.followSingleRecArm(targetNormalIdx)
    local count = F.getNormalTrackCount();
    if targetNormalIdx < 0 or targetNormalIdx >= count then
        return;
    end
    local armedCount = 0;
    local singleArmedIdx = -1;
    for i = 0, count - 1 do
        if mpc.tracks.normalTracks[i].RecArm.value then
            armedCount = armedCount + 1;
            singleArmedIdx = i;
        end
    end
    if armedCount == 1 and singleArmedIdx ~= targetNormalIdx then
        mpc.tracks.normalTracks[singleArmedIdx].RecArm.value = false;
        mpc.tracks.normalTracks[targetNormalIdx].RecArm.value = true;
    end
end

function F.selectNormalTrackByIndex(tIdx)
    if tIdx < 0 or tIdx >= F.getNormalTrackCount() then
        return false;
    end
    local tr = mpc.tracks.normalTracks[tIdx];
    mpc.tracks.SetCurrentTrack(tr.Name.value);
    F.followSingleRecArm(tIdx);
    return true;
end

function F.getActiveAperture()
    if S.apertureFollowsTUI then
        return mpc.clipMatrixAperture;
    end
    return akaiFire.clipMatrixAperture;
end

function F.getActiveTrackOriginX()
    return F.getActiveAperture().OriginX.value;
end

function F.isNoteMode(mode)
    local m = mode or S.padMode;
    return m == C.MODE_NOTE_4TH or m == C.MODE_NOTE_PIANO;
end

function F.isDrumPerfActive()
    return (S.padMode == C.MODE_PERF or F.isNoteMode()) and F.isDrumTrack();
end

function F.isMelodicArpActive()
    return S.padMode == C.MODE_PERF and not F.isDrumTrack();
end

function F.isMelodicNoteActive()
    return F.isNoteMode() and not F.isDrumTrack();
end

function F.getNoteSpan()
    if S.padMode == C.MODE_NOTE_PIANO then
        return 50;
    elseif F.isMelodicArpActive() then
        -- 2-row 4ths strip: 1 row * +5 + 15 columns = 20 semitones
        return 5 + (C.PAD_COLS - 1);
    end
    -- 4ths grid: 3 rows * +5 + 15 columns = 30 semitones
    return (C.PAD_ROWS - 1) * 5 + (C.PAD_COLS - 1);
end

function F.arpStripCoordsToVirtualPad(col, row)
    local rowFromBottom = (C.PAD_ROWS - 1) - row;
    return F.clamp(S.noteBaseOffset + rowFromBottom * 5 + col, 0, 127);
end

function F.drumPerfCoordsToVirtualPad(col, row)
    local bank = F.clamp(S.drumPerfPair * 2 + (col // 4), 0, 7);
    local localCol = col % 4;
    local localRow = (C.PAD_ROWS - 1) - row;
    return bank * 16 + localRow * 4 + localCol;
end

function F.releasePerfHeldState()
    if S.perfHeldVelPad ~= nil then
        pcall(mpc.controlSurface.pads.ReleaseVirtual, S.perfHeldVelPad.vp1);
        S.perfHeldVelPad = nil;
    end
    if S.perfMomentaryRoll ~= nil then
        local prev = S.perfMomentaryRoll;
        S.perfMomentaryRoll = nil;
        local arp = mpc.sequencer.arpeggiator;
        pcall(arp.SetAction, prev.prevAction);
        pcall(arp.SetEnabled, prev.prevEnabled);
    end
end

function F.getActiveArpPatternIndex(action)
    local arp = mpc.sequencer.arpeggiator;
    local ok, idx;
    if action == 0 then
        ok, idx = pcall(arp.GetArpIndex);
    elseif action == 2 then
        ok, idx = pcall(arp.GetRhythmIndex);
    elseif action == 3 then
        ok, idx = pcall(arp.GetPatternIndex);
    else
        ok, idx = pcall(arp.GetVariation);
    end
    if ok and type(idx) == "number" then
        return math.floor(idx);
    end
    return 0;
end

function F.setActiveArpPatternIndex(action, idx)
    local arp = mpc.sequencer.arpeggiator;
    local clamped;
    if action == 0 then
        clamped = F.clamp(idx, 0, 63);
        pcall(arp.SetArpIndex, clamped);
    elseif action == 2 then
        clamped = F.clamp(idx, 0, 63);
        pcall(arp.SetRhythmIndex, clamped);
    elseif action == 3 then
        clamped = F.clamp(idx, 0, 63);
        pcall(arp.SetPatternIndex, clamped);
    else
        clamped = F.clamp(idx, 0, 8);
        pcall(arp.SetVariation, clamped);
    end
    return clamped;
end

function F.getMaxNoteBase()
    return 127 - F.getNoteSpan();
end

function F.pianoCoordsToVirtualPad(col, row)
    local octaveOffset = (row <= 1) and 24 or 0;
    local keyOffset = (row == 1 or row == 3)
        and C.PIANO_WHITE_OFFSETS[col + 1]
        or C.PIANO_BLACK_OFFSETS[col + 1];
    if not keyOffset or keyOffset < 0 then
        return -1;
    end
    local vp = S.noteBaseOffset + octaveOffset + keyOffset;
    if vp < 0 or vp > 127 then
        return -1;
    end
    return vp;
end

function F.note4thCoordsToVirtualPad(col, row)
    local rowFromBottom = (C.PAD_ROWS - 1) - row;
    return F.clamp(S.noteBaseOffset + rowFromBottom * 5 + col, 0, 127);
end

function F.getNotePages()
    return (S.padMode == C.MODE_NOTE_PIANO) and C.NOTE_PIANO_PAGES or C.NOTE_4TH_PAGES;
end

function F.getActiveNotePageIndex()
    local pages = F.getNotePages();
    local bestIdx = 1;
    local bestDist = math.abs(S.noteBaseOffset - pages[1]);
    for i = 2, #pages do
        local dist = math.abs(S.noteBaseOffset - pages[i]);
        if dist < bestDist then
            bestDist = dist;
            bestIdx = i;
        end
    end
    return bestIdx;
end

-- State initialization

function F.resetState()
    S.rowIndexForNote = {};
    for i, note in ipairs(C.ROW_NOTES) do
        S.rowIndexForNote[note] = i - 1;
    end

    S.knobIndexForCC = {};
    for i, cc in ipairs(C.KNOB_CCS) do
        S.knobIndexForCC[cc] = i - 1;
    end

    S.touchIndexForNote = {};
    for i, note in ipairs(C.TOUCH_NOTES) do
        S.touchIndexForNote[note] = i - 1;
    end

    S.shiftHeld = false;
    S.altHeld = false;
    S.patternHeld = false;
    S.patternComboUsed = false;
    S.recHeld = false;
    S.clipQueuedWhileRec = false;
    S.stopHeld = false;
    S.trackStoppedWhileStop = false;

    S.padMode = C.MODE_CLIP;
    S.lastPerformMode = C.MODE_CLIP;
    S.lastStepMode = C.MODE_STEP;
    S.lastDrumMode = C.MODE_DRUM;
    S.lastNoteMode = C.MODE_NOTE_4TH;
    S.noteBaseOffset = 0;
    S.padMappingKind = "none";
    S.knobMode = C.KNOB_MODE_SMART;
    S.qlinkBank = 0;
    S.smartPadMixLock = false;
    S.mixerBank = 0;
    S.grooveSubMode = 0;
    S.drumBankGroup = 0;
    S.drumPerfPair = 0;
    S.perfHeldVelPad = nil;
    S.perfMomentaryRoll = nil;
    S.apertureFollowsTUI = false;
    S.apertureShown = false;
    S.allowApertureOverlay = false;
    S.readyToastPending = false;
    S.pendingTrackDelta = 0;
    S.lastTrackScrollTime = 0;
    S.pendingRecArmFollow = false;
    S.addTrackPending = false;
    S.addTrackReqTime = 0;
    S.previousScreenMode = "Clip Matrix";
    S.lastNormalTrackName = "";
    S.lastMasterTrackName = "";

    S.modeBeforeStep = "";
    S.nativeStepLane = 0;
    S.nativeStepBank = 0;
    S.stepVelocityLevel = 16;
    S.laneSelectStage = 0;
    S.laneSelectTime = 0;
    S.laneSelectTargetBank = 0;
    S.laneSelectTargetPad = 1;
    S.laneSelectVelocity = 0.01;
    S.laneSelectRestoreRec = 0;
    S.laneSelectUseFKey = false;
    S.laneSelectPadSelRetries = 0;
    S.savedStepPageBank = 0;

    S.cbLib = nil;
    S.cbReady = false;
    S.cbEpoch = 0;
    S.cbRev = 0;
    S.cbCol = -1;
    S.cbRow = -1;
    S.cbSeqMode = 0;
    S.cbClipLen = 0;
    S.cbLastSnapSeq = 0;
    S.cbLastCmdId = 0;
    S.cbLastCmdTime = 0;
    S.cbLastPollTime = 0;
    S.cbLastActiveFlag = false;

    S.seqPatterns = {};
    S.seqPolyChordMode = false;
    S.seqHeldStep = nil;
    S.seqPrevMpcPadDown = {};
    for p = 1, 16 do
        S.seqPrevMpcPadDown[p] = false;
    end
    S.seqRng = 1234567;

    S.mappedScriptKnobCCs = {};
    S.mappedQLinkCCs = {};
    S.mappedVirtualPadNotes = {};
    S.mappedScriptPadNotes = {};
    S.cachedNumQLinks = 0;
    S.pollCache = {};

    S.sentButtonLEDs = {};
    S.desiredPadR = {};
    S.desiredPadG = {};
    S.desiredPadB = {};
    S.sentPadR = {};
    S.sentPadG = {};
    S.sentPadB = {};
    for i = 1, C.NUM_PADS do
        S.desiredPadR[i] = 0;
        S.desiredPadG[i] = 0;
        S.desiredPadB[i] = 0;
        S.sentPadR[i] = -1;
        S.sentPadG[i] = -1;
        S.sentPadB[i] = -1;
    end

    S.oledStripes = {};
    S.sentOledStripes = {};
    for s = 1, C.OLED_NUM_STRIPES do
        local stripe = {};
        for b = 1, C.OLED_STRIPE_SIZE do
            stripe[b] = 0;
        end
        S.oledStripes[s] = stripe;
        S.sentOledStripes[s] = nil;
    end
    S.oledDirty = true;
    S.keepaliveStripe = 1;

    S.blinkState = false;
    S.notifyText = nil;
    S.activeParamName = "";
    S.activeParamValue = "";
    S.lastTouchedKnob = 1;
end

-- Low-level MIDI output helpers

function F.sendButtonLED(cc, value, force)
    if force or S.sentButtonLEDs[cc] ~= value then
        S.sentButtonLEDs[cc] = value;
        akaiFire.midiOut.SendMIDICC(midiChannel, cc, value, midiPortIndex);
    end
end

function F.setDesiredPadRGB(padIndex, r, g, b)
    local slot = padIndex + 1;
    if slot >= 1 and slot <= C.NUM_PADS then
        S.desiredPadR[slot] = F.clamp(r, 0, 127);
        S.desiredPadG[slot] = F.clamp(g, 0, 127);
        S.desiredPadB[slot] = F.clamp(b, 0, 127);
    end
end

function F.flushPads(forceAll)
    local bytes = {};
    local count = 0;
    for i = 1, C.NUM_PADS do
        local r = S.desiredPadR[i];
        local g = S.desiredPadG[i];
        local b = S.desiredPadB[i];
        if forceAll or r ~= S.sentPadR[i] or g ~= S.sentPadG[i] or b ~= S.sentPadB[i] then
            S.sentPadR[i] = r;
            S.sentPadG[i] = g;
            S.sentPadB[i] = b;
            count = count + 1;
            local base = (count - 1) * 4;
            bytes[base + 1] = i - 1;
            bytes[base + 2] = r;
            bytes[base + 3] = g;
            bytes[base + 4] = b;
        end
    end

    if count == 0 then
        return;
    end

    local payloadLen = count * 4;
    local chunks = { C.SYSEX_PADS_HEADER, string.char(payloadLen // 128, payloadLen % 128) };
    local idx = 3;
    for i = 1, payloadLen, 4 do
        chunks[idx] = string.char(bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3]);
        idx = idx + 1;
    end
    akaiFire.midiOut.SendMIDISysex(table.concat(chunks), midiPortIndex);
end

-- OLED rendering (128x64 monochrome via 8 stripes of 147 7-bit bytes)

function F.clearOledBuffer()
    for s = 1, C.OLED_NUM_STRIPES do
        local stripe = S.oledStripes[s];
        for b = 1, C.OLED_STRIPE_SIZE do
            stripe[b] = 0;
        end
    end
end

function F.setOledPixel(x, y)
    if x < 0 or x >= C.OLED_WIDTH or y < 0 or y >= C.OLED_HEIGHT then
        return;
    end
    local stripeIdx = (y // 8) + 1;
    local ypos = (y % 8) + 1;
    local xMod7 = (x % 7) + 1;
    local remapBit = C.OLED_BIT_MUTATE[ypos][xMod7];
    local byteIdx = (x // 7) * 8 + (remapBit // 7) + 1;
    local bitMask = 1 << (remapBit % 7);
    local stripe = S.oledStripes[stripeIdx];
    stripe[byteIdx] = stripe[byteIdx] | bitMask;
end

function F.drawOledHLine(y, x0, x1)
    for x = x0, x1 do
        F.setOledPixel(x, y);
    end
end

function F.drawOledText(xStart, yStart, text, maxChars)
    if not text then
        return;
    end
    local str = string.upper(tostring(text));
    local limit = maxChars or 21;
    if #str > limit then
        str = string.sub(str, 1, limit);
    end
    local cursorX = xStart;
    for i = 1, #str do
        local ch = string.sub(str, i, i);
        local glyph = C.FONT_5X7[ch] or C.FONT_5X7[" "];
        for col = 1, 5 do
            local bits = glyph[col];
            if bits ~= 0 then
                for row = 0, 6 do
                    if (bits & (1 << row)) ~= 0 then
                        F.setOledPixel(cursorX + col - 1, yStart + row);
                    end
                end
            end
        end
        cursorX = cursorX + 6;
    end
end

function F.sendOledStripe(stripeIdx)
    local stripe = S.oledStripes[stripeIdx];
    local chars = {};
    for i = 1, C.OLED_STRIPE_SIZE do
        chars[i] = string.char(stripe[i]);
    end
    local header = C.SYSEX_OLED_HEADER .. string.char(stripeIdx - 1, stripeIdx - 1, 0x00, 0x7F);
    akaiFire.midiOut.SendMIDISysex(header .. table.concat(chars), midiPortIndex);

    local copy = {};
    for i = 1, C.OLED_STRIPE_SIZE do
        copy[i] = stripe[i];
    end
    S.sentOledStripes[stripeIdx] = copy;
    S.lastOledSendTime = akaiFire.timer.Now();
end

function F.getModeShortLabel()
    if S.padMode == C.MODE_CLIP then
        return "CLIP";
    elseif S.padMode == C.MODE_TRACK then
        return "TRACK";
    elseif S.padMode == C.MODE_STEP then
        return "STEP";
    elseif S.padMode == C.MODE_SEQ then
        local suffix = F.isClipBridgeReady() and "*" or "";
        if F.isDrumTrack() then
            return "DSEQ" .. suffix;
        elseif S.seqPolyChordMode then
            return "PSEQ" .. suffix;
        end
        return "MSEQ" .. suffix;
    elseif F.isDrumPerfActive() then
        return "DPRF";
    elseif F.isMelodicArpActive() then
        return "ARPP";
    elseif S.padMode == C.MODE_DRUM then
        return F.isDrumTrack() and "DRUM" or "PADS";
    elseif S.padMode == C.MODE_NOTE_PIANO then
        return "PIANO";
    end
    return "NT4TH";
end

function F.getKnobModeLabel()
    if S.knobMode == C.KNOB_MODE_SMART then
        if S.smartPadMixLock then
            return "PAD MIX";
        end
        if S.padMode == C.MODE_CLIP or S.padMode == C.MODE_TRACK then
            return S.altHeld and "MIX S3/4" or "SMART TRK";
        elseif S.padMode == C.MODE_STEP then
            return S.altHeld and "STEP ALT" or "STEP CTRL";
        elseif S.padMode == C.MODE_SEQ then
            if F.isChordSeqActive() then
                return S.altHeld and "POLY ALT" or "POLY CTRL";
            end
            return S.altHeld and "GRID ALT" or "GEN LANE";
        elseif F.isDrumPerfActive() then
            return S.altHeld and "DRUM ALT" or "DRUM PERF";
        elseif S.padMode == C.MODE_DRUM then
            return S.altHeld and "ARP CTRL" or "DRUM MIX";
        end
        return S.altHeld and "TRK MIX" or "ARP CTRL";
    elseif S.knobMode == C.KNOB_MODE_MIXER then
        local firstT = F.getActiveTrackOriginX() + S.mixerBank * 4 + 1;
        return S.altHeld and string.format("PAN T%d-%d", firstT, firstT + 3)
            or string.format("MIX T%d-%d", firstT, firstT + 3);
    elseif S.knobMode == C.KNOB_MODE_GROOVE then
        local showArp = (S.grooveSubMode == 1) ~= S.altHeld;
        return showArp and "ARP CTRL" or "TC GROOVE";
    end
    local firstQ = S.qlinkBank * 4 + 1;
    return string.format("QL %d-%d", firstQ, firstQ + 3);
end

function F.renderOledBuffer()
    F.clearOledBuffer();

    -- Row 0: Mode + Transport icon + BPM
    local recState = mpc.sequencer.RecordState.value;
    local overdubState = mpc.sequencer.OverdubState.value;
    local playing = mpc.sequencer.Playing.value;
    local transportTag = " ";
    if recState ~= 0 then
        transportTag = "R";
    elseif overdubState ~= 0 then
        transportTag = "O";
    elseif playing then
        transportTag = ">";
    end
    local bpm = mpc.sequencer.GetBPM();
    local bpmText = string.format("%.1f BPM", bpm or 0);
    F.drawOledText(1, 2, string.format("%-5s %s", F.getModeShortLabel(), transportTag), 8);
    F.drawOledText(C.OLED_WIDTH - (#bpmText * 6) - 1, 2, bpmText, 10);
    F.drawOledHLine(12, 0, C.OLED_WIDTH - 1);

    -- Row 1: Notification banner (1.5s) or current track name
    if S.notifyText ~= nil and F.elapsedMs(S.notifyStartTime) < C.OLED_NOTIFY_MS then
        F.drawOledText(1, 18, S.notifyText, 21);
    else
        S.notifyText = nil;
        local trackIdx = mpc.tracks.currentTrack.Index.value;
        local trackName = mpc.tracks.currentTrack.Name.value;
        if not trackName or trackName == "" then
            trackName = "(NO TRACK)";
        end
        F.drawOledText(1, 18, string.format("T%d %s", trackIdx + 1, trackName), 21);
    end

    -- Row 2: Knob mode + active parameter name
    local bankLabel = F.getKnobModeLabel();
    if S.activeParamName ~= "" then
        F.drawOledText(1, 36, bankLabel .. " " .. S.activeParamName, 21);
    else
        F.drawOledText(1, 36, bankLabel .. (S.shiftHeld and " [FINE]" or ""), 21);
    end

    -- Row 3: Active parameter value or contextual mode footer
    local line3 = "";
    if S.activeParamValue ~= "" then
        line3 = S.activeParamValue;
    elseif S.padMode == C.MODE_STEP then
        line3 = string.format("PAD %s B:%s VEL %3d%%",
            F.getLanePadLabel(S.nativeStepLane), C.BANK_NAMES[S.nativeStepBank + 1], F.getStepVelocityPercent());
    elseif S.padMode == C.MODE_SEQ then
        local pat = F.getSeqPattern();
        if not F.isChordSeqActive() then
            local grid, isDrum = F.getActiveGridState(pat);
            if S.seqHeldStep ~= nil and S.seqHeldStep.kind == "grid" then
                local lane = F.getGridLane(grid, S.seqHeldStep.laneIdx);
                local st = F.getGridStep(lane, S.seqHeldStep.stepIdx);
                local midTag = isDrum and ("R" .. tostring(st.ratchet)) or ("G" .. tostring(st.gate));
                line3 = string.format("%s S%02d V%d P%d %s %+d",
                    F.getGridLaneLabel(isDrum, S.seqHeldStep.laneIdx), S.seqHeldStep.stepIdx,
                    math.floor(st.vel * 100 + 0.5), st.prob, midTag, st.nudge);
            else
                local lane = grid.lanes[grid.activeLane];
                local lenLbl = (lane and lane.length > 0) and ("L" .. tostring(lane.length)) or "AUTO";
                line3 = string.format("B%d P%d %s %s %s",
                    grid.stepPage + 1, grid.lanePage + 1, F.getGridLaneLabel(isDrum, grid.activeLane),
                    lenLbl, C.SEQ_DIV_NAMES[grid.divIdx]);
            end
        else
            local p = pat.poly;
            local scName = C.SEQ_SCALES[p.scaleIdx].name;
            local rName = C.NOTE_NAMES[p.rootPc + 1];
            if S.seqHeldStep ~= nil and S.seqHeldStep.kind == "poly" then
                local st = F.getPolyStep(p, S.seqHeldStep.stepIdx);
                local cLabel = (st.customNotes and #st.customNotes > 0)
                    and ("C" .. tostring(#st.customNotes))
                    or C.SEQ_CHORD_NAMES[st.chord];
                line3 = string.format("S%02d %s G%d%% P%d%%",
                    S.seqHeldStep.stepIdx, cLabel, st.gate, st.prob);
            else
                line3 = string.format("B%d %s %s O%d %s",
                    p.stepPage + 1, rName, scName, p.octave, C.SEQ_DIV_NAMES[p.divIdx]);
            end
        end
    elseif F.isDrumPerfActive() then
        local bankA = C.BANK_NAMES[S.drumPerfPair * 2 + 1] or "A";
        local bankB = C.BANK_NAMES[S.drumPerfPair * 2 + 2] or "B";
        local lane = F.getCurrentDrumLane() or (S.drumPerfPair * 32);
        local okEn, en = pcall(mpc.sequencer.arpeggiator.GetEnabled);
        local okDv, dv = pcall(mpc.sequencer.quantiser.GetTimeDivision);
        local rptTag = (okEn and en) and "RPT" or "OFF";
        line3 = string.format("%s+%s %s %s %s",
            bankA, bankB, F.getLanePadLabel(lane), rptTag, (okDv and dv) or "1/16");
    elseif F.isMelodicArpActive() then
        local arp = mpc.sequencer.arpeggiator;
        local okEn, en = pcall(arp.GetEnabled);
        local okAct, act = pcall(arp.GetAction);
        local okLat, lat = pcall(arp.GetLatch);
        local okOct, oct = pcall(arp.GetOctaves);
        local okDv, dv = pcall(mpc.sequencer.quantiser.GetTimeDivision);
        local actIdx = (okAct and type(act) == "number") and F.clamp(math.floor(act), 0, 3) or 0;
        local actShort = C.ARP_ACTION_NAMES[actIdx + 1] or "ARP";
        if actShort == "NOTE RPT" then
            actShort = "RPT";
        elseif actShort == "RHYTHM" then
            actShort = "RHY";
        elseif actShort == "PATTERN" then
            actShort = "PAT";
        end
        line3 = string.format("%s:%s %s O%d%s",
            actShort, (okEn and en) and "ON" or "OFF",
            (okDv and dv) or "1/16",
            (okOct and type(oct) == "number") and math.floor(oct) or 1,
            (okLat and lat) and " L" or "");
    elseif S.padMode == C.MODE_DRUM then
        local firstBank = S.drumBankGroup * 4 + 1;
        local curBank = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
        line3 = string.format("BANK %s-%s  CUR:%s",
            C.BANK_NAMES[firstBank], C.BANK_NAMES[firstBank + 3], C.BANK_NAMES[curBank + 1]);
    elseif F.isNoteMode() then
        local tag = (S.padMode == C.MODE_NOTE_PIANO) and "PNO" or "4TH";
        line3 = string.format("%s %s-%s",
            tag, F.getLanePadLabel(S.noteBaseOffset), F.getLanePadLabel(S.noteBaseOffset + F.getNoteSpan()));
    else
        local ap = akaiFire.clipMatrixAperture;
        local ox = F.getActiveTrackOriginX();
        local oy = ap.OriginY.value;
        local mat = (ap.ActiveMatrix.value == "Master") and "M" or "N";
        line3 = string.format("%s T%d-%d S%d-%d", mat, ox + 1, ox + C.PAD_COLS, oy + 1, oy + C.PAD_ROWS);
    end
    F.drawOledText(1, 52, line3, 21);
end

function F.isStripeDifferent(a, b)
    if not b then
        return true;
    end
    for i = 1, C.OLED_STRIPE_SIZE do
        if a[i] ~= b[i] then
            return true;
        end
    end
    return false;
end

function F.flushOled()
    if S.oledDirty then
        F.renderOledBuffer();
        S.oledDirty = false;
    end

    local sent = 0;
    for s = 1, C.OLED_NUM_STRIPES do
        if F.isStripeDifferent(S.oledStripes[s], S.sentOledStripes[s]) then
            F.sendOledStripe(s);
            sent = sent + 1;
            if sent >= C.MAX_OLED_STRIPES_PER_TICK then
                return;
            end
        end
    end

    -- Periodic keepalive so the Fire OLED never enters sleep mode
    if sent == 0 and F.elapsedMs(S.lastOledSendTime) >= C.OLED_KEEPALIVE_MS then
        F.sendOledStripe(S.keepaliveStripe);
        S.keepaliveStripe = (S.keepaliveStripe % C.OLED_NUM_STRIPES) + 1;
    end
end

-- Knob modes: Context-Smart (0), 4-Track Faders (1), Groove TC/Arp (2), Q-Links (3)

function F.getTcDivIndex()
    local ok, div = pcall(mpc.sequencer.quantiser.GetTimeDivision);
    if ok and type(div) == "string" then
        for i, name in ipairs(C.KNOB_TC_DIVS) do
            if name == div then
                return i;
            end
        end
    end
    return 3; -- "1/16"
end

function F.readTcDivDisplay()
    local ok, div = pcall(mpc.sequencer.quantiser.GetTimeDivision);
    return "TC DIV", (ok and div) or "1/16";
end

function F.stepTcDiv(delta)
    local nextIdx = F.clamp(F.getTcDivIndex() + delta, 1, #C.KNOB_TC_DIVS);
    pcall(mpc.sequencer.quantiser.SetTimeDivision, C.KNOB_TC_DIVS[nextIdx]);
end

function F.readTcGrooveDisplay(knobIdx)
    if knobIdx == 0 then
        return F.readTcDivDisplay();
    elseif knobIdx == 1 then
        local ok, sw = pcall(mpc.sequencer.quantiser.GetSwing);
        local pct = ok and type(sw) == "number" and math.floor(50 + sw * 25 + 0.5) or 50;
        return "TC SWING", string.format("%d%%", pct);
    elseif knobIdx == 2 then
        local ok, sh = pcall(mpc.sequencer.quantiser.GetShift);
        return "TC SHIFT", string.format("%+dt", (ok and type(sh) == "number") and math.floor(sh) or 0);
    end
    local ok, st = pcall(mpc.sequencer.quantiser.GetStrength);
    local pct = ok and type(st) == "number" and math.floor(st * 100 + 0.5) or 100;
    return "TC STR", string.format("%d%%", pct);
end

function F.handleTcGrooveKnob(knobIdx, delta)
    if knobIdx == 0 then
        F.stepTcDiv(delta);
    elseif knobIdx == 1 then
        local ok, sw = pcall(mpc.sequencer.quantiser.GetSwing);
        local cur = (ok and type(sw) == "number") and sw or 0.0;
        local inc = (S.shiftHeld and 0.02 or 0.08) * delta;
        pcall(mpc.sequencer.quantiser.SetSwing, F.clamp(cur + inc, 0.0, 1.0));
    elseif knobIdx == 2 then
        local ok, sh = pcall(mpc.sequencer.quantiser.GetShift);
        local cur = (ok and type(sh) == "number") and math.floor(sh) or 0;
        local inc = (S.shiftHeld and 2 or 10) * delta;
        pcall(mpc.sequencer.quantiser.SetShift, F.clamp(cur + inc, -120, 120));
    else
        local ok, st = pcall(mpc.sequencer.quantiser.GetStrength);
        local cur = (ok and type(st) == "number") and st or 1.0;
        local inc = (S.shiftHeld and 0.02 or 0.05) * delta;
        pcall(mpc.sequencer.quantiser.SetStrength, F.clamp(cur + inc, 0.0, 1.0));
    end
end

function F.readArpDisplay(knobIdx)
    local arp = mpc.sequencer.arpeggiator;
    if knobIdx == 0 then
        local ok, v = pcall(arp.GetVariation);
        return "ARP VAR", tostring((ok and type(v) == "number") and math.floor(v) or 0);
    elseif knobIdx == 1 then
        local ok, o = pcall(arp.GetOctaves);
        return "ARP OCT", tostring((ok and type(o) == "number") and math.floor(o) or 1);
    elseif knobIdx == 2 then
        local ok, l = pcall(arp.GetNoteLength);
        local pct = ok and type(l) == "number" and math.floor(l * 100 + 0.5) or 50;
        return "ARP LEN", string.format("%d%%", pct);
    end
    local ok, sw = pcall(arp.GetSwing);
    local pct = ok and type(sw) == "number" and math.floor(50 + (sw - 0.5) * 50 + 0.5) or 50;
    return "ARP SWG", string.format("%d%%", pct);
end

function F.handleArpKnob(knobIdx, delta)
    local arp = mpc.sequencer.arpeggiator;
    if knobIdx == 0 then
        local ok, v = pcall(arp.GetVariation);
        local cur = (ok and type(v) == "number") and math.floor(v) or 0;
        pcall(arp.SetVariation, F.clamp(cur + delta, 0, 8));
    elseif knobIdx == 1 then
        local ok, o = pcall(arp.GetOctaves);
        local cur = (ok and type(o) == "number") and math.floor(o) or 1;
        pcall(arp.SetOctaves, F.clamp(cur + delta, 1, 4));
    elseif knobIdx == 2 then
        local ok, l = pcall(arp.GetNoteLength);
        local cur = (ok and type(l) == "number") and l or 0.5;
        local inc = (S.shiftHeld and 0.02 or 0.05) * delta;
        pcall(arp.SetNoteLength, F.clamp(cur + inc, 0.05, 1.0));
    else
        local ok, sw = pcall(arp.GetSwing);
        local cur = (ok and type(sw) == "number") and sw or 0.5;
        local inc = (S.shiftHeld and 0.01 or 0.04) * delta;
        pcall(arp.SetSwing, F.clamp(cur + inc, 0.5, 1.0));
    end
end

function F.readMultiTrackDisplay(knobIdx)
    local tIdx = F.getActiveTrackOriginX() + S.mixerBank * 4 + knobIdx;
    local lbl = string.format("T%d %s", tIdx + 1, S.altHeld and "PAN" or "VOL");
    if tIdx < 0 or tIdx >= F.getNormalTrackCount() then
        return lbl, "--";
    end
    local tr = mpc.tracks.normalTracks[tIdx];
    if S.altHeld then
        return lbl, F.formatPan(tr.Pan.value);
    end
    return lbl, F.formatDb(tr.VolumeDB.value);
end

function F.handleMultiTrackKnob(knobIdx, step)
    local tIdx = F.getActiveTrackOriginX() + S.mixerBank * 4 + knobIdx;
    if tIdx < 0 or tIdx >= F.getNormalTrackCount() then
        F.showNotify("NO TRACK " .. tostring(tIdx + 1));
        return;
    end
    local tr = mpc.tracks.normalTracks[tIdx];
    if S.altHeld then
        tr.Pan.value = F.clamp(tr.Pan.value + step, 0.0, 1.0);
    else
        tr.Volume.value = F.clamp(tr.Volume.value + step, 0.0, 1.0);
    end
end

function F.countActiveStepsInSpan(stepsTbl, startS, span)
    local hits = 0;
    for i = 1, span do
        local st = stepsTbl[startS + i - 1];
        if st ~= nil and st.active then
            hits = hits + 1;
        end
    end
    return hits;
end

function F.readSeqIdleKnobDisplay(knobIdx)
    local pat = F.getSeqPattern();
    if F.isChordSeqActive() then
        local p = pat.poly;
        if S.altHeld then
            if knobIdx == 0 then
                return "ROOT", C.NOTE_NAMES[p.rootPc + 1];
            elseif knobIdx == 1 then
                return "OCTAVE", tostring(p.octave);
            elseif knobIdx == 2 then
                return "PROB", string.format("%d%%", p.brushProb);
            end
            return "TRK VOL", F.formatDb(mpc.tracks.currentTrack.VolumeDB.value);
        end
        if knobIdx == 0 then
            return "SCALE", C.SEQ_SCALES[p.scaleIdx].name;
        elseif knobIdx == 1 then
            return "CHORD", C.SEQ_CHORD_NAMES[p.brushChord];
        elseif knobIdx == 2 then
            return "GATE", string.format("%d%%", p.brushGate);
        end
        return "STRUM", string.format("%dt", p.brushStrum);
    end

    local grid, isDrum = F.getActiveGridState(pat);
    if S.altHeld then
        if knobIdx == 0 then
            return F.readTcGrooveDisplay(1);
        elseif knobIdx == 1 then
            return F.readTcGrooveDisplay(2);
        elseif knobIdx == 2 then
            return F.readTrackMixDisplay(1);
        end
        return F.readTrackMixDisplay(2);
    end

    local lane = F.getGridLane(grid, grid.activeLane);
    local startS = (lane.length > 0 and lane.length <= C.PAD_COLS) and 1 or (grid.stepPage * C.PAD_COLS + 1);
    local span = (lane.length > 0 and lane.length <= C.PAD_COLS) and lane.length or C.PAD_COLS;
    if knobIdx == 0 then
        local hits = F.countActiveStepsInSpan(lane.steps, startS, span);
        return "EUC HITS", string.format("%d/%d", hits, span);
    elseif knobIdx == 1 then
        return "LANE LEN", (lane.length > 0) and tostring(lane.length) or "AUTO";
    elseif knobIdx == 2 then
        return "ROTATE", F.getGridLaneLabel(isDrum, grid.activeLane);
    end
    if isDrum then
        return F.readPadMixDisplay(0);
    end
    return "TRK VOL", F.formatDb(mpc.tracks.currentTrack.VolumeDB.value);
end

function F.handleSeqIdleKnob(knobIdx, delta, step)
    local pat = F.getSeqPattern();
    if F.isChordSeqActive() then
        local p = pat.poly;
        if S.altHeld then
            if knobIdx == 0 then
                p.rootPc = (p.rootPc + delta) % 12;
                F.syncPolyEvents(pat);
            elseif knobIdx == 1 then
                p.octave = F.clamp(p.octave + delta, 1, 6);
            elseif knobIdx == 2 then
                local inc = (S.shiftHeld and 1 or 5) * delta;
                p.brushProb = F.clamp(p.brushProb + inc, 10, 100);
            else
                local v = mpc.tracks.currentTrack.Volume.value;
                mpc.tracks.currentTrack.Volume.value = F.clamp(v + step, 0.0, 1.0);
            end
        elseif knobIdx == 0 then
            p.scaleIdx = ((p.scaleIdx - 1 + delta) % #C.SEQ_SCALES) + 1;
            F.syncPolyEvents(pat);
        elseif knobIdx == 1 then
            p.brushChord = F.clamp(p.brushChord + delta, 1, #C.SEQ_CHORD_NAMES);
        elseif knobIdx == 2 then
            local inc = (S.shiftHeld and 5 or 15) * delta;
            p.brushGate = F.clamp(p.brushGate + inc, 25, 400);
        else
            local inc = (S.shiftHeld and 1 or 5) * delta;
            p.brushStrum = F.clamp(p.brushStrum + inc, 0, 60);
        end
        F.refreshSeqPads();
        return;
    end

    local grid, isDrum = F.getActiveGridState(pat);
    if S.altHeld then
        if knobIdx == 0 then
            F.handleTcGrooveKnob(1, delta);
        elseif knobIdx == 1 then
            F.handleTcGrooveKnob(2, delta);
        elseif knobIdx == 2 then
            F.handleTrackMixKnob(1, step);
        else
            F.handleTrackMixKnob(2, step);
        end
        return;
    end

    local laneIdx = grid.activeLane;
    local lane = F.getGridLane(grid, laneIdx);
    if knobIdx == 0 then
        local startS = (lane.length > 0 and lane.length <= C.PAD_COLS) and 1 or (grid.stepPage * C.PAD_COLS + 1);
        local span = (lane.length > 0 and lane.length <= C.PAD_COLS) and lane.length or C.PAD_COLS;
        local curHits = F.countActiveStepsInSpan(lane.steps, startS, span);
        local nextHits = F.clamp(curHits + delta, 0, span);
        local mask = F.buildEuclideanMask(span, nextHits);
        for i = 1, span do
            if mask[i] then
                F.getGridStep(lane, startS + i - 1).active = true;
            else
                lane.steps[startS + i - 1] = nil;
            end
        end
        F.syncGridLaneEvents(pat, laneIdx);
        F.refreshSeqPads();
    elseif knobIdx == 1 then
        lane.length = F.clamp(lane.length + delta, 0, 64);
        F.syncGridLaneEvents(pat, laneIdx);
        F.refreshSeqPads();
    elseif knobIdx == 2 then
        F.rotateGridLane(pat, laneIdx, (delta > 0) and 1 or -1);
        F.refreshSeqPads();
    else
        if isDrum then
            F.handlePadMixKnob(0, step);
        else
            local v = mpc.tracks.currentTrack.Volume.value;
            mpc.tracks.currentTrack.Volume.value = F.clamp(v + step, 0.0, 1.0);
        end
    end
end

function F.readSmartKnobDisplay(knobIdx)
    if S.smartPadMixLock then
        return F.readPadMixDisplay(knobIdx);
    end
    if S.padMode == C.MODE_CLIP or S.padMode == C.MODE_TRACK then
        return F.readTrackMixDisplay(knobIdx);
    elseif S.padMode == C.MODE_STEP then
        if S.altHeld then
            if knobIdx == 0 then
                return "STEP VEL", string.format("%d%%", F.getStepVelocityPercent());
            elseif knobIdx == 1 then
                return F.readTcGrooveDisplay(2);
            elseif knobIdx == 2 then
                return "TRK VOL", F.formatDb(mpc.tracks.currentTrack.VolumeDB.value);
            end
            return F.readTrackMixDisplay(1);
        end
        if knobIdx == 0 then
            return F.readTcDivDisplay();
        elseif knobIdx == 1 then
            return F.readTcGrooveDisplay(1);
        elseif knobIdx == 2 then
            return F.readPadMixDisplay(0);
        end
        return F.readPadMixDisplay(1);
    elseif S.padMode == C.MODE_SEQ then
        return F.readSeqIdleKnobDisplay(knobIdx);
    elseif F.isDrumPerfActive() then
        if S.altHeld then
            if knobIdx == 0 then
                return F.readArpDisplay(0);
            elseif knobIdx == 1 then
                return F.readArpDisplay(1);
            elseif knobIdx == 2 then
                return "TRK VOL", F.formatDb(mpc.tracks.currentTrack.VolumeDB.value);
            end
            return F.readTrackMixDisplay(2);
        end
        if knobIdx == 0 then
            return F.readPadMixDisplay(0);
        elseif knobIdx == 1 then
            return F.readPadMixDisplay(1);
        elseif knobIdx == 2 then
            return F.readArpDisplay(2);
        end
        return F.readArpDisplay(3);
    elseif S.padMode == C.MODE_DRUM then
        if S.altHeld then
            return F.readArpDisplay(knobIdx);
        end
        if knobIdx == 0 then
            return F.readPadMixDisplay(0);
        elseif knobIdx == 1 then
            return F.readPadMixDisplay(1);
        elseif knobIdx == 2 then
            return "TRK VOL", F.formatDb(mpc.tracks.currentTrack.VolumeDB.value);
        end
        return F.readTrackMixDisplay(2);
    end
    -- NOTE / ARPP modes
    if S.altHeld then
        return F.readTrackMixDisplay(knobIdx);
    end
    return F.readArpDisplay(knobIdx);
end

function F.handleSmartKnob(knobIdx, delta, step)
    if S.smartPadMixLock then
        F.handlePadMixKnob(knobIdx, step);
        return;
    end
    if S.padMode == C.MODE_CLIP or S.padMode == C.MODE_TRACK then
        F.handleTrackMixKnob(knobIdx, step);
    elseif S.padMode == C.MODE_STEP then
        if S.altHeld then
            if knobIdx == 0 then
                S.stepVelocityLevel = F.clamp(S.stepVelocityLevel + delta, 1, 16);
                F.refreshStepPads();
            elseif knobIdx == 1 then
                F.handleTcGrooveKnob(2, delta);
            elseif knobIdx == 2 then
                local v = mpc.tracks.currentTrack.Volume.value;
                mpc.tracks.currentTrack.Volume.value = F.clamp(v + step, 0.0, 1.0);
            else
                F.handleTrackMixKnob(1, step);
            end
        elseif knobIdx == 0 then
            F.stepTcDiv(delta);
        elseif knobIdx == 1 then
            F.handleTcGrooveKnob(1, delta);
        elseif knobIdx == 2 then
            F.handlePadMixKnob(0, step);
        else
            F.handlePadMixKnob(1, step);
        end
    elseif S.padMode == C.MODE_SEQ then
        F.handleSeqIdleKnob(knobIdx, delta, step);
    elseif F.isDrumPerfActive() then
        if S.altHeld then
            if knobIdx == 0 then
                F.handleArpKnob(0, delta);
            elseif knobIdx == 1 then
                F.handleArpKnob(1, delta);
            elseif knobIdx == 2 then
                local v = mpc.tracks.currentTrack.Volume.value;
                mpc.tracks.currentTrack.Volume.value = F.clamp(v + step, 0.0, 1.0);
            else
                F.handleTrackMixKnob(2, step);
            end
        elseif knobIdx == 0 then
            F.handlePadMixKnob(0, step);
        elseif knobIdx == 1 then
            F.handlePadMixKnob(1, step);
        elseif knobIdx == 2 then
            F.handleArpKnob(2, delta);
        else
            F.handleArpKnob(3, delta);
        end
    elseif S.padMode == C.MODE_DRUM then
        if S.altHeld then
            F.handleArpKnob(knobIdx, delta);
        elseif knobIdx == 0 then
            F.handlePadMixKnob(0, step);
        elseif knobIdx == 1 then
            F.handlePadMixKnob(1, step);
        elseif knobIdx == 2 then
            local v = mpc.tracks.currentTrack.Volume.value;
            mpc.tracks.currentTrack.Volume.value = F.clamp(v + step, 0.0, 1.0);
        else
            F.handleTrackMixKnob(2, step);
        end
    else
        -- NOTE / ARPP modes
        if S.altHeld then
            F.handleTrackMixKnob(knobIdx, step);
        else
            F.handleArpKnob(knobIdx, delta);
        end
    end
end

function F.readTrackMixDisplay(knobIdx)
    local tIdx = F.resolveCurrentNormalTrackIndex();
    if tIdx < 0 then
        return "NO TRACK", "--";
    end
    local track = mpc.tracks.normalTracks[tIdx];
    if knobIdx == 0 then
        return "VOL", F.formatDb(track.VolumeDB.value);
    elseif knobIdx == 1 then
        return "PAN", F.formatPan(track.Pan.value);
    elseif knobIdx == 2 then
        if S.altHeld then
            return "SEND3", F.formatPercent(track.Send3.value);
        end
        return "SEND1", F.formatPercent(track.Send1.value);
    else
        if S.altHeld then
            return "SEND4", F.formatPercent(track.Send4.value);
        end
        return "SEND2", F.formatPercent(track.Send2.value);
    end
end

function F.readPadMixDisplay(knobIdx)
    if knobIdx == 0 then
        local ok, db = pcall(function()
            return mpc.tracks.currentTrack.currentInstrument.VolumeDB.value;
        end);
        return "PAD VOL", ok and F.formatDb(db) or "--";
    elseif knobIdx == 1 then
        local ok, pan = pcall(function()
            return mpc.tracks.currentTrack.currentInstrument.Pan.value;
        end);
        return "PAD PAN", ok and F.formatPan(pan) or "--";
    elseif knobIdx == 2 then
        return "TRK VOL", F.formatDb(mpc.tracks.currentTrack.VolumeDB.value);
    end
    local tIdx = F.resolveCurrentNormalTrackIndex();
    if tIdx < 0 then
        return "TRK PAN", "--";
    end
    return "TRK PAN", F.formatPan(mpc.tracks.normalTracks[tIdx].Pan.value);
end

function F.readScriptKnobDisplay(knobIdx)
    if S.knobMode == C.KNOB_MODE_SMART then
        return F.readSmartKnobDisplay(knobIdx);
    elseif S.knobMode == C.KNOB_MODE_MIXER then
        return F.readMultiTrackDisplay(knobIdx);
    elseif S.knobMode == C.KNOB_MODE_GROOVE then
        local showArp = (S.grooveSubMode == 1) ~= S.altHeld;
        if showArp then
            return F.readArpDisplay(knobIdx);
        end
        return F.readTcGrooveDisplay(knobIdx);
    end
    return F.readTrackMixDisplay(knobIdx);
end

function F.handleTrackMixKnob(knobIdx, step)
    local tIdx = F.resolveCurrentNormalTrackIndex();
    if tIdx < 0 then
        F.showNotify("NO NORMAL TRACK");
        return;
    end
    local track = mpc.tracks.normalTracks[tIdx];
    if knobIdx == 0 then
        track.Volume.value = F.clamp(track.Volume.value + step, 0.0, 1.0);
    elseif knobIdx == 1 then
        track.Pan.value = F.clamp(track.Pan.value + step, 0.0, 1.0);
    elseif knobIdx == 2 then
        if S.altHeld then
            track.Send3.value = F.clamp(track.Send3.value + step, 0.0, 1.0);
        else
            track.Send1.value = F.clamp(track.Send1.value + step, 0.0, 1.0);
        end
    else
        if S.altHeld then
            track.Send4.value = F.clamp(track.Send4.value + step, 0.0, 1.0);
        else
            track.Send2.value = F.clamp(track.Send2.value + step, 0.0, 1.0);
        end
    end
end

function F.handlePadMixKnob(knobIdx, step)
    if knobIdx == 0 then
        local ok = pcall(function()
            local v = mpc.tracks.currentTrack.currentInstrument.Volume.value;
            mpc.tracks.currentTrack.currentInstrument.Volume.value = F.clamp(v + step, 0.0, 1.0);
        end);
        if not ok then
            F.showNotify("NO PAD VOL");
        end
    elseif knobIdx == 1 then
        local ok = pcall(function()
            local p = mpc.tracks.currentTrack.currentInstrument.Pan.value;
            mpc.tracks.currentTrack.currentInstrument.Pan.value = F.clamp(p + step, 0.0, 1.0);
        end);
        if not ok then
            F.showNotify("NO PAD PAN");
        end
    elseif knobIdx == 2 then
        local v = mpc.tracks.currentTrack.Volume.value;
        mpc.tracks.currentTrack.Volume.value = F.clamp(v + step, 0.0, 1.0);
    else
        local tIdx = F.resolveCurrentNormalTrackIndex();
        if tIdx >= 0 then
            local tr = mpc.tracks.normalTracks[tIdx];
            tr.Pan.value = F.clamp(tr.Pan.value + step, 0.0, 1.0);
        else
            F.showNotify("NO NORMAL TRACK");
        end
    end
end

function F.handleScriptKnob(knobIdx, rawValue)
    local delta = F.decodeRelativeCC(rawValue);
    if delta == 0 then
        return;
    end
    local step = (S.shiftHeld and C.MIXER_STEP_FINE or C.MIXER_STEP_COARSE) * delta;
    S.lastTouchedKnob = knobIdx + 1;

    if S.knobMode == C.KNOB_MODE_SMART then
        F.handleSmartKnob(knobIdx, delta, step);
    elseif S.knobMode == C.KNOB_MODE_MIXER then
        F.handleMultiTrackKnob(knobIdx, step);
    elseif S.knobMode == C.KNOB_MODE_GROOVE then
        local showArp = (S.grooveSubMode == 1) ~= S.altHeld;
        if showArp then
            F.handleArpKnob(knobIdx, delta);
        else
            F.handleTcGrooveKnob(knobIdx, delta);
        end
    else
        F.handleTrackMixKnob(knobIdx, step);
    end

    S.activeParamName, S.activeParamValue = F.readScriptKnobDisplay(knobIdx);
    S.oledDirty = true;
end

function F.updateBankLED()
    F.sendButtonLED(C.CC_BANK_LEDS, C.BANK_LED_MODES[S.knobMode + 1] or C.BANK_LED_OFF);
end

function F.clearKnobMappings()
    for _, cc in ipairs(S.mappedQLinkCCs) do
        akaiFire.mappings.controlSurface.qlinks.RemoveInfiniteCCToQLink(midiChannel, cc);
    end
    S.mappedQLinkCCs = {};

    for _, cc in ipairs(S.mappedScriptKnobCCs) do
        akaiFire.mappings.script.RemoveCCToScript(midiChannel, cc);
    end
    S.mappedScriptKnobCCs = {};
end

function F.applyKnobMappings()
    F.clearKnobMappings();
    if S.padMode == C.MODE_SEQ and S.seqHeldStep ~= nil then
        for _, cc in ipairs(C.KNOB_CCS) do
            akaiFire.mappings.script.AddCCToScript(midiChannel, cc);
            S.mappedScriptKnobCCs[#S.mappedScriptKnobCCs + 1] = cc;
        end
        S.activeParamName, S.activeParamValue = F.readSeqStepKnobDisplay(S.lastTouchedKnob - 1);
    elseif S.knobMode ~= C.KNOB_MODE_QLINK then
        for _, cc in ipairs(C.KNOB_CCS) do
            akaiFire.mappings.script.AddCCToScript(midiChannel, cc);
            S.mappedScriptKnobCCs[#S.mappedScriptKnobCCs + 1] = cc;
        end
        S.activeParamName, S.activeParamValue = F.readScriptKnobDisplay(S.lastTouchedKnob - 1);
    else
        S.cachedNumQLinks = mpc.controlSurface.qlinks.GetNumQLinks();
        local baseIdx = S.qlinkBank * 4;
        for i, cc in ipairs(C.KNOB_CCS) do
            local qIdx = baseIdx + (i - 1);
            if qIdx < S.cachedNumQLinks then
                akaiFire.mappings.controlSurface.qlinks.AddInfiniteCCToQLink(midiChannel, cc, qIdx);
                S.mappedQLinkCCs[#S.mappedQLinkCCs + 1] = cc;
            end
        end
        akaiFire.mappings.controlSurface.qlinks.SetQLinkFineAdjust(S.shiftHeld);

        local previewIdx = baseIdx + (S.lastTouchedKnob - 1);
        if previewIdx < S.cachedNumQLinks and mpc.controlSurface.qlinks[previewIdx] then
            S.activeParamName = mpc.controlSurface.qlinks[previewIdx].TargetName.value or "";
            S.activeParamValue = mpc.controlSurface.qlinks[previewIdx].ValueString.value or "";
        else
            S.activeParamName = "";
            S.activeParamValue = "";
        end
    end
    F.updateBankLED();
    S.oledDirty = true;
end

-- Pad mapping management

function F.clearPadMappings()
    for _, note in ipairs(S.mappedScriptPadNotes) do
        akaiFire.mappings.script.RemoveNoteToScript(midiChannel, note);
    end
    S.mappedScriptPadNotes = {};

    for _, note in ipairs(S.mappedVirtualPadNotes) do
        akaiFire.mappings.pads.RemoveNoteToVirtualPad(midiChannel, note);
    end
    S.mappedVirtualPadNotes = {};
    S.padMappingKind = "none";
end

function F.applyPadMappings()
    F.clearPadMappings();
    if S.padMode == C.MODE_CLIP or S.padMode == C.MODE_TRACK then
        for offset = 0, C.NUM_PADS - 1 do
            local note = C.FIRST_PAD_NOTE + offset;
            akaiFire.mappings.script.AddNoteToScript(midiChannel, note);
            S.mappedScriptPadNotes[#S.mappedScriptPadNotes + 1] = note;
        end
        S.padMappingKind = "script";
    elseif S.padMode == C.MODE_STEP or S.padMode == C.MODE_SEQ then
        -- All 64 pads script-handled in both Native Step Seq and Creative Seq
        for offset = 0, C.NUM_PADS - 1 do
            local note = C.FIRST_PAD_NOTE + offset;
            akaiFire.mappings.script.AddNoteToScript(midiChannel, note);
            S.mappedScriptPadNotes[#S.mappedScriptPadNotes + 1] = note;
        end
        S.padMappingKind = "script";
    elseif F.isDrumPerfActive() then
        -- Hybrid 8+8 DPRF: Cols 0-7 = 2 full 4x4 drum banks (virtual), Cols 8-15 = Roll/16-Lvl (script)
        for row = 0, C.PAD_ROWS - 1 do
            for col = 0, C.PAD_COLS - 1 do
                local note = C.FIRST_PAD_NOTE + row * C.PAD_COLS + col;
                if col < 8 then
                    local vp = F.drumPerfCoordsToVirtualPad(col, row);
                    akaiFire.mappings.pads.AddNoteToVirtualPad(midiChannel, note, vp);
                    S.mappedVirtualPadNotes[#S.mappedVirtualPadNotes + 1] = note;
                else
                    akaiFire.mappings.script.AddNoteToScript(midiChannel, note);
                    S.mappedScriptPadNotes[#S.mappedScriptPadNotes + 1] = note;
                end
            end
        end
        S.padMappingKind = "hybrid";
    elseif F.isMelodicArpActive() then
        -- Hybrid ARPP: Rows 0-1 = Live Arp Deck (script), Rows 2-3 = 32-pad 4ths strip (virtual)
        S.noteBaseOffset = F.clamp(S.noteBaseOffset, 0, F.getMaxNoteBase());
        for row = 0, C.PAD_ROWS - 1 do
            for col = 0, C.PAD_COLS - 1 do
                local note = C.FIRST_PAD_NOTE + row * C.PAD_COLS + col;
                if row <= 1 then
                    akaiFire.mappings.script.AddNoteToScript(midiChannel, note);
                    S.mappedScriptPadNotes[#S.mappedScriptPadNotes + 1] = note;
                else
                    local vp = F.arpStripCoordsToVirtualPad(col, row);
                    akaiFire.mappings.pads.AddNoteToVirtualPad(midiChannel, note, vp);
                    S.mappedVirtualPadNotes[#S.mappedVirtualPadNotes + 1] = note;
                end
            end
        end
        S.padMappingKind = "hybrid";
    elseif S.padMode == C.MODE_DRUM then
        for row = 0, C.PAD_ROWS - 1 do
            for col = 0, C.PAD_COLS - 1 do
                local note = C.FIRST_PAD_NOTE + row * C.PAD_COLS + col;
                local vp = F.drumCoordsToVirtualPad(col, row);
                akaiFire.mappings.pads.AddNoteToVirtualPad(midiChannel, note, vp);
                S.mappedVirtualPadNotes[#S.mappedVirtualPadNotes + 1] = note;
            end
        end
        S.padMappingKind = "virtual";
    elseif S.padMode == C.MODE_NOTE_PIANO then
        S.noteBaseOffset = F.clamp(S.noteBaseOffset, 0, F.getMaxNoteBase());
        for row = 0, C.PAD_ROWS - 1 do
            for col = 0, C.PAD_COLS - 1 do
                local note = C.FIRST_PAD_NOTE + row * C.PAD_COLS + col;
                local vp = F.pianoCoordsToVirtualPad(col, row);
                if vp >= 0 then
                    akaiFire.mappings.pads.AddNoteToVirtualPad(midiChannel, note, vp);
                    S.mappedVirtualPadNotes[#S.mappedVirtualPadNotes + 1] = note;
                else
                    -- Route gap pads to script no-op so they remain silent
                    akaiFire.mappings.script.AddNoteToScript(midiChannel, note);
                    S.mappedScriptPadNotes[#S.mappedScriptPadNotes + 1] = note;
                end
            end
        end
        S.padMappingKind = "hybrid";
    elseif S.padMode == C.MODE_NOTE_4TH then
        S.noteBaseOffset = F.clamp(S.noteBaseOffset, 0, F.getMaxNoteBase());
        for row = 0, C.PAD_ROWS - 1 do
            for col = 0, C.PAD_COLS - 1 do
                local note = C.FIRST_PAD_NOTE + row * C.PAD_COLS + col;
                local vp = F.note4thCoordsToVirtualPad(col, row);
                akaiFire.mappings.pads.AddNoteToVirtualPad(midiChannel, note, vp);
                S.mappedVirtualPadNotes[#S.mappedVirtualPadNotes + 1] = note;
            end
        end
        S.padMappingKind = "virtual";
    end
end

-- LED state calculation

function F.clipColorForState(state, argb, trackArmed)
    if state == 0 then
        return 0, 0, 0;
    elseif state == 1 then
        if trackArmed then
            return 16, 0, 0;
        end
        return 0, 0, 0;
    end

    local br, bg, bb = F.argbToRgb7(argb, 48, 48, 12);
    if state == 2 then
        return F.scaleRgb(br, bg, bb, 0.25);
    elseif state == 3 then
        if S.blinkState then
            return 0, 127, 0;
        end
        return F.scaleRgb(br, bg, bb, 0.35);
    elseif state == 4 then
        return br, bg, bb;
    elseif state == 5 then
        if S.blinkState then
            return br, bg, bb;
        end
        return 0, 0, 0;
    elseif state == 6 then
        if S.blinkState then
            return 127, 0, 0;
        end
        return 0, 0, 0;
    elseif state == 7 then
        return 127, 0, 0;
    elseif state == 8 then
        if S.blinkState then
            return 127, 0, 0;
        end
        return F.scaleRgb(br, bg, bb, 0.25);
    elseif state == 9 then
        if S.blinkState then
            return 127, 48, 0;
        end
        return 40, 0, 0;
    elseif state == 10 then
        return 127, 48, 0;
    elseif state == 11 then
        if S.blinkState then
            return 127, 48, 0;
        end
        return br, bg, bb;
    end
    return 0, 0, 0;
end

function F.refreshClipPads()
    local ap = akaiFire.clipMatrixAperture;
    local isNormalMatrix = ap.ActiveMatrix.value ~= "Master";
    local normalCount = F.getNormalTrackCount();
    local originX = ap.OriginX.value;

    for col = 0, C.PAD_COLS - 1 do
        local gCol = originX + col;
        if isNormalMatrix and gCol == normalCount then
            -- Single dim cool-white "+" pad on Row 0 (distinct from real 4-row tracks)
            F.setDesiredPadRGB(col, 18, 18, 22);
            for row = 1, C.PAD_ROWS - 1 do
                F.setDesiredPadRGB(row * C.PAD_COLS + col, 0, 0, 0);
            end
        elseif isNormalMatrix and gCol > normalCount then
            for row = 0, C.PAD_ROWS - 1 do
                F.setDesiredPadRGB(row * C.PAD_COLS + col, 0, 0, 0);
            end
        else
            local trackArmed = false;
            if isNormalMatrix and gCol >= 0 and gCol < normalCount then
                trackArmed = mpc.tracks.normalTracks[gCol].RecArm.value;
            end
            for row = 0, C.PAD_ROWS - 1 do
                local clip = ap.clipProperties[col][row];
                local r, g, b = F.clipColorForState(clip.State.value, clip.Colour.value, trackArmed);
                F.setDesiredPadRGB(row * C.PAD_COLS + col, r, g, b);
            end
        end
    end
end

function F.refreshTrackPads()
    local originX = F.getActiveTrackOriginX();
    local normalCount = F.getNormalTrackCount();
    local curName = mpc.tracks.currentTrack.Name.value;

    for col = 0, C.PAD_COLS - 1 do
        local tIdx = originX + col;
        if tIdx >= 0 and tIdx < normalCount then
            local tr = mpc.tracks.normalTracks[tIdx];
            local trR, trG, trB = F.argbToRgb7(tr.Colour.value, 48, 48, 48);

            -- Row 0: Select
            if tr.Name.value == curName then
                F.setDesiredPadRGB(col, 127, 127, 127);
            else
                local sr, sg, sb = F.scaleRgb(trR, trG, trB, 0.35);
                F.setDesiredPadRGB(col, sr, sg, sb);
            end

            -- Row 1: Mute (green = active, orange = muted)
            if tr.Mute.value then
                F.setDesiredPadRGB(C.PAD_COLS + col, 64, 16, 0);
            else
                F.setDesiredPadRGB(C.PAD_COLS + col, 0, 96, 16);
            end

            -- Row 2: Solo (bright blue = soloed, dim blue = off)
            if tr.Solo.value then
                F.setDesiredPadRGB(C.PAD_COLS * 2 + col, 0, 80, 127);
            else
                F.setDesiredPadRGB(C.PAD_COLS * 2 + col, 0, 8, 24);
            end

            -- Row 3: Rec Arm (bright red = armed, dim red = off)
            if tr.RecArm.value then
                F.setDesiredPadRGB(C.PAD_COLS * 3 + col, 127, 0, 0);
            else
                F.setDesiredPadRGB(C.PAD_COLS * 3 + col, 24, 0, 0);
            end
        elseif tIdx == normalCount then
            -- Single dim cool-white "+" pad on Row 0 matching Clip Matrix
            F.setDesiredPadRGB(col, 18, 18, 22);
            for row = 1, C.PAD_ROWS - 1 do
                F.setDesiredPadRGB(row * C.PAD_COLS + col, 0, 0, 0);
            end
        else
            for row = 0, C.PAD_ROWS - 1 do
                F.setDesiredPadRGB(row * C.PAD_COLS + col, 0, 0, 0);
            end
        end
    end
end

function F.renderVelocityBarRow(row, level)
    local selCol = F.clamp(level, 1, 16) - 1;
    local rowBase = row * C.PAD_COLS;
    for col = 0, C.PAD_COLS - 1 do
        local idx = rowBase + col;
        if col == selCol then
            F.setDesiredPadRGB(idx, 127, 127, 127);
        elseif col < selCol then
            if col <= 4 then
                F.setDesiredPadRGB(idx, 0, 48, 110);
            elseif col <= 8 then
                F.setDesiredPadRGB(idx, 16, 96, 20);
            elseif col <= 11 then
                F.setDesiredPadRGB(idx, 110, 76, 0);
            else
                F.setDesiredPadRGB(idx, 127, 24, 0);
            end
        elseif col == 3 or col == 7 or col == 11 or col == 15 then
            F.setDesiredPadRGB(idx, 8, 8, 12);
        else
            F.setDesiredPadRGB(idx, 0, 0, 0);
        end
    end
end

function F.refreshStepPads()
    local curName = mpc.tracks.currentTrack.Name.value;
    local normalCount = F.getNormalTrackCount();
    local originX = F.getActiveTrackOriginX();

    -- Row 0: Steps 1-16 mirroring live MPC physical pad colours
    for col = 0, C.PAD_COLS - 1 do
        local argb = mpc.controlSurface.pads[col].Colour.value;
        local r, g, b = F.argbToRgb7(argb, 0, 0, 0);
        if r == 0 and g == 0 and b == 0 and (col % 4) == 0 then
            if col == 0 then
                r, g, b = 14, 14, 16;
            else
                r, g, b = 10, 10, 12;
            end
        end
        F.setDesiredPadRGB(col, r, g, b);
    end

    -- Row 1: 16 drum pad / lane pickers in nativeStepBank
    local bankBase = S.nativeStepBank * 16;
    for col = 0, C.PAD_COLS - 1 do
        local vp = bankBase + col;
        if vp == S.nativeStepLane then
            F.setDesiredPadRGB(C.PAD_COLS + col, 127, 127, 127);
        else
            local argb = mpc.controlSurface.pads.virtual[vp].Colour.value;
            local r, g, b = F.argbToRgb7(argb, 0, 0, 0);
            if r == 0 and g == 0 and b == 0 then
                F.setDesiredPadRGB(C.PAD_COLS + col, 14, 28, 38);
            else
                local sr, sg, sb = F.scaleRgb(r, g, b, 0.70);
                F.setDesiredPadRGB(C.PAD_COLS + col, sr, sg, sb);
            end
        end
    end

    -- Row 2: 16 Track Select
    for col = 0, C.PAD_COLS - 1 do
        local tIdx = originX + col;
        if tIdx >= 0 and tIdx < normalCount then
            local tr = mpc.tracks.normalTracks[tIdx];
            if tr.Name.value == curName then
                F.setDesiredPadRGB(C.PAD_COLS * 2 + col, 127, 127, 127);
            else
                local trR, trG, trB = F.argbToRgb7(tr.Colour.value, 48, 48, 48);
                local sr, sg, sb = F.scaleRgb(trR, trG, trB, 0.35);
                F.setDesiredPadRGB(C.PAD_COLS * 2 + col, sr, sg, sb);
            end
        else
            F.setDesiredPadRGB(C.PAD_COLS * 2 + col, 0, 0, 0);
        end
    end

    -- Row 3: 16-level Step Velocity Bar (6%..100%)
    F.renderVelocityBarRow(3, S.stepVelocityLevel);
end

function F.refreshDrumPads()
    local curBank = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
    for row = 0, C.PAD_ROWS - 1 do
        for col = 0, C.PAD_COLS - 1 do
            local vp = F.drumCoordsToVirtualPad(col, row);
            local argb = mpc.controlSurface.pads.virtual[vp].Colour.value;
            local r, g, b = F.argbToRgb7(argb, 0, 0, 0);
            if r == 0 and g == 0 and b == 0 and (vp // 16) == curBank then
                r, g, b = 4, 4, 8;
            end
            F.setDesiredPadRGB(row * C.PAD_COLS + col, r, g, b);
        end
    end
end

function F.refreshPerfPads()
    local arp = mpc.sequencer.arpeggiator;
    local okEn, arpEnabled = pcall(arp.GetEnabled);
    arpEnabled = (okEn and arpEnabled == true);
    local okLat, arpLatch = pcall(arp.GetLatch);
    arpLatch = (okLat and arpLatch == true);
    local okLM, arpLatchMode = pcall(arp.GetLatchMode);
    arpLatchMode = (okLM and type(arpLatchMode) == "number") and math.floor(arpLatchMode) or 0;
    local okAct, arpAction = pcall(arp.GetAction);
    arpAction = (okAct and type(arpAction) == "number") and F.clamp(math.floor(arpAction), 0, 3) or 0;
    local okOct, arpOct = pcall(arp.GetOctaves);
    arpOct = (okOct and type(arpOct) == "number") and F.clamp(math.floor(arpOct), 1, 4) or 1;
    local okVel, arpVel = pcall(arp.GetVelocity);
    arpVel = (okVel and type(arpVel) == "number") and math.floor(arpVel) or 0;
    local okDv, curDiv = pcall(mpc.sequencer.quantiser.GetTimeDivision);
    if not okDv or type(curDiv) ~= "string" then
        curDiv = "1/16";
    end
    local patIdx = F.getActiveArpPatternIndex(arpAction);
    local curPopup = mpc.engineMode.CurrentPopup.value;

    if F.isDrumPerfActive() then
        local curBank = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
        local activeLane = F.getCurrentDrumLane() or (S.drumPerfPair * 32);

        -- Left half (Cols 0-7): 2 full 4x4 drum banks side-by-side
        for row = 0, C.PAD_ROWS - 1 do
            for col = 0, 7 do
                local vp = F.drumPerfCoordsToVirtualPad(col, row);
                local argb = mpc.controlSurface.pads.virtual[vp].Colour.value;
                local r, g, b = F.argbToRgb7(argb, 0, 0, 0);
                if r == 0 and g == 0 and b == 0 then
                    if vp == activeLane then
                        r, g, b = 16, 16, 22;
                    elseif (vp // 16) == curBank then
                        r, g, b = 4, 4, 8;
                    end
                end
                F.setDesiredPadRGB(row * C.PAD_COLS + col, r, g, b);
            end
        end

        -- Right half Row 0 (Cols 8-15): 8 Roll/Repeat Rates (1/4..1/64)
        for col = 8, 15 do
            local idx = col - 7;
            if C.PERF_RATE_DIVS[idx] == curDiv then
                if arpEnabled then
                    F.setDesiredPadRGB(col, 127, 110, 24);
                else
                    F.setDesiredPadRGB(col, 88, 72, 16);
                end
            elseif C.PERF_TRIPLET_IDX[idx] then
                F.setDesiredPadRGB(col, 20, 8, 4);
            else
                F.setDesiredPadRGB(col, 16, 12, 0);
            end
        end

        -- Right half Row 1 (Cols 8-15): Roll / Rhythm Controls
        if arpEnabled then
            F.setDesiredPadRGB(C.PAD_COLS + 8, 0, 127, 24);
        else
            F.setDesiredPadRGB(C.PAD_COLS + 8, 0, 18, 4);
        end
        if S.perfMomentaryRoll ~= nil then
            F.setDesiredPadRGB(C.PAD_COLS + 9, 127, 127, 40);
        else
            F.setDesiredPadRGB(C.PAD_COLS + 9, 48, 30, 0);
        end
        if arpLatch then
            F.setDesiredPadRGB(C.PAD_COLS + 10, 0, 110, 127);
        else
            F.setDesiredPadRGB(C.PAD_COLS + 10, 0, 14, 20);
        end
        if arpAction == 2 then
            F.setDesiredPadRGB(C.PAD_COLS + 11, 110, 0, 127);
        elseif arpAction == 1 then
            F.setDesiredPadRGB(C.PAD_COLS + 11, 127, 64, 0);
        else
            F.setDesiredPadRGB(C.PAD_COLS + 11, 20, 24, 48);
        end
        F.setDesiredPadRGB(C.PAD_COLS + 12, 28, 12, 48);
        F.setDesiredPadRGB(C.PAD_COLS + 13, 64, 24, 110);
        if arpVel == 3 then
            F.setDesiredPadRGB(C.PAD_COLS + 14, 127, 20, 0);
        elseif arpVel == 2 then
            F.setDesiredPadRGB(C.PAD_COLS + 14, 110, 64, 0);
        elseif arpVel == 5 then
            F.setDesiredPadRGB(C.PAD_COLS + 14, 0, 56, 110);
        else
            F.setDesiredPadRGB(C.PAD_COLS + 14, 24, 64, 24);
        end
        if curPopup == "Sixteen Level" or curPopup == "Arpeggiator" then
            F.setDesiredPadRGB(C.PAD_COLS + 15, 0, 110, 96);
        else
            F.setDesiredPadRGB(C.PAD_COLS + 15, 12, 36, 36);
        end

        -- Right half Rows 2-3 (Cols 8-15): 16-Level Fixed Velocity Staircase (1..16)
        for row = 2, 3 do
            for col = 8, 15 do
                local level = (row == 3) and (col - 7) or (col + 1);
                local r, g, b;
                if S.perfHeldVelPad ~= nil and S.perfHeldVelPad.row == row and S.perfHeldVelPad.col == col then
                    r, g, b = 127, 127, 127;
                elseif level <= 4 then
                    r, g, b = 0, 24 + level * 8, 64 + level * 12;
                elseif level <= 8 then
                    r, g, b = 8, 44 + (level - 4) * 14, 20;
                elseif level <= 12 then
                    r, g, b = 64 + (level - 8) * 14, 44 + (level - 8) * 8, 0;
                else
                    r, g, b = 96 + (level - 12) * 7, math.max(0, 36 - (level - 12) * 9), 0;
                end
                F.setDesiredPadRGB(row * C.PAD_COLS + col, r, g, b);
            end
        end
        return;
    end

    -- Melodic Live Arpeggiator Deck (ARPP): Rows 0-1 controls + Rows 2-3 playable 4ths strip
    -- Row 0, Cols 0-3: ON/OFF, LATCH, RST/ADD, ARP UI
    if arpEnabled then
        F.setDesiredPadRGB(0, 0, 127, 24);
    else
        F.setDesiredPadRGB(0, 0, 18, 4);
    end
    if arpLatch then
        F.setDesiredPadRGB(1, 0, 110, 127);
    else
        F.setDesiredPadRGB(1, 0, 14, 20);
    end
    if arpLatchMode == 1 then
        F.setDesiredPadRGB(2, 96, 20, 127);
    else
        F.setDesiredPadRGB(2, 16, 40, 110);
    end
    if curPopup == "Arpeggiator" then
        F.setDesiredPadRGB(3, 0, 110, 96);
    else
        F.setDesiredPadRGB(3, 12, 36, 36);
    end

    -- Row 0, Cols 4-7: Action (ARP, RPT, RHY, PAT)
    for col = 4, 7 do
        local act = col - 4;
        if act == arpAction then
            if act >= 2 then
                F.setDesiredPadRGB(col, 110, 0, 127);
            else
                F.setDesiredPadRGB(col, 127, 64, 0);
            end
        else
            F.setDesiredPadRGB(col, 20, 12, 8);
        end
    end

    -- Row 0, Cols 8-15: Rates (1/4..1/64)
    for col = 8, 15 do
        local idx = col - 7;
        if C.PERF_RATE_DIVS[idx] == curDiv then
            if arpEnabled then
                F.setDesiredPadRGB(col, 127, 110, 24);
            else
                F.setDesiredPadRGB(col, 88, 72, 16);
            end
        elseif C.PERF_TRIPLET_IDX[idx] then
            F.setDesiredPadRGB(col, 20, 8, 4);
        else
            F.setDesiredPadRGB(col, 16, 12, 0);
        end
    end

    -- Row 1, Cols 0-3: Octaves 1..4
    for col = 0, 3 do
        local oct = col + 1;
        if oct == arpOct then
            F.setDesiredPadRGB(C.PAD_COLS + col, 96, 127, 127);
        elseif oct < arpOct then
            F.setDesiredPadRGB(C.PAD_COLS + col, 0, 48, 96);
        else
            F.setDesiredPadRGB(C.PAD_COLS + col, 8, 12, 24);
        end
    end

    -- Row 1, Cols 4-9: Presets 1..6; Cols 10-11: PAT -/+
    for col = 4, 9 do
        if patIdx == (col - 4) then
            F.setDesiredPadRGB(C.PAD_COLS + col, 127, 48, 127);
        else
            F.setDesiredPadRGB(C.PAD_COLS + col, 28, 10, 40);
        end
    end
    F.setDesiredPadRGB(C.PAD_COLS + 10, 24, 16, 48);
    F.setDesiredPadRGB(C.PAD_COLS + 11, 56, 32, 110);

    -- Row 1, Cols 12-15: Velocity modes (As Played / Accented / Full / Half)
    for col = 12, 15 do
        if arpVel == C.PERF_VEL_MODES[col - 11] then
            F.setDesiredPadRGB(C.PAD_COLS + col, 127, 64, 0);
        else
            F.setDesiredPadRGB(C.PAD_COLS + col, 24, 12, 4);
        end
    end

    -- Rows 2-3: 32-pad playable Isomorphic 4ths strip (Blue C / White natural / Purple sharp)
    for row = 2, 3 do
        for col = 0, C.PAD_COLS - 1 do
            local vp = F.arpStripCoordsToVirtualPad(col, row);
            local semitone = vp % 12;
            if semitone == 0 then
                F.setDesiredPadRGB(row * C.PAD_COLS + col, 0, 36, 127);
            elseif C.SHARP_SEMITONES[semitone] then
                F.setDesiredPadRGB(row * C.PAD_COLS + col, 24, 0, 42);
            else
                F.setDesiredPadRGB(row * C.PAD_COLS + col, 48, 48, 48);
            end
        end
    end
end

function F.refreshNotePads()
    if F.isDrumPerfActive() then
        F.refreshPerfPads();
        return;
    end
    if S.padMode == C.MODE_NOTE_PIANO then
        local trR, trG, trB = F.argbToRgb7(mpc.tracks.currentTrack.Colour.value, 72, 16, 96);
        for row = 0, C.PAD_ROWS - 1 do
            local isBlackRow = (row == 0 or row == 2);
            for col = 0, C.PAD_COLS - 1 do
                local vp = F.pianoCoordsToVirtualPad(col, row);
                if vp < 0 then
                    F.setDesiredPadRGB(row * C.PAD_COLS + col, 0, 0, 0);
                elseif isBlackRow then
                    F.setDesiredPadRGB(row * C.PAD_COLS + col, trR, trG, trB);
                elseif (vp % 12) == 0 then
                    F.setDesiredPadRGB(row * C.PAD_COLS + col, 0, 48, 127);
                else
                    F.setDesiredPadRGB(row * C.PAD_COLS + col, 56, 56, 56);
                end
            end
        end
        return;
    end

    -- Isomorphic 4ths (always Blue C / White naturals / Purple sharps)
    for row = 0, C.PAD_ROWS - 1 do
        for col = 0, C.PAD_COLS - 1 do
            local vp = F.note4thCoordsToVirtualPad(col, row);
            local semitone = vp % 12;
            if semitone == 0 then
                F.setDesiredPadRGB(row * C.PAD_COLS + col, 0, 36, 127);
            elseif C.SHARP_SEMITONES[semitone] then
                F.setDesiredPadRGB(row * C.PAD_COLS + col, 24, 0, 42);
            else
                F.setDesiredPadRGB(row * C.PAD_COLS + col, 48, 48, 48);
            end
        end
    end
end

function F.refreshRowLEDs()
    if S.padMode == C.MODE_CLIP then
        local ap = akaiFire.clipMatrixAperture;
        for i = 1, 4 do
            local state = ap.sceneProperties[i - 1].State.value;
            local btnVal = C.LED_OFF;
            local rectVal = C.RECT_OFF;
            if state == 2 then
                btnVal = C.LED_DIM;
                rectVal = C.RECT_DIM_GREEN;
            elseif state == 3 then
                btnVal = S.blinkState and C.LED_BRIGHT or C.LED_OFF;
                rectVal = S.blinkState and C.RECT_BRIGHT_GREEN or C.RECT_OFF;
            elseif state == 4 then
                btnVal = C.LED_BRIGHT;
                rectVal = C.RECT_BRIGHT_GREEN;
            elseif state == 5 then
                btnVal = S.blinkState and C.LED_BRIGHT or C.LED_DIM;
                rectVal = S.blinkState and C.RECT_BRIGHT_GREEN or C.RECT_OFF;
            elseif state == 6 or state == 8 or state == 9 or state == 11 then
                btnVal = S.blinkState and C.LED_DIM or C.LED_OFF;
                rectVal = S.blinkState and C.RECT_BRIGHT_RED or C.RECT_OFF;
            elseif state == 7 or state == 10 then
                btnVal = C.LED_DIM;
                rectVal = C.RECT_BRIGHT_RED;
            end
            F.sendButtonLED(C.ROW_NOTES[i], btnVal);
            F.sendButtonLED(C.ROW_LED_CCS[i], rectVal);
        end
    elseif S.padMode == C.MODE_TRACK then
        for i = 1, 4 do
            F.sendButtonLED(C.ROW_NOTES[i], C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[i], C.RECT_OFF);
        end
    elseif S.padMode == C.MODE_STEP then
        if S.shiftHeld then
            local ok, div = pcall(mpc.sequencer.quantiser.GetTimeDivision);
            for i = 1, 4 do
                local active = ok and (div == C.STEP_TIME_DIVS[i]);
                F.sendButtonLED(C.ROW_NOTES[i], active and C.LED_BRIGHT or C.LED_DIM);
                F.sendButtonLED(C.ROW_LED_CCS[i], active and C.RECT_BRIGHT_GREEN or C.RECT_OFF);
            end
        else
            local curStepBank = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
            local loopOn = mpc.sequencer.Loop.value;
            local tcOn = mpc.sequencer.quantiser.Enabled.value;
            F.sendButtonLED(C.ROW_NOTES[1], curStepBank > 0 and C.LED_BRIGHT or C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[1], curStepBank > 0 and C.RECT_DIM_GREEN or C.RECT_OFF);
            F.sendButtonLED(C.ROW_NOTES[2], curStepBank < 7 and C.LED_BRIGHT or C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[2], curStepBank < 7 and C.RECT_DIM_GREEN or C.RECT_OFF);
            F.sendButtonLED(C.ROW_NOTES[3], loopOn and C.LED_BRIGHT or C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[3], loopOn and C.RECT_BRIGHT_GREEN or C.RECT_OFF);
            F.sendButtonLED(C.ROW_NOTES[4], tcOn and C.LED_BRIGHT or C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[4], tcOn and C.RECT_BRIGHT_GREEN or C.RECT_OFF);
        end
    elseif S.padMode == C.MODE_SEQ then
        local pat = F.getSeqPattern();
        if not F.isChordSeqActive() then
            local grid = F.getActiveGridState(pat);
            for i = 1, 4 do
                local active = (F.gridRowToLaneIdx(grid, i - 1) == grid.activeLane);
                F.sendButtonLED(C.ROW_NOTES[i], active and C.LED_BRIGHT or C.LED_DIM);
                F.sendButtonLED(C.ROW_LED_CCS[i], active and C.RECT_BRIGHT_GREEN or C.RECT_OFF);
            end
        else
            local loopOn = mpc.sequencer.Loop.value;
            F.sendButtonLED(C.ROW_NOTES[1], C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[1], C.RECT_OFF);
            F.sendButtonLED(C.ROW_NOTES[2], C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[2], C.RECT_OFF);
            F.sendButtonLED(C.ROW_NOTES[3], loopOn and C.LED_BRIGHT or C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[3], loopOn and C.RECT_BRIGHT_GREEN or C.RECT_OFF);
            F.sendButtonLED(C.ROW_NOTES[4], C.LED_BRIGHT);
            F.sendButtonLED(C.ROW_LED_CCS[4], C.RECT_BRIGHT_RED);
        end
    elseif F.isDrumPerfActive() then
        for i = 1, 4 do
            local active = ((i - 1) == S.drumPerfPair);
            F.sendButtonLED(C.ROW_NOTES[i], active and C.LED_BRIGHT or C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[i], active and C.RECT_BRIGHT_GREEN or C.RECT_OFF);
        end
    elseif S.padMode == C.MODE_DRUM then
        local curBank = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
        for i = 1, 4 do
            local active = ((S.drumBankGroup * 4 + (i - 1)) == curBank);
            F.sendButtonLED(C.ROW_NOTES[i], active and C.LED_BRIGHT or C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[i], active and C.RECT_BRIGHT_GREEN or C.RECT_OFF);
        end
    elseif F.isNoteMode() or F.isMelodicArpActive() then
        if S.shiftHeld then
            local activeIdx = F.getActiveNotePageIndex();
            for i = 1, 4 do
                local active = (i == activeIdx);
                F.sendButtonLED(C.ROW_NOTES[i], active and C.LED_BRIGHT or C.LED_DIM);
                F.sendButtonLED(C.ROW_LED_CCS[i], active and C.RECT_BRIGHT_GREEN or C.RECT_OFF);
            end
        else
            local tIdx = F.resolveCurrentNormalTrackIndex();
            if tIdx >= 0 then
                local tr = mpc.tracks.normalTracks[tIdx];
                local muted = tr.Mute.value;
                local soloed = tr.Solo.value;
                local armed = tr.RecArm.value;
                F.sendButtonLED(C.ROW_NOTES[1], C.LED_DIM);
                F.sendButtonLED(C.ROW_LED_CCS[1], C.RECT_OFF);
                F.sendButtonLED(C.ROW_NOTES[2], muted and C.LED_DIM or C.LED_BRIGHT);
                F.sendButtonLED(C.ROW_LED_CCS[2], muted and C.RECT_BRIGHT_RED or C.RECT_DIM_GREEN);
                F.sendButtonLED(C.ROW_NOTES[3], soloed and C.LED_BRIGHT or C.LED_DIM);
                F.sendButtonLED(C.ROW_LED_CCS[3], soloed and C.RECT_BRIGHT_GREEN or C.RECT_OFF);
                F.sendButtonLED(C.ROW_NOTES[4], C.LED_DIM);
                F.sendButtonLED(C.ROW_LED_CCS[4], armed and C.RECT_BRIGHT_RED or C.RECT_OFF);
            else
                for i = 1, 4 do
                    F.sendButtonLED(C.ROW_NOTES[i], C.LED_OFF);
                    F.sendButtonLED(C.ROW_LED_CCS[i], C.RECT_OFF);
                end
            end
        end
    end
end

function F.refreshModeButtonLEDs()
    if S.padMode == C.MODE_CLIP then
        F.sendButtonLED(C.NOTE_PERFORM, C.DUAL_BRIGHT_ORANGE);
    elseif S.padMode == C.MODE_TRACK then
        F.sendButtonLED(C.NOTE_PERFORM, C.DUAL_BRIGHT_PRIMARY);
    else
        F.sendButtonLED(C.NOTE_PERFORM, C.DUAL_OFF);
    end

    if S.padMode == C.MODE_STEP then
        F.sendButtonLED(C.NOTE_STEP, C.DUAL_BRIGHT_ORANGE);
    elseif S.padMode == C.MODE_SEQ then
        F.sendButtonLED(C.NOTE_STEP, C.DUAL_BRIGHT_PRIMARY);
    else
        F.sendButtonLED(C.NOTE_STEP, C.DUAL_OFF);
    end
    if S.padMode == C.MODE_DRUM then
        F.sendButtonLED(C.NOTE_DRUM, C.DUAL_BRIGHT_ORANGE);
    elseif S.padMode == C.MODE_PERF then
        F.sendButtonLED(C.NOTE_DRUM, C.DUAL_BRIGHT_PRIMARY);
    else
        F.sendButtonLED(C.NOTE_DRUM, C.DUAL_OFF);
    end

    if S.padMode == C.MODE_NOTE_4TH then
        F.sendButtonLED(C.NOTE_NOTE, C.DUAL_BRIGHT_ORANGE);
    elseif S.padMode == C.MODE_NOTE_PIANO then
        F.sendButtonLED(C.NOTE_NOTE, C.DUAL_BRIGHT_PRIMARY);
    else
        F.sendButtonLED(C.NOTE_NOTE, C.DUAL_OFF);
    end
end

function F.refreshNavLEDs()
    if S.altHeld then
        F.sendButtonLED(C.NOTE_PAT_UP, C.LED_DIM);
        F.sendButtonLED(C.NOTE_PAT_DOWN, C.LED_DIM);
        F.sendButtonLED(C.NOTE_GRID_LEFT, C.LED_BRIGHT);
        F.sendButtonLED(C.NOTE_GRID_RIGHT, C.LED_BRIGHT);
    elseif F.isDrumPerfActive() then
        local curBank = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
        F.sendButtonLED(C.NOTE_PAT_UP, S.drumPerfPair < 3 and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_PAT_DOWN, S.drumPerfPair > 0 and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_GRID_LEFT, curBank > 0 and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_GRID_RIGHT, curBank < 7 and C.LED_BRIGHT or C.LED_OFF);
    elseif S.padMode == C.MODE_DRUM then
        local curBank = mpc.controlSurface.pads.CurrentBank.value;
        F.sendButtonLED(C.NOTE_PAT_UP, S.drumBankGroup == 0 and C.LED_BRIGHT or C.LED_DIM);
        F.sendButtonLED(C.NOTE_PAT_DOWN, S.drumBankGroup == 1 and C.LED_BRIGHT or C.LED_DIM);
        F.sendButtonLED(C.NOTE_GRID_LEFT, curBank > 0 and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_GRID_RIGHT, curBank < 7 and C.LED_BRIGHT or C.LED_OFF);
    elseif F.isNoteMode() or F.isMelodicArpActive() then
        local maxBase = F.getMaxNoteBase();
        F.sendButtonLED(C.NOTE_PAT_UP, S.noteBaseOffset < maxBase and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_PAT_DOWN, S.noteBaseOffset > 0 and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_GRID_LEFT, S.noteBaseOffset > 0 and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_GRID_RIGHT, S.noteBaseOffset < maxBase and C.LED_BRIGHT or C.LED_OFF);
    elseif S.padMode == C.MODE_STEP then
        local curStepBank = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
        if S.shiftHeld then
            F.sendButtonLED(C.NOTE_PAT_UP, C.LED_BRIGHT);
            F.sendButtonLED(C.NOTE_PAT_DOWN, C.LED_BRIGHT);
            F.sendButtonLED(C.NOTE_GRID_LEFT, curStepBank > 0 and C.LED_BRIGHT or C.LED_OFF);
            F.sendButtonLED(C.NOTE_GRID_RIGHT, curStepBank < 7 and C.LED_BRIGHT or C.LED_OFF);
        else
            F.sendButtonLED(C.NOTE_PAT_UP, S.nativeStepBank < 7 and C.LED_BRIGHT or C.LED_OFF);
            F.sendButtonLED(C.NOTE_PAT_DOWN, S.nativeStepBank > 0 and C.LED_BRIGHT or C.LED_OFF);
            F.sendButtonLED(C.NOTE_GRID_LEFT, C.LED_BRIGHT);
            F.sendButtonLED(C.NOTE_GRID_RIGHT, C.LED_BRIGHT);
        end
    elseif S.padMode == C.MODE_SEQ then
        local pat = F.getSeqPattern();
        if not F.isChordSeqActive() then
            local grid = F.getActiveGridState(pat);
            F.sendButtonLED(C.NOTE_PAT_UP, grid.lanePage < (C.SEQ_LANE_PAGES - 1) and C.LED_BRIGHT or C.LED_OFF);
            F.sendButtonLED(C.NOTE_PAT_DOWN, grid.lanePage > 0 and C.LED_BRIGHT or C.LED_OFF);
            if S.shiftHeld then
                F.sendButtonLED(C.NOTE_GRID_LEFT, grid.divIdx > 1 and C.LED_BRIGHT or C.LED_DIM);
                F.sendButtonLED(C.NOTE_GRID_RIGHT, grid.divIdx < #C.SEQ_DIV_NAMES and C.LED_BRIGHT or C.LED_DIM);
            else
                local maxPages = F.getSeqMaxPages(grid.divIdx);
                F.sendButtonLED(C.NOTE_GRID_LEFT, grid.stepPage > 0 and C.LED_BRIGHT or C.LED_OFF);
                F.sendButtonLED(C.NOTE_GRID_RIGHT, grid.stepPage < (maxPages - 1) and C.LED_BRIGHT or C.LED_OFF);
            end
        else
            local p = pat.poly;
            F.sendButtonLED(C.NOTE_PAT_UP, C.LED_BRIGHT);
            F.sendButtonLED(C.NOTE_PAT_DOWN, C.LED_BRIGHT);
            if S.shiftHeld then
                F.sendButtonLED(C.NOTE_GRID_LEFT, p.divIdx > 1 and C.LED_BRIGHT or C.LED_DIM);
                F.sendButtonLED(C.NOTE_GRID_RIGHT, p.divIdx < #C.SEQ_DIV_NAMES and C.LED_BRIGHT or C.LED_DIM);
            else
                local maxPages = F.getSeqMaxPages(p.divIdx);
                F.sendButtonLED(C.NOTE_GRID_LEFT, p.stepPage > 0 and C.LED_BRIGHT or C.LED_OFF);
                F.sendButtonLED(C.NOTE_GRID_RIGHT, p.stepPage < (maxPages - 1) and C.LED_BRIGHT or C.LED_OFF);
            end
        end
    else
        if S.apertureFollowsTUI then
            local ap = mpc.clipMatrixAperture;
            F.sendButtonLED(C.NOTE_PAT_UP, ap.CanMoveUp.value and C.LED_BRIGHT or C.LED_OFF);
            F.sendButtonLED(C.NOTE_PAT_DOWN, ap.CanMoveDown.value and C.LED_BRIGHT or C.LED_OFF);
            F.sendButtonLED(C.NOTE_GRID_LEFT, ap.CanMoveLeft.value and C.LED_BRIGHT or C.LED_OFF);
            F.sendButtonLED(C.NOTE_GRID_RIGHT, ap.CanMoveRight.value and C.LED_BRIGHT or C.LED_OFF);
        else
            local fAp = akaiFire.clipMatrixAperture;
            if F.isPopupOpen() then
                F.sendButtonLED(C.NOTE_PAT_UP, fAp.CanMoveUp.value and C.LED_BRIGHT or C.LED_OFF);
                F.sendButtonLED(C.NOTE_PAT_DOWN, fAp.CanMoveDown.value and C.LED_BRIGHT or C.LED_OFF);
                F.sendButtonLED(C.NOTE_GRID_LEFT, fAp.CanMoveLeft.value and C.LED_BRIGHT or C.LED_OFF);
                F.sendButtonLED(C.NOTE_GRID_RIGHT, fAp.CanMoveRight.value and C.LED_BRIGHT or C.LED_OFF);
            else
                local tAp = mpc.clipMatrixAperture;
                local _, fx, tx, maxFx, _, _, minTx, maxTx = F.getClipHorizontalBounds();
                local canL = (fx > 0 and fAp.CanMoveLeft.value) or (tx > minTx and tAp.CanMoveLeft.value);
                local canR = (fx < maxFx and fAp.CanMoveRight.value) or (tx < maxTx and tAp.CanMoveRight.value);
                F.sendButtonLED(C.NOTE_PAT_UP, fAp.CanMoveUp.value and C.LED_BRIGHT or C.LED_OFF);
                F.sendButtonLED(C.NOTE_PAT_DOWN, fAp.CanMoveDown.value and C.LED_BRIGHT or C.LED_OFF);
                F.sendButtonLED(C.NOTE_GRID_LEFT, canL and C.LED_BRIGHT or C.LED_OFF);
                F.sendButtonLED(C.NOTE_GRID_RIGHT, canR and C.LED_BRIGHT or C.LED_OFF);
            end
        end
    end
    local isBrowser = mpc.engineMode.CurrentMode.value == "Browser";
    F.sendButtonLED(C.NOTE_BROWSER, isBrowser and C.LED_BRIGHT or C.LED_OFF);
end

function F.refreshTransportLEDs()
    local playing = mpc.sequencer.Playing.value;
    local recState = mpc.sequencer.RecordState.value;
    local overdubState = mpc.sequencer.OverdubState.value;
    local metro = mpc.sequencer.MetronomeEnabled.value;

    F.sendButtonLED(C.NOTE_PLAY, playing and C.DUAL_BRIGHT_PRIMARY or C.DUAL_DIM_PRIMARY);
    F.sendButtonLED(C.NOTE_STOP, (S.stopHeld or not playing) and C.LED_BRIGHT or C.LED_DIM);

    if recState == 2 then
        F.sendButtonLED(C.NOTE_REC, C.DUAL_BRIGHT_PRIMARY);
    elseif overdubState == 2 then
        F.sendButtonLED(C.NOTE_REC, C.DUAL_BRIGHT_ORANGE);
    elseif S.recHeld then
        F.sendButtonLED(C.NOTE_REC, S.shiftHeld and C.DUAL_BRIGHT_PRIMARY or C.DUAL_BRIGHT_ORANGE);
    elseif recState == 1 then
        F.sendButtonLED(C.NOTE_REC, S.blinkState and C.DUAL_BRIGHT_PRIMARY or C.DUAL_OFF);
    elseif overdubState == 1 then
        F.sendButtonLED(C.NOTE_REC, S.blinkState and C.DUAL_BRIGHT_ORANGE or C.DUAL_OFF);
    else
        F.sendButtonLED(C.NOTE_REC, C.DUAL_DIM_ORANGE);
    end

    F.sendButtonLED(C.NOTE_PATTERN, metro and C.DUAL_BRIGHT_PRIMARY or C.DUAL_OFF);
    F.sendButtonLED(C.NOTE_SHIFT, S.shiftHeld and C.DUAL_BRIGHT_ORANGE or C.DUAL_OFF);
    F.sendButtonLED(C.NOTE_ALT, S.altHeld and C.LED_BRIGHT or C.LED_OFF);
end

function F.refreshPadGrid()
    if S.padMode == C.MODE_CLIP then
        F.refreshClipPads();
    elseif S.padMode == C.MODE_TRACK then
        F.refreshTrackPads();
    elseif S.padMode == C.MODE_STEP then
        F.refreshStepPads();
    elseif S.padMode == C.MODE_SEQ then
        F.refreshSeqPads();
    elseif S.padMode == C.MODE_DRUM then
        F.refreshDrumPads();
    elseif S.padMode == C.MODE_PERF then
        F.refreshPerfPads();
    else
        F.refreshNotePads();
    end
end

function F.refreshAllLEDs()
    F.refreshModeButtonLEDs();
    F.refreshNavLEDs();
    F.refreshTransportLEDs();
    F.refreshRowLEDs();
    F.updateBankLED();
    F.refreshPadGrid();
end

-- Mode & screen switching

function F.safeRequestMode(modeName)
    if F.isPopupOpen() then
        if F.isBlockingPopup() then
            F.showNotify("CLOSE POPUP FIRST");
            return;
        end
        local curPopup = mpc.engineMode.CurrentPopup.value;
        pcall(mpc.ui.popups.CloseCurrentPopup);
        if curPopup == modeName then
            F.showNotify("CLOSED " .. modeName);
            return;
        end
    end
    mpc.engineMode.RequestModeChange(modeName);
    F.showNotify(modeName);
end

function F.setPadMode(newMode)
    if newMode == S.padMode and S.padMappingKind ~= "none" then
        return;
    end

    local oldMode = S.padMode;
    local curEngineMode = mpc.engineMode.CurrentMode.value;

    if oldMode == C.MODE_STEP and newMode ~= C.MODE_STEP then
        F.restoreLaneSelectRec();
        S.laneSelectStage = 0;
        if newMode ~= C.MODE_CLIP
            and newMode ~= C.MODE_SEQ
            and not F.isPopupOpen()
            and curEngineMode == "Step Sequencer"
            and S.modeBeforeStep ~= ""
            and S.modeBeforeStep ~= "Step Sequencer"
            and S.modeBeforeStep ~= "Grid View" then
            mpc.engineMode.RequestModeChange(S.modeBeforeStep);
        end
    elseif oldMode == C.MODE_SEQ and newMode ~= C.MODE_SEQ then
        if S.seqHeldStep ~= nil then
            S.seqHeldStep = nil;
            F.applyKnobMappings();
        end
    elseif (oldMode == C.MODE_PERF or F.isNoteMode(oldMode))
        and newMode ~= C.MODE_PERF and not F.isNoteMode(newMode) then
        F.releasePerfHeldState();
    end

    S.padMode = newMode;
    if newMode == C.MODE_CLIP or newMode == C.MODE_TRACK then
        S.lastPerformMode = newMode;
    elseif newMode == C.MODE_STEP or newMode == C.MODE_SEQ then
        S.lastStepMode = newMode;
    elseif newMode == C.MODE_DRUM or newMode == C.MODE_PERF then
        S.lastDrumMode = newMode;
    elseif F.isNoteMode(newMode) then
        S.lastNoteMode = newMode;
        S.noteBaseOffset = F.clamp(S.noteBaseOffset, 0, F.getMaxNoteBase());
    end

    if F.isDrumPerfActive() then
        S.drumPerfPair = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7) // 2;
    elseif F.isMelodicArpActive() then
        S.noteBaseOffset = F.clamp(S.noteBaseOffset, 0, F.getMaxNoteBase());
    end

    if newMode == C.MODE_CLIP then
        if F.closeDismissiblePopup() and curEngineMode ~= "Clip Matrix" then
            mpc.engineMode.RequestModeChange("Clip Matrix");
        end
    elseif newMode == C.MODE_STEP then
        if oldMode ~= C.MODE_STEP
            and oldMode ~= C.MODE_SEQ
            and curEngineMode ~= "Step Sequencer"
            and curEngineMode ~= "Grid View"
            and curEngineMode ~= "" then
            S.modeBeforeStep = curEngineMode;
        end
        if F.closeDismissiblePopup() and curEngineMode ~= "Step Sequencer" then
            mpc.engineMode.RequestModeChange("Step Sequencer");
        end
        local lane = F.getCurrentDrumLane();
        if lane ~= nil then
            S.nativeStepLane = lane;
            S.nativeStepBank = lane // 16;
        end
    elseif newMode == C.MODE_SEQ then
        if oldMode ~= C.MODE_STEP
            and oldMode ~= C.MODE_SEQ
            and curEngineMode ~= "Step Sequencer"
            and curEngineMode ~= "Grid View"
            and curEngineMode ~= "" then
            S.modeBeforeStep = curEngineMode;
        end
        if F.closeDismissiblePopup() and curEngineMode ~= "Grid View" then
            mpc.engineMode.RequestModeChange("Grid View");
        end
        if S.cbLib ~= nil then
            F.requestClipBridgeSync();
        end
        F.applyKnobMappings();
    end

    F.applyPadMappings();
    if S.knobMode == C.KNOB_MODE_SMART and S.seqHeldStep == nil then
        S.activeParamName, S.activeParamValue = F.readScriptKnobDisplay(S.lastTouchedKnob - 1);
    else
        S.activeParamName = "";
        S.activeParamValue = "";
    end

    if newMode == C.MODE_CLIP then
        F.showNotify("CLIP MATRIX");
    elseif newMode == C.MODE_TRACK then
        F.showNotify("TRACK CONTROL");
    elseif newMode == C.MODE_STEP then
        F.showNotify("STEP SEQ " .. F.getLanePadLabel(S.nativeStepLane));
    elseif newMode == C.MODE_SEQ then
        if F.isDrumTrack() then
            F.showNotify("GRID SEQ DRUM");
        elseif S.seqPolyChordMode then
            F.showNotify("GRID SEQ CHORD");
        else
            F.showNotify("GRID SEQ PIANO");
        end
    elseif F.isDrumPerfActive() then
        local bankA = C.BANK_NAMES[S.drumPerfPair * 2 + 1] or "A";
        local bankB = C.BANK_NAMES[S.drumPerfPair * 2 + 2] or "B";
        F.showNotify(string.format("DRUM %s+%s 16-LVL", bankA, bankB));
    elseif F.isMelodicArpActive() then
        F.showNotify("LIVE ARP DECK");
    elseif newMode == C.MODE_DRUM then
        local firstBank = S.drumBankGroup * 4 + 1;
        local prefix = F.isDrumTrack() and "DRUMS" or "PAD PERFORM";
        F.showNotify(string.format("%s %s-%s", prefix, C.BANK_NAMES[firstBank], C.BANK_NAMES[firstBank + 3]));
    elseif newMode == C.MODE_NOTE_PIANO then
        F.showNotify(string.format("PIANO %s-%s",
            F.getLanePadLabel(S.noteBaseOffset), F.getLanePadLabel(S.noteBaseOffset + F.getNoteSpan())));
    else
        F.showNotify(string.format("NOTE 4TH %s-%s",
            F.getLanePadLabel(S.noteBaseOffset), F.getLanePadLabel(S.noteBaseOffset + F.getNoteSpan())));
    end

    F.refreshModeButtonLEDs();
    F.refreshNavLEDs();
    F.refreshRowLEDs();
    F.refreshPadGrid();
    S.oledDirty = true;
end

-- Lane select: zero-flash fKey4 Pad Sel on active bank, Main Mode hop fallback across banks
-- (safely pauses/restores REC/OVERDUB to avoid ghost notes)

function F.startLaneSelect(bank, pad1Based)
    if F.isPopupOpen() then
        F.showNotify("CLOSE POPUP FIRST");
        return;
    end
    local curBank = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
    if S.laneSelectStage == 0 then
        S.savedStepPageBank = curBank;
        if mpc.sequencer.RecordState.value ~= 0 then
            S.laneSelectRestoreRec = 1;
            mpc.sequencer.RecordOff();
        elseif mpc.sequencer.OverdubState.value ~= 0 then
            S.laneSelectRestoreRec = 2;
            mpc.sequencer.RecordOff();
        else
            S.laneSelectRestoreRec = 0;
        end
    end
    S.laneSelectTargetBank = F.clamp(bank, 0, 7);
    S.laneSelectTargetPad = F.clamp(pad1Based, 1, 16);
    S.laneSelectVelocity = S.altHeld and 0.01 or F.getStepVelocity();
    S.laneSelectTime = akaiFire.timer.Now();

    if mpc.engineMode.CurrentMode.value == "Step Sequencer" and S.laneSelectTargetBank == curBank then
        S.laneSelectUseFKey = true;
        S.laneSelectPadSelRetries = 0;
        if not F.isStepPadSelActive() then
            F.tapControlButton(mpc.controlSurface.fKey4);
        end
        S.laneSelectStage = 11;
    else
        S.laneSelectUseFKey = false;
        mpc.engineMode.RequestModeChange("Main Mode");
        S.laneSelectStage = 2;
    end
end

function F.advanceLaneSelectMachine()
    if S.laneSelectStage == 0 then
        return;
    end
    -- Zero-flash fKey4 Pad Sel path (active bank)
    if S.laneSelectStage == 11 then
        if F.isStepPadSelActive() or F.elapsedMs(S.laneSelectTime) >= 100 then
            mpc.controlSurface.pads.Press(S.laneSelectTargetPad, S.laneSelectVelocity);
            mpc.controlSurface.pads.Release(S.laneSelectTargetPad);
            S.nativeStepLane = S.laneSelectTargetBank * 16 + (S.laneSelectTargetPad - 1);
            S.laneSelectStage = 12;
            S.laneSelectTime = akaiFire.timer.Now();
        end
        return;
    elseif S.laneSelectStage == 12 then
        if F.elapsedMs(S.laneSelectTime) >= C.LANE_SELECT_DELAY_MS then
            if F.isStepPadSelActive() then
                F.tapControlButton(mpc.controlSurface.fKey4);
            end
            F.restoreLaneSelectRec();
            local prefix = (S.laneSelectVelocity <= 0.02) and "SILENT " or "LANE ";
            F.showNotify(prefix .. F.getLanePadLabel(S.nativeStepLane));
            S.laneSelectStage = 0;
            S.laneSelectUseFKey = false;
            F.refreshTransportLEDs();
            F.refreshStepPads();
            S.oledDirty = true;
        elseif F.elapsedMs(S.laneSelectTime) >= C.LANE_SELECT_TIMEOUT_MS then
            if F.isStepPadSelActive() then
                F.tapControlButton(mpc.controlSurface.fKey4);
            end
            F.restoreLaneSelectRec();
            S.laneSelectStage = 0;
            S.laneSelectUseFKey = false;
        end
        return;
    end

    -- Cross-bank fallback Main Mode hop
    if S.laneSelectStage == 2 then
        if mpc.engineMode.CurrentMode.value == "Main Mode" then
            mpc.controlSurface.pads.CurrentBank.value = S.laneSelectTargetBank;
            mpc.controlSurface.pads.Press(S.laneSelectTargetPad, S.laneSelectVelocity);
            mpc.controlSurface.pads.Release(S.laneSelectTargetPad);
            S.nativeStepLane = S.laneSelectTargetBank * 16 + (S.laneSelectTargetPad - 1);
            S.laneSelectStage = 3;
            S.laneSelectTime = akaiFire.timer.Now();
        elseif F.elapsedMs(S.laneSelectTime) >= C.LANE_SELECT_TIMEOUT_MS then
            S.laneSelectStage = 0;
            F.restoreLaneSelectRec();
        end
    elseif S.laneSelectStage == 3 then
        if F.elapsedMs(S.laneSelectTime) >= C.LANE_SELECT_DELAY_MS then
            if not F.isPopupOpen() then
                mpc.engineMode.RequestModeChange("Step Sequencer");
            end
            mpc.controlSurface.pads.CurrentBank.value = S.savedStepPageBank;
            local prefix = (S.laneSelectVelocity <= 0.02) and "SILENT " or "LANE ";
            F.showNotify(prefix .. F.getLanePadLabel(S.nativeStepLane));
            if S.laneSelectRestoreRec ~= 0 then
                S.laneSelectStage = 4;
                S.laneSelectTime = akaiFire.timer.Now();
            else
                S.laneSelectStage = 0;
            end
            F.refreshStepPads();
            S.oledDirty = true;
        end
    elseif S.laneSelectStage == 4 then
        if mpc.engineMode.CurrentMode.value == "Step Sequencer"
            or F.elapsedMs(S.laneSelectTime) >= C.LANE_SELECT_TIMEOUT_MS then
            mpc.controlSurface.pads.CurrentBank.value = S.savedStepPageBank;
            F.restoreLaneSelectRec();
            S.laneSelectStage = 0;
            F.refreshTransportLEDs();
            F.refreshStepPads();
            S.oledDirty = true;
        end
    end
end

-- Control handlers

function F.triggerAddTrack()
    if F.isPopupOpen() then
        F.showNotify("CLOSE POPUP FIRST");
        return;
    end
    if S.shiftHeld and S.altHeld then
        pcall(mpc.tracks.CreateTrack, "Audio");
        F.showNotify("NEW AUDIO TRK");
    elseif S.shiftHeld then
        pcall(mpc.tracks.CreateTrack, "Plugin");
        F.showNotify("NEW PLUGIN TRK");
    elseif S.altHeld then
        pcall(mpc.tracks.CreateTrack, "Keygroup");
        F.showNotify("NEW KEYGRP TRK");
    else
        mpc.engineMode.RequestModeChange("New Track");
        S.addTrackPending = true;
        S.addTrackReqTime = akaiFire.timer.Now();
        F.showNotify("NEW TRACK");
    end
    F.refreshNavLEDs();
    F.refreshPadGrid();
    S.oledDirty = true;
end

function F.advanceAddTrackFallback()
    if not S.addTrackPending then
        return;
    end
    if F.isPopupOpen() then
        S.addTrackPending = false;
        return;
    end
    if F.elapsedMs(S.addTrackReqTime) >= C.ADD_TRACK_FALLBACK_MS then
        S.addTrackPending = false;
        pcall(mpc.tracks.CreateTrack, "Drum");
        F.showNotify("NEW DRUM TRK");
        F.refreshNavLEDs();
        F.refreshPadGrid();
        S.oledDirty = true;
    end
end

function F.handleClipPad(col, row)
    local ap = akaiFire.clipMatrixAperture;
    if ap.ActiveMatrix.value ~= "Master" then
        local gCol = ap.ToGlobalColumn(col);
        local normalCount = F.getNormalTrackCount();
        if gCol == normalCount then
            if row == 0 and not S.stopHeld and not S.recHeld then
                F.triggerAddTrack();
            end
            return;
        elseif gCol > normalCount then
            return;
        end
    end
    if S.stopHeld then
        S.trackStoppedWhileStop = true;
        ap.StopClipsOnTrack(col);
        F.showNotify("STOP TRACK " .. tostring(ap.ToGlobalColumn(col) + 1));
        return;
    end

    if S.recHeld then
        S.clipQueuedWhileRec = true;
        if F.isPopupOpen() then
            F.showNotify("CLOSE POPUP FIRST");
            return;
        end
        if ap.ActiveMatrix.value ~= "Master" then
            local gCol = ap.ToGlobalColumn(col);
            if gCol >= 0 and gCol < F.getNormalTrackCount() then
                mpc.tracks.normalTracks[gCol].RecArm.value = true;
            end
        end
        ap.SelectClip(col, row);
        ap.SelectTrack(col);
        if S.shiftHeld then
            if mpc.sequencer.RecordState.value == 0 then
                mpc.sequencer.Record();
            end
            ap.TriggerClip(col, row);
            F.showNotify("REC CLIP");
        else
            if mpc.sequencer.OverdubState.value == 0 then
                mpc.sequencer.Overdub();
            end
            ap.TriggerClip(col, row);
            F.showNotify("OVERDUB CLIP");
        end
        F.refreshTransportLEDs();
        S.oledDirty = true;
        return;
    end

    if S.shiftHeld and S.altHeld then
        if F.isPopupOpen() then
            F.showNotify("CLOSE POPUP FIRST");
            return;
        end
        if ap.ActiveMatrix.value == "Master" then
            F.showNotify("NORMAL MATRIX ONLY");
            return;
        end
        local gCol = ap.ToGlobalColumn(col);
        local gRow = ap.ToGlobalRow(row);
        if mpc.clipMatrix.HasClip(gCol, gRow) then
            mpc.clipMatrix.DeleteClip(gCol, gRow);
            F.showNotify("CLIP DELETED");
        else
            mpc.clipMatrix.CreateClip(gCol, gRow);
            F.showNotify("CLIP CREATED");
        end
    elseif S.altHeld then
        ap.SelectClip(col, row);
        ap.SelectTrack(col);
        local newIdx = F.resolveCurrentNormalTrackIndex();
        if newIdx >= 0 then
            F.followSingleRecArm(newIdx);
        end
    else
        ap.TriggerClip(col, row);
    end
end

function F.handleTrackPad(col, row)
    local tIdx = F.getActiveTrackOriginX() + col;
    local normalCount = F.getNormalTrackCount();
    if tIdx == normalCount then
        if row == 0 then
            F.triggerAddTrack();
        end
        return;
    end
    if tIdx < 0 or tIdx >= normalCount then
        return;
    end
    local tr = mpc.tracks.normalTracks[tIdx];
    if S.altHeld then
        if not F.isPopupOpen() then
            mpc.clipMatrix.StopTrackClips(tIdx);
            F.showNotify("STOP TRK " .. tostring(tIdx + 1));
        end
        return;
    end
    if row == 0 then
        F.selectNormalTrackByIndex(tIdx);
    elseif row == 1 then
        tr.Mute.value = not tr.Mute.value;
    elseif row == 2 then
        tr.Solo.value = not tr.Solo.value;
    elseif row == 3 then
        tr.RecArm.value = not tr.RecArm.value;
    end
    F.refreshTrackPads();
    S.oledDirty = true;
end

function F.handleStepPad(col, row)
    if row == 0 then
        if F.isPopupOpen() then
            F.showNotify("CLOSE POPUP FIRST");
            return;
        end
        local vel = F.getStepVelocity();
        mpc.controlSurface.pads.Press(col + 1, vel);
        mpc.controlSurface.pads.Release(col + 1);
        F.refreshStepPads();
        S.oledDirty = true;
    elseif row == 1 then
        F.startLaneSelect(S.nativeStepBank, col + 1);
    elseif row == 2 then
        local tIdx = F.getActiveTrackOriginX() + col;
        if tIdx < 0 or tIdx >= F.getNormalTrackCount() then
            return;
        end
        F.restoreLaneSelectRec();
        S.laneSelectStage = 0;
        F.selectNormalTrackByIndex(tIdx);
        local lane = F.getCurrentDrumLane();
        if lane ~= nil then
            S.nativeStepLane = lane;
            S.nativeStepBank = lane // 16;
        end
        F.refreshStepPads();
        F.refreshNavLEDs();
        S.oledDirty = true;
    elseif row == 3 then
        S.stepVelocityLevel = col + 1;
        F.showNotify(string.format("STEP VEL %d%%", F.getStepVelocityPercent()));
        F.refreshStepPads();
        S.oledDirty = true;
    end
end

--------- Grid Sequencer (DSEQ: Drum Grid / MSEQ: Piano-Roll Grid / PSEQ: Chord) -------

function F.seqNextRand(maxVal)
    S.seqRng = (S.seqRng * 1664525 + 1013904223) & 0xFFFFFFFF;
    return ((S.seqRng >> 8) % maxVal) + 1;
end

function F.buildEuclideanMask(steps, hits)
    local mask = {};
    local clampedHits = F.clamp(hits, 0, steps);
    for i = 1, steps do
        mask[i] = (math.floor(((i - 1) * clampedHits) / steps) ~= math.floor((i * clampedHits) / steps));
    end
    return mask;
end

function F.isDrumTrack()
    return mpc.tracks.currentTrack.Type.value == "Drum";
end

function F.isSeqSupportedTrack()
    local t = mpc.tracks.currentTrack.Type.value;
    return t ~= "Audio" and t ~= "Input" and t ~= "Output" and t ~= "Send" and t ~= "Submix";
end

function F.useSelectedClipEvents()
    if mpc.features.UseClipWorkflow.value then
        local sc = mpc.clipMatrix.GetSelectedClipColumn();
        local sr = mpc.clipMatrix.GetSelectedClipRow();
        if type(sc) == "number" and type(sr) == "number" and sc >= 0 and sr >= 0 then
            if mpc.clipMatrix.HasClip(sc, sr) then
                return true, string.format("C%d:%d", sc + 1, sr + 1);
            end
        end
    end
    return false, "SEQ";
end

function F.seqCreateNote(useClip, note, timeCode, vel, len, prob)
    local ok, ev;
    if useClip then
        ok, ev = pcall(mpc.clipMatrix.selectedClip.events.CreateNoteEvent, note, timeCode, vel, len, prob);
    else
        ok, ev = pcall(mpc.currentSequence.events.CreateNoteEvent, note, timeCode, vel, len, prob);
    end
    if ok and ev ~= nil then
        return ev;
    end
    return nil;
end

function F.seqDeleteEvent(useClip, evStr)
    if evStr == nil then
        return;
    end
    if useClip then
        pcall(mpc.clipMatrix.selectedClip.events.DeleteEvent, evStr);
    else
        pcall(mpc.currentSequence.events.DeleteEvent, evStr);
    end
end

function F.seqSetRatchet(useClip, evStr, ratchet)
    if evStr == nil or ratchet <= 1 then
        return evStr;
    end
    local ok, updated;
    if useClip then
        ok, updated = pcall(mpc.clipMatrix.selectedClip.events.SetNoteRatchet, evStr, ratchet);
    else
        ok, updated = pcall(mpc.currentSequence.events.SetNoteRatchet, evStr, ratchet);
    end
    if ok and updated ~= nil then
        return updated;
    end
    return evStr;
end

function F.getSeqLoopPulses()
    if F.isClipBridgeReady() and (S.cbClipLen or 0) > 0 then
        return S.cbClipLen;
    end
    local ok, endPulse = pcall(mpc.sequencer.GetEndOrLoop);
    if ok and type(endPulse) == "number" and endPulse > 0 then
        return endPulse;
    end
    return 3840;
end

function F.getSeqMaxPages(divIdx)
    local stepPulses = C.SEQ_DIV_PULSES[divIdx] or 240;
    local pagePulses = C.PAD_COLS * stepPulses;
    local clipPulses = math.max(F.getSeqLoopPulses(), S.cbClipLen or 0, 15360);
    return F.clamp(math.ceil(clipPulses / pagePulses), 4, C.SEQ_MAX_PAGES);
end

function F.isChordSeqActive()
    return (not F.isDrumTrack()) and S.seqPolyChordMode;
end

function F.getActiveGridState(pat)
    if F.isDrumTrack() then
        return pat.drum, true;
    end
    return pat.melGrid, false;
end

function F.getMidiNoteLabel(midiNote)
    local clamped = F.clamp(midiNote, 0, 127);
    local name = C.NOTE_NAMES[(clamped % 12) + 1];
    local oct = (clamped // 12) - 2;
    return name .. tostring(oct);
end

function F.getGridLaneLabel(isDrum, laneIdx)
    if isDrum then
        return F.getLanePadLabel(laneIdx - 1);
    end
    return F.getMidiNoteLabel(laneIdx - 1);
end

function F.getGridLaneMidiNote(isDrum, laneIdx)
    if isDrum then
        return F.clamp(36 + (laneIdx - 1), 0, 127);
    end
    return F.clamp(laneIdx - 1, 0, 127);
end

function F.getGridLaneRgb(isDrum, laneIdx)
    if isDrum then
        local fb = C.SEQ_LANE_COLORS[((laneIdx - 1) % 4) + 1];
        local lr, lg, lb = F.argbToRgb7(mpc.controlSurface.pads.virtual[laneIdx - 1].Colour.value, fb[1], fb[2], fb[3]);
        if lr == 0 and lg == 0 and lb == 0 then
            return fb[1], fb[2], fb[3];
        end
        return lr, lg, lb;
    end
    local semi = (laneIdx - 1) % 12;
    if semi == 0 then
        return 0, 68, 127;
    elseif C.SHARP_SEMITONES[semi] then
        return 92, 16, 127;
    end
    return 0, 108, 84;
end

function F.gridRowToLaneIdx(grid, row)
    -- Match MPC Grid View bottom-to-top: row 3 (bottom) = lowest pad/note, row 0 (top) = highest pad/note
    return grid.lanePage * C.PAD_ROWS + (C.PAD_ROWS - row);
end

function F.getGridStep(lane, stepIdx)
    local st = lane.steps[stepIdx];
    if st == nil then
        st = { active = false, vel = 0.85, prob = 100, ratchet = 1, gate = 90, nudge = 0, lenTicks = nil };
        lane.steps[stepIdx] = st;
    end
    return st;
end

function F.getPolyStep(poly, stepIdx)
    local st = poly.steps[stepIdx];
    if st == nil then
        st = {
            active = false,
            degree = 0,
            chord = 3,
            inv = 0,
            octave = 3,
            vel = 0.85,
            gate = 90,
            strum = 0,
            prob = 100,
            customNotes = nil,
        };
        poly.steps[stepIdx] = st;
    end
    return st;
end

function F.getGridLane(grid, laneIdx)
    local lane = grid.lanes[laneIdx];
    if lane ~= nil then
        return lane;
    end
    lane = {
        padIdx = laneIdx - 1,
        length = 0,
        euclidIdx = 0,
        eventHandles = {},
        useClip = false,
        steps = {},
    };
    grid.lanes[laneIdx] = lane;
    return lane;
end

function F.setGridLanePage(grid, isDrum, nextPage)
    grid.lanePage = F.clamp(nextPage, 0, C.SEQ_LANE_PAGES - 1);
    local firstIdx = grid.lanePage * C.PAD_ROWS + 1;
    local lastIdx = firstIdx + C.PAD_ROWS - 1;
    grid.activeLane = firstIdx;
    F.showNotify(string.format("P%d %s-%s",
        grid.lanePage + 1,
        F.getGridLaneLabel(isDrum, firstIdx),
        F.getGridLaneLabel(isDrum, lastIdx)));
end

function F.getSeqPattern()
    local _, targetTag = F.useSelectedClipEvents();
    local trackName = mpc.tracks.currentTrack.Name.value or "";
    local key = targetTag .. "|" .. trackName;
    local pat = S.seqPatterns[key];
    if pat ~= nil then
        return pat;
    end

    local polySteps = {};

    pat = {
        drum = { activeLane = 1, lanePage = 0, stepPage = 0, divIdx = 2, lanes = {} },
        melGrid = {
            activeLane = C.SEQ_MEL_DEFAULT_PAGE * C.PAD_ROWS + 1,
            lanePage = C.SEQ_MEL_DEFAULT_PAGE,
            stepPage = 0,
            divIdx = 2,
            lanes = {},
        },
        poly = {
            divIdx = 2,
            length = 0,
            stepPage = 0,
            rootPc = 0,
            octave = 3,
            scaleIdx = 1,
            brushDegree = 0,
            brushChord = 3,
            brushInv = 0,
            brushVel = 14,
            brushGate = 90,
            brushStrum = 0,
            brushProb = 100,
            gatePresetIdx = 2,
            strumPresetIdx = 1,
            eventHandles = {},
            useClip = false,
            steps = polySteps,
        },
    };
    S.seqPatterns[key] = pat;
    return pat;
end

function F.computePolyStepNotes(poly, step)
    if step.customNotes ~= nil and #step.customNotes > 0 then
        return step.customNotes;
    end
    local scale = C.SEQ_SCALES[poly.scaleIdx] or C.SEQ_SCALES[1];
    local iv = scale.iv;
    local numDeg = #iv;
    local baseRoot = poly.rootPc + (step.octave + 1) * 12;

    local function degToMidi(degOffset)
        local d = step.degree + degOffset;
        local oct = d // numDeg;
        local idx = (d % numDeg) + 1;
        return F.clamp(baseRoot + oct * 12 + iv[idx], 0, 127);
    end

    local notes = {};
    local ch = step.chord;
    if ch == 1 then
        notes = { degToMidi(0) };
    elseif ch == 2 then
        notes = { degToMidi(0), F.clamp(degToMidi(0) + 7, 0, 127) };
    elseif ch == 3 then
        notes = { degToMidi(0), degToMidi(2), degToMidi(4) };
    elseif ch == 4 then
        notes = { degToMidi(0), degToMidi(2), degToMidi(4), degToMidi(6) };
    elseif ch == 5 then
        notes = { degToMidi(0), degToMidi(2), degToMidi(4), degToMidi(6), degToMidi(8) };
    elseif ch == 6 then
        notes = { degToMidi(0), degToMidi(1), degToMidi(4) };
    elseif ch == 7 then
        notes = { degToMidi(0), degToMidi(3), degToMidi(4) };
    else
        notes = { degToMidi(0), degToMidi(2), F.clamp(degToMidi(4) - 12, 0, 127), degToMidi(6) };
    end

    local inv = step.inv or 0;
    for k = 1, inv do
        if k <= #notes then
            notes[k] = F.clamp(notes[k] + 12, 0, 127);
        end
    end
    table.sort(notes);
    return notes;
end

function F.getSeqEmitSteps(stepsTbl, explicitLen, divIdx)
    local stepPulses = C.SEQ_DIV_PULSES[divIdx];
    local loopSteps = F.clamp(F.getSeqLoopPulses() // stepPulses, C.PAD_COLS, C.SEQ_MAX_STEPS);
    local maxActive = 0;
    for s, st in pairs(stepsTbl) do
        if st ~= nil and st.active and s > maxActive then
            maxActive = s;
        end
    end
    local activePagesSteps = (maxActive > 0) and (((maxActive - 1) // C.PAD_COLS + 1) * C.PAD_COLS) or C.PAD_COLS;
    if explicitLen > 0 then
        local total = F.clamp(math.max(loopSteps, explicitLen), C.PAD_COLS, C.SEQ_MAX_STEPS);
        return total, F.clamp(explicitLen, 1, C.SEQ_MAX_STEPS);
    end
    local total = F.clamp(math.max(loopSteps, activePagesSteps), C.PAD_COLS, C.SEQ_MAX_STEPS);
    return total, total;
end

--------- Optional MPC Clip Bridge (2-way note sync if installed) ---------

function F.cbLog(msg)
    if type(print) == "function" then
        pcall(print, "[akaiFire] clipbridge: " .. tostring(msg));
    end
end

function F.getScriptDir()
    if type(debug) ~= "table" or type(debug.getinfo) ~= "function" then
        return nil;
    end
    local ok, info = pcall(debug.getinfo, F.getScriptDir, "S");
    if not ok or type(info) ~= "table" or type(info.source) ~= "string" then
        return nil;
    end
    local src = info.source;
    if src:sub(1, 1) == "@" then
        src = src:sub(2);
    end
    return src:match("^(.*[/\\])");
end

function F.initClipBridge()
    S.cbLib = nil;
    if type(package) ~= "table" or type(package.loadlib) ~= "function" then
        F.cbLog("package.loadlib unavailable");
        return;
    end

    local candidates = {};
    local dir = F.getScriptDir();
    if dir ~= nil then
        candidates[#candidates + 1] = dir .. "clipbridge_lua.so";
    end
    local fallbackPaths = {
        "/sdcard/MPC Documents/Devices/clipbridge_lua.so",
        "/sdcard/MPC Documents/Devices/Akai Fire/clipbridge_lua.so",
        "/sdcard/MPC Documents/Devices/akaiFire/clipbridge_lua.so",
        "/sdcard/MIDI Control/clipbridge_lua.so",
        "/nvme/MPC Documents/Devices/clipbridge_lua.so",
        "/storage/MPC Documents/Devices/clipbridge_lua.so",
        "/data/UserData/MPC Documents/Devices/clipbridge_lua.so",
    };
    for _, p in ipairs(fallbackPaths) do
        if dir == nil or p ~= (dir .. "clipbridge_lua.so") then
            candidates[#candidates + 1] = p;
        end
    end

    local soPath = nil;
    local startFn = nil;
    local lastErr = "no candidate found";
    for _, candidate in ipairs(candidates) do
        local okLoad, fn, err1 = pcall(package.loadlib, candidate, "fire_cb_start");
        if okLoad and type(fn) == "function" then
            soPath = candidate;
            startFn = fn;
            break;
        end
        lastErr = tostring(err1 or fn or "load error");
    end

    if soPath == nil or startFn == nil then
        F.cbLog("not loaded (scriptDir=" .. tostring(dir) .. ", lastErr=" .. lastErr .. ")");
        return;
    end

    local okRxBegin, rxBeginFn = pcall(package.loadlib, soPath, "fire_cb_rx_begin");
    local okRx, rxFn = pcall(package.loadlib, soPath, "fire_cb_rx");
    local okStop, stopFn = pcall(package.loadlib, soPath, "fire_cb_stop");
    local okFirst, firstFn = pcall(package.loadlib, soPath, "fire_cb_is_first_load");
    local okMidiClr, midiClrFn = pcall(package.loadlib, soPath, "fire_cb_midi_clear");
    local okMidiBeg, midiBegFn = pcall(package.loadlib, soPath, "fire_cb_midi_begin");
    local okMidiRx, midiRxFn = pcall(package.loadlib, soPath, "fire_cb_midi_rx");
    if not (okStop and type(stopFn) == "function"
        and okRxBegin and type(rxBeginFn) == "function"
        and okRx and type(rxFn) == "function") then
        F.cbLog("missing rx/stop symbols in " .. soPath);
        return;
    end

    local tx = {};
    local txSpecs = {
        { "0", "fire_cb_t0" }, { "1", "fire_cb_t1" }, { "2", "fire_cb_t2" },
        { "3", "fire_cb_t3" }, { "4", "fire_cb_t4" }, { "5", "fire_cb_t5" },
        { "6", "fire_cb_t6" }, { "7", "fire_cb_t7" }, { "8", "fire_cb_t8" },
        { "9", "fire_cb_t9" }, { ",", "fire_cb_tc" }, { ";", "fire_cb_ts" },
        { "-", "fire_cb_tm" }, { "R", "fire_cb_tR" }, { "S", "fire_cb_tS" },
        { "A", "fire_cb_tA" }, { "commit", "fire_cb_tE" },
    };
    for _, spec in ipairs(txSpecs) do
        local okTx, txFn = pcall(package.loadlib, soPath, spec[2]);
        if not (okTx and type(txFn) == "function") then
            F.cbLog("missing symbol " .. spec[2] .. " in " .. soPath);
            return;
        end
        tx[spec[1]] = txFn;
    end

    local started, startErr = pcall(startFn);
    if not started then
        F.cbLog("start failed: " .. tostring(startErr));
        return;
    end

    S.cbLib = {
        start = startFn,
        stop = stopFn,
        rxBegin = rxBeginFn,
        rx = rxFn,
        tx = tx,
        midiClear = (okMidiClr and type(midiClrFn) == "function") and midiClrFn or nil,
        midiBegin = (okMidiBeg and type(midiBegFn) == "function") and midiBegFn or nil,
        midiRx = (okMidiRx and type(midiRxFn) == "function") and midiRxFn or nil,
    };
    S.cbLastPollTime = akaiFire.timer.Now() - C.CB_POLL_IDLE_MS;
    F.cbLog("loaded " .. soPath .. " (zero-symbol IPC)");
    if S.cbLib.midiBegin ~= nil then
        F.cbLog("external ALSA MIDI tap enabled");
    end
    if okFirst and type(firstFn) == "function" then
        if firstFn(true) then
            S.allowApertureOverlay = true;
            F.cbLog("first load for MPC PID: aperture overlay enabled");
        else
            F.cbLog("hot-reload detected: aperture overlay skipped");
        end
    end
end

function F.isClipBridgeReady()
    return S.cbLib ~= nil and S.cbReady and S.cbCol >= 0 and S.cbRow >= 0;
end

function F.sendClipBridgeCmd(cmdStr)
    if S.cbLib == nil or type(cmdStr) ~= "string" or #cmdStr == 0 then
        return false;
    end
    local tx = S.cbLib.tx;
    local rest = nil;
    if cmdStr:sub(1, 7) == "REPLACE" then
        tx.R();
        rest = cmdStr:sub(8);
    elseif cmdStr:sub(1, 4) == "SYNC" then
        tx.S();
        rest = cmdStr:sub(5);
    elseif cmdStr:sub(1, 6) == "ACTIVE" then
        tx.A();
        rest = cmdStr:sub(7);
    else
        return false;
    end
    for i = 1, #rest do
        local fn = tx[rest:sub(i, i)];
        if fn ~= nil then
            fn();
        end
    end
    tx.commit();
    return true;
end

function F.requestClipBridgeSync()
    if S.cbLib == nil then
        return;
    end
    S.cbLastCmdId = S.cbLastCmdId + 1;
    S.cbLastCmdTime = akaiFire.timer.Now();
    F.sendClipBridgeCmd(string.format("SYNC,%d", S.cbLastCmdId));
end

function F.hydrateSeqFromClipBridge(notes)
    local pat = F.getSeqPattern();
    local isDrum = F.isDrumTrack();
    local grid = isDrum and pat.drum or pat.melGrid;
    local stepPulses = C.SEQ_DIV_PULSES[grid.divIdx];

    for _, ln in pairs(grid.lanes) do
        ln.steps = {};
        ln.eventHandles = {};
    end

    if isDrum then
        local hitCounts = {};
        for _, nt in ipairs(notes) do
            local laneIdx = nt.note - 36 + 1;
            local stepIdx = math.floor(nt.tick / stepPulses + 0.5) + 1;
            if laneIdx >= 1 and laneIdx <= C.SEQ_DRUM_LANES and stepIdx >= 1 and stepIdx <= C.SEQ_MAX_STEPS then
                local key = laneIdx * 10000 + stepIdx;
                local cnt = (hitCounts[key] or 0) + 1;
                hitCounts[key] = cnt;
                local lane = F.getGridLane(grid, laneIdx);
                local st = F.getGridStep(lane, stepIdx);
                if cnt == 1 then
                    st.active = true;
                    st.vel = F.clamp(nt.vel / 127.0, 0.01, 1.0);
                    st.prob = F.clamp(nt.prob, 0, 100);
                    st.lenTicks = (nt.len and nt.len > 0) and nt.len or nil;
                    local nudge = nt.tick - (stepIdx - 1) * stepPulses;
                    st.nudge = (math.abs(nudge) <= stepPulses // 2) and nudge or 0;
                    st.ratchet = 1;
                else
                    st.ratchet = F.clamp(cnt, 1, 8);
                end
            end
        end
    else
        local poly = pat.poly;
        local polyStepPulses = C.SEQ_DIV_PULSES[poly.divIdx];
        poly.steps = {};
        poly.eventHandles = {};

        for _, nt in ipairs(notes) do
            local laneIdx = F.clamp(nt.note + 1, 1, 128);
            local stepIdx = math.floor(nt.tick / stepPulses + 0.5) + 1;
            if stepIdx >= 1 and stepIdx <= C.SEQ_MAX_STEPS then
                local lane = F.getGridLane(grid, laneIdx);
                local st = F.getGridStep(lane, stepIdx);
                st.active = true;
                st.vel = F.clamp(nt.vel / 127.0, 0.01, 1.0);
                st.prob = F.clamp(nt.prob, 0, 100);
                st.gate = F.clamp(math.floor(nt.len * 100 / stepPulses + 0.5), 25, 400);
                st.lenTicks = (nt.len and nt.len > 0) and nt.len or nil;
                local nudge = nt.tick - (stepIdx - 1) * stepPulses;
                st.nudge = (math.abs(nudge) <= stepPulses // 2) and nudge or 0;
            end

            local pIdx = math.floor(nt.tick / polyStepPulses + 0.5) + 1;
            if pIdx >= 1 and pIdx <= C.SEQ_MAX_STEPS then
                local pst = F.getPolyStep(poly, pIdx);
                if not pst.active then
                    pst.active = true;
                    pst.vel = F.clamp(nt.vel / 127.0, 0.01, 1.0);
                    pst.prob = F.clamp(nt.prob, 0, 100);
                    pst.gate = F.clamp(math.floor(nt.len * 100 / polyStepPulses + 0.5), 25, 400);
                    pst.customNotes = { nt.note };
                else
                    pst.customNotes[#pst.customNotes + 1] = nt.note;
                end
            end
        end
        poly.stepPage = F.clamp(poly.stepPage, 0, F.getSeqMaxPages(poly.divIdx) - 1);
    end

    grid.stepPage = F.clamp(grid.stepPage, 0, F.getSeqMaxPages(grid.divIdx) - 1);
    F.refreshNavLEDs();
    F.refreshSeqPads();
    S.oledDirty = true;
end

function F.parseClipBridgeSnapshot(raw)
    if type(raw) ~= "string" or raw:sub(1, 3) ~= "V1," then
        return;
    end
    local semiPos = raw:find(";", 1, true);
    local hdr = semiPos and raw:sub(1, semiPos - 1) or raw;
    local snapSeq, cmdAck, ready, epoch, rev, selCol, selRow, seqMode, clipLen = hdr:match(
        "^V1,(%d+),(%d+),(%d+),(%d+),(%d+),(-?%d+),(-?%d+),(%d+),(%d+)$"
    );
    if snapSeq == nil then
        return;
    end
    snapSeq = tonumber(snapSeq);
    cmdAck = tonumber(cmdAck);
    if snapSeq == S.cbLastSnapSeq then
        return;
    end
    if cmdAck < S.cbLastCmdId and F.elapsedMs(S.cbLastCmdTime) < C.CB_CMD_TIMEOUT_MS then
        return;
    end
    S.cbLastSnapSeq = snapSeq;

    local wasReady = S.cbReady;
    S.cbReady = (tonumber(ready) == 1);
    S.cbEpoch = tonumber(epoch);
    S.cbRev = tonumber(rev);
    S.cbCol = tonumber(selCol);
    S.cbRow = tonumber(selRow);
    S.cbSeqMode = tonumber(seqMode);
    S.cbClipLen = tonumber(clipLen);

    if S.cbReady and not wasReady then
        F.cbLog(string.format("ready=1 col=%d row=%d epoch=%d len=%d",
            S.cbCol, S.cbRow, S.cbEpoch, S.cbClipLen));
        F.showNotify("CLIP BRIDGE ON");
        S.oledDirty = true;
    elseif not S.cbReady and wasReady then
        F.cbLog("ready=0 (disconnected)");
        S.oledDirty = true;
    end

    if S.cbReady and S.padMode == C.MODE_SEQ and S.seqHeldStep == nil then
        local notes = {};
        if semiPos ~= nil then
            local body = raw:sub(semiPos + 1);
            for nStr, tStr, vStr, lStr, pStr in body:gmatch("(%d+),(%d+),(%d+),(%d+),(%d+)") do
                notes[#notes + 1] = {
                    note = tonumber(nStr),
                    tick = tonumber(tStr),
                    vel = tonumber(vStr),
                    len = tonumber(lStr),
                    prob = tonumber(pStr),
                };
            end
        end
        F.hydrateSeqFromClipBridge(notes);
    end
end

function F.pollClipBridge()
    if S.cbLib == nil then
        return;
    end
    local wantActive = (S.padMode == C.MODE_SEQ);
    if wantActive ~= S.cbLastActiveFlag then
        S.cbLastActiveFlag = wantActive;
        F.sendClipBridgeCmd(wantActive and "ACTIVE,1" or "ACTIVE,0");
    end

    local interval = wantActive and C.CB_POLL_SEQ_MS or C.CB_POLL_IDLE_MS;
    if F.elapsedMs(S.cbLastPollTime) < interval then
        return;
    end
    S.cbLastPollTime = akaiFire.timer.Now();

    if S.cbLib.rxBegin(true) then
        local chunks = {};
        local rx = S.cbLib.rx;
        while true do
            local ch = rx("0", "1", "2", "3", "4", "5", "6", "7", "8", "9", ",", ";", "-", "V");
            if ch == nil then
                break;
            end
            chunks[#chunks + 1] = ch;
        end
        if #chunks > 0 then
            F.parseClipBridgeSnapshot(table.concat(chunks));
        end
    end
end

function F.syncGridLaneEvents(pat, laneIdx, onlyStepIdx)
    local grid, isDrum = F.getActiveGridState(pat);
    local lane = F.getGridLane(grid, laneIdx);

    if not F.isSeqSupportedTrack() then
        F.showNotify("UNSUPPORTED TRK");
        return;
    end

    local stepPulses = C.SEQ_DIV_PULSES[grid.divIdx];
    local midiNote = F.getGridLaneMidiNote(isDrum, laneIdx);

    if F.isClipBridgeReady() and onlyStepIdx ~= nil and lane.length == 0 then
        local halfStep = stepPulses // 2;
        local center = (onlyStepIdx - 1) * stepPulses;
        local t0 = (onlyStepIdx == 1) and 0 or math.max(0, center - halfStep);
        local t1 = center + halfStep;
        local st = lane.steps[onlyStepIdx];
        local parts = {};
        if st ~= nil and st.active then
            local vel7 = F.clamp(math.floor(st.vel * 127 + 0.5), 1, 127);
            local prob = F.clamp(math.floor(st.prob + 0.5), 0, 100);
            if isDrum and st.ratchet > 1 then
                local rCount = F.clamp(st.ratchet, 2, 8);
                local subStep = math.max(10, stepPulses // rCount);
                local subLen = math.max(20, math.floor((stepPulses * 0.85) / rCount));
                for r = 0, rCount - 1 do
                    local tc = math.max(0, center + st.nudge + r * subStep);
                    parts[#parts + 1] = string.format("%d,%d,%d,%d,%d", midiNote, tc, vel7, subLen, prob);
                end
            else
                local tc = math.max(0, center + st.nudge);
                local noteLen = isDrum
                    and ((st.lenTicks ~= nil and st.lenTicks > 0) and st.lenTicks or math.max(40, math.floor(stepPulses * 0.85)))
                    or math.max(30, math.floor(stepPulses * st.gate / 100));
                parts[#parts + 1] = string.format("%d,%d,%d,%d,%d", midiNote, tc, vel7, noteLen, prob);
            end
        end
        S.cbLastCmdId = S.cbLastCmdId + 1;
        S.cbLastCmdTime = akaiFire.timer.Now();
        local hdr = string.format("REPLACE,%d,%d,%d,%d,%d,%d,%d,%d",
            S.cbLastCmdId, S.cbCol, S.cbRow, midiNote, t0, t1, S.cbEpoch or 0, #parts);
        local payload = (#parts > 0) and (hdr .. ";" .. table.concat(parts, ";")) or hdr;
        lane.eventHandles = {};
        F.sendClipBridgeCmd(payload);
        return;
    end

    local totalSteps, loopLen = F.getSeqEmitSteps(lane.steps, lane.length, grid.divIdx);

    if F.isClipBridgeReady() then
        local parts = {};
        for t = 0, totalSteps - 1 do
            local st = lane.steps[(t % loopLen) + 1];
            if st ~= nil and st.active then
                local vel7 = F.clamp(math.floor(st.vel * 127 + 0.5), 1, 127);
                local prob = F.clamp(math.floor(st.prob + 0.5), 0, 100);
                if isDrum and st.ratchet > 1 then
                    local rCount = F.clamp(st.ratchet, 2, 8);
                    local subStep = math.max(10, stepPulses // rCount);
                    local subLen = math.max(20, math.floor((stepPulses * 0.85) / rCount));
                    for r = 0, rCount - 1 do
                        if #parts >= 512 then
                            break;
                        end
                        local tc = math.max(0, t * stepPulses + st.nudge + r * subStep);
                        parts[#parts + 1] = string.format("%d,%d,%d,%d,%d", midiNote, tc, vel7, subLen, prob);
                    end
                elseif #parts < 512 then
                    local tc = math.max(0, t * stepPulses + st.nudge);
                    local noteLen = isDrum
                        and ((st.lenTicks ~= nil and st.lenTicks > 0) and st.lenTicks or math.max(40, math.floor(stepPulses * 0.85)))
                        or math.max(30, math.floor(stepPulses * st.gate / 100));
                    parts[#parts + 1] = string.format("%d,%d,%d,%d,%d", midiNote, tc, vel7, noteLen, prob);
                end
            end
        end
        local endTick = totalSteps * stepPulses;
        S.cbLastCmdId = S.cbLastCmdId + 1;
        S.cbLastCmdTime = akaiFire.timer.Now();
        local hdr = string.format("REPLACE,%d,%d,%d,%d,0,%d,%d,%d",
            S.cbLastCmdId, S.cbCol, S.cbRow, midiNote, endTick, S.cbEpoch or 0, #parts);
        local payload = (#parts > 0) and (hdr .. ";" .. table.concat(parts, ";")) or hdr;
        lane.eventHandles = {};
        F.sendClipBridgeCmd(payload);
        return;
    end

    for _, ev in ipairs(lane.eventHandles) do
        F.seqDeleteEvent(lane.useClip, ev);
    end
    lane.eventHandles = {};

    local useClip = F.useSelectedClipEvents();
    lane.useClip = useClip;

    for t = 0, totalSteps - 1 do
        local st = lane.steps[(t % loopLen) + 1];
        if st ~= nil and st.active then
            local tc = math.max(0, t * stepPulses + st.nudge);
            local noteLen = isDrum
                and math.max(40, math.floor(stepPulses * 0.85))
                or math.max(30, math.floor(stepPulses * st.gate / 100));
            local ev = F.seqCreateNote(useClip, midiNote, tc, st.vel, noteLen, st.prob);
            if ev ~= nil then
                if isDrum and st.ratchet > 1 then
                    ev = F.seqSetRatchet(useClip, ev, st.ratchet);
                end
                lane.eventHandles[#lane.eventHandles + 1] = ev;
            end
        end
    end
end

function F.syncPolyEvents(pat, onlyStepIdx)
    local p = pat.poly;

    if not F.isSeqSupportedTrack() then
        F.showNotify("UNSUPPORTED TRK");
        return;
    end

    local stepPulses = C.SEQ_DIV_PULSES[p.divIdx];

    if F.isClipBridgeReady() and onlyStepIdx ~= nil and p.length == 0 then
        local halfStep = stepPulses // 2;
        local center = (onlyStepIdx - 1) * stepPulses;
        local t0 = (onlyStepIdx == 1) and 0 or math.max(0, center - halfStep);
        local t1 = center + halfStep;
        local st = p.steps[onlyStepIdx];
        local parts = {};
        if st ~= nil and st.active then
            local notes = F.computePolyStepNotes(p, st);
            local noteLen = math.max(30, math.floor(stepPulses * st.gate / 100));
            local vel7 = F.clamp(math.floor(st.vel * 127 + 0.5), 1, 127);
            local prob = F.clamp(math.floor(st.prob + 0.5), 0, 100);
            for k, midiNote in ipairs(notes) do
                local tc = math.max(0, center + (k - 1) * st.strum);
                parts[#parts + 1] = string.format("%d,%d,%d,%d,%d", midiNote, tc, vel7, noteLen, prob);
            end
        end
        S.cbLastCmdId = S.cbLastCmdId + 1;
        S.cbLastCmdTime = akaiFire.timer.Now();
        local hdr = string.format("REPLACE,%d,%d,%d,-1,%d,%d,%d,%d",
            S.cbLastCmdId, S.cbCol, S.cbRow, t0, t1, S.cbEpoch or 0, #parts);
        local payload = (#parts > 0) and (hdr .. ";" .. table.concat(parts, ";")) or hdr;
        p.eventHandles = {};
        F.sendClipBridgeCmd(payload);
        return;
    end

    local totalSteps, loopLen = F.getSeqEmitSteps(p.steps, p.length, p.divIdx);

    if F.isClipBridgeReady() then
        local parts = {};
        for t = 0, totalSteps - 1 do
            local st = p.steps[(t % loopLen) + 1];
            if st ~= nil and st.active then
                local notes = F.computePolyStepNotes(p, st);
                local noteLen = math.max(30, math.floor(stepPulses * st.gate / 100));
                local vel7 = F.clamp(math.floor(st.vel * 127 + 0.5), 1, 127);
                local prob = F.clamp(math.floor(st.prob + 0.5), 0, 100);
                for k, midiNote in ipairs(notes) do
                    if #parts >= 512 then
                        break;
                    end
                    local tc = math.max(0, t * stepPulses + (k - 1) * st.strum);
                    parts[#parts + 1] = string.format("%d,%d,%d,%d,%d", midiNote, tc, vel7, noteLen, prob);
                end
            end
        end
        local endTick = totalSteps * stepPulses;
        S.cbLastCmdId = S.cbLastCmdId + 1;
        S.cbLastCmdTime = akaiFire.timer.Now();
        local hdr = string.format("REPLACE,%d,%d,%d,-1,0,%d,%d,%d",
            S.cbLastCmdId, S.cbCol, S.cbRow, endTick, S.cbEpoch or 0, #parts);
        local payload = (#parts > 0) and (hdr .. ";" .. table.concat(parts, ";")) or hdr;
        p.eventHandles = {};
        F.sendClipBridgeCmd(payload);
        return;
    end

    for _, ev in ipairs(p.eventHandles) do
        F.seqDeleteEvent(p.useClip, ev);
    end
    p.eventHandles = {};

    local useClip = F.useSelectedClipEvents();
    p.useClip = useClip;

    for t = 0, totalSteps - 1 do
        local st = p.steps[(t % loopLen) + 1];
        if st ~= nil and st.active then
            local notes = F.computePolyStepNotes(p, st);
            local noteLen = math.max(30, math.floor(stepPulses * st.gate / 100));
            for k, midiNote in ipairs(notes) do
                local tc = math.max(0, t * stepPulses + (k - 1) * st.strum);
                local ev = F.seqCreateNote(useClip, midiNote, tc, st.vel, noteLen, st.prob);
                if ev ~= nil then
                    p.eventHandles[#p.eventHandles + 1] = ev;
                end
            end
        end
    end
end

function F.mutatePolyPattern(pat)
    local p = pat.poly;
    local scaleLen = #C.SEQ_SCALES[p.scaleIdx].iv;
    local startS = p.stepPage * C.PAD_COLS + 1;
    local endS = (p.length > 0 and p.length < startS + C.PAD_COLS - 1)
        and p.length or (startS + C.PAD_COLS - 1);
    for s = startS, endS do
        local isDown = ((s - 1) % 4) == 0;
        local chance = isDown and 75 or 30;
        if F.seqNextRand(100) <= chance then
            local st = F.getPolyStep(p, s);
            st.active = true;
            st.degree = F.seqNextRand(scaleLen) - 1;
            st.chord = p.brushChord;
            st.inv = (F.seqNextRand(3) - 1);
            st.octave = p.octave;
            st.vel = (isDown and 0.92 or (0.55 + F.seqNextRand(35) / 100.0));
            st.gate = isDown and 115 or 85;
            st.strum = p.brushStrum;
            st.prob = isDown and 100 or (65 + F.seqNextRand(35));
            st.customNotes = nil;
        else
            p.steps[s] = nil;
        end
    end
    F.syncPolyEvents(pat);
    F.showNotify(string.format("BAR %d MUTATED", p.stepPage + 1));
end

function F.rotateStepSlice(stepsTbl, startIdx, len, dir)
    local copy = {};
    for i = 1, len do
        local src = ((i - 1 - dir) % len) + 1;
        copy[i] = stepsTbl[startIdx + src - 1];
    end
    for i = 1, len do
        stepsTbl[startIdx + i - 1] = copy[i];
    end
end

function F.rotateGridLane(pat, laneIdx, dir)
    local grid = F.getActiveGridState(pat);
    local lane = F.getGridLane(grid, laneIdx);
    local startIdx = (lane.length > 0) and 1 or (grid.stepPage * C.PAD_COLS + 1);
    local len = (lane.length > 0) and lane.length or C.PAD_COLS;
    F.rotateStepSlice(lane.steps, startIdx, len, dir);
    F.syncGridLaneEvents(pat, laneIdx);
end

function F.rotatePolyPattern(pat, dir)
    local p = pat.poly;
    local startIdx = (p.length > 0) and 1 or (p.stepPage * C.PAD_COLS + 1);
    local len = (p.length > 0) and p.length or C.PAD_COLS;
    F.rotateStepSlice(p.steps, startIdx, len, dir);
    F.syncPolyEvents(pat);
end

function F.readSeqStepKnobDisplay(knobIdx)
    if S.seqHeldStep == nil then
        return "", "";
    end
    local pat = F.getSeqPattern();
    if S.seqHeldStep.kind == "grid" then
        local grid, isDrum = F.getActiveGridState(pat);
        local st = F.getGridStep(F.getGridLane(grid, S.seqHeldStep.laneIdx), S.seqHeldStep.stepIdx);
        if knobIdx == 0 then
            return "STEP VEL", string.format("%d%%", math.floor(st.vel * 100 + 0.5));
        elseif knobIdx == 1 then
            return "PROB", string.format("%d%%", st.prob);
        elseif knobIdx == 2 then
            if isDrum then
                return "RATCHET", string.format("x%d", st.ratchet);
            end
            return "GATE", string.format("%d%%", st.gate);
        end
        return "NUDGE", string.format("%+d ticks", st.nudge);
    else
        local st = F.getPolyStep(pat.poly, S.seqHeldStep.stepIdx);
        if knobIdx == 0 then
            local lbl = (st.customNotes and #st.customNotes > 0)
                and ("CUSTOM " .. tostring(#st.customNotes))
                or C.SEQ_CHORD_NAMES[st.chord];
            return "VOICING", lbl;
        elseif knobIdx == 1 then
            return "STRUM", string.format("%d ticks", st.strum);
        elseif knobIdx == 2 then
            return "GATE", string.format("%d%%", st.gate);
        end
        return "PROB", string.format("%d%%", st.prob);
    end
end

function F.handleSeqStepKnob(knobIdx, rawValue)
    if S.seqHeldStep == nil then
        return;
    end
    local delta = F.decodeRelativeCC(rawValue);
    if delta == 0 then
        return;
    end
    local pat = F.getSeqPattern();
    S.seqHeldStep.modified = true;
    S.lastTouchedKnob = knobIdx + 1;

    if S.seqHeldStep.kind == "grid" then
        local grid, isDrum = F.getActiveGridState(pat);
        local laneIdx = S.seqHeldStep.laneIdx;
        local st = F.getGridStep(F.getGridLane(grid, laneIdx), S.seqHeldStep.stepIdx);
        st.active = true;
        if knobIdx == 0 then
            local inc = S.shiftHeld and 0.01 or 0.05;
            st.vel = F.clamp(st.vel + delta * inc, 0.05, 1.0);
        elseif knobIdx == 1 then
            local inc = S.shiftHeld and 1 or 5;
            st.prob = F.clamp(st.prob + delta * inc, 10, 100);
        elseif knobIdx == 2 then
            if isDrum then
                st.ratchet = F.clamp(st.ratchet + delta, 1, 8);
            else
                local inc = S.shiftHeld and 5 or 15;
                st.gate = F.clamp(st.gate + delta * inc, 25, 400);
            end
        else
            local inc = S.shiftHeld and 2 or 10;
            st.nudge = F.clamp(st.nudge + delta * inc, -60, 60);
        end
        F.syncGridLaneEvents(pat, laneIdx, S.seqHeldStep.stepIdx);
    else
        local st = F.getPolyStep(pat.poly, S.seqHeldStep.stepIdx);
        st.active = true;
        if knobIdx == 0 then
            st.chord = F.clamp(st.chord + delta, 1, #C.SEQ_CHORD_NAMES);
            st.customNotes = nil;
        elseif knobIdx == 1 then
            local inc = S.shiftHeld and 1 or 5;
            st.strum = F.clamp(st.strum + delta * inc, 0, 60);
        elseif knobIdx == 2 then
            local inc = S.shiftHeld and 5 or 15;
            st.gate = F.clamp(st.gate + delta * inc, 25, 400);
        else
            local inc = S.shiftHeld and 1 or 5;
            st.prob = F.clamp(st.prob + delta * inc, 10, 100);
        end
        F.syncPolyEvents(pat, S.seqHeldStep.stepIdx);
    end
    S.activeParamName, S.activeParamValue = F.readSeqStepKnobDisplay(knobIdx);
    F.refreshSeqPads();
    S.oledDirty = true;
end

function F.refreshSeqPads()
    local pat = F.getSeqPattern();
    local playing = mpc.sequencer.Playing.value;
    local playheadPulse = playing and mpc.sequencer.PlayheadPosition() or nil;

    if not F.isChordSeqActive() then
        local grid, isDrum = F.getActiveGridState(pat);
        local stepPulses = C.SEQ_DIV_PULSES[grid.divIdx];
        local rawStep = playheadPulse and (playheadPulse // stepPulses) or nil;
        local pageOffset = grid.stepPage * C.PAD_COLS;
        local defaultLoopLen = F.clamp(F.getSeqLoopPulses() // stepPulses, C.PAD_COLS, C.SEQ_MAX_STEPS);
        for row = 0, C.PAD_ROWS - 1 do
            local laneIdx = F.gridRowToLaneIdx(grid, row);
            local lane = grid.lanes[laneIdx];
            local lr, lg, lb = F.getGridLaneRgb(isDrum, laneIdx);
            local loopLen = defaultLoopLen;
            if lane ~= nil then
                local _, emitLen = F.getSeqEmitSteps(lane.steps, lane.length, grid.divIdx);
                loopLen = emitLen;
            end
            local phStep = rawStep and ((rawStep % loopLen) + 1) or -1;
            for col = 0, C.PAD_COLS - 1 do
                local idx = row * C.PAD_COLS + col;
                local stepIdx = pageOffset + col + 1;
                if lane ~= nil and lane.length > 0 and stepIdx > lane.length then
                    F.setDesiredPadRGB(idx, 0, 0, 0);
                elseif S.seqHeldStep ~= nil and S.seqHeldStep.kind == "grid"
                    and S.seqHeldStep.laneIdx == laneIdx and S.seqHeldStep.stepIdx == stepIdx then
                    F.setDesiredPadRGB(idx, 127, 127, 127);
                else
                    local st = (lane ~= nil) and lane.steps[stepIdx] or nil;
                    if stepIdx == phStep then
                        if st ~= nil and st.active then
                            F.setDesiredPadRGB(idx, 127, 127, 127);
                        else
                            F.setDesiredPadRGB(idx, 0, 64, 96);
                        end
                    elseif st ~= nil and st.active then
                        local bright = 0.55 + st.vel * 0.45;
                        local r, g, b = F.scaleRgb(lr, lg, lb, bright);
                        if isDrum and st.ratchet > 1 then
                            r = F.clamp(r + 36, 0, 127);
                            b = F.clamp(b + 36, 0, 127);
                        elseif (not isDrum) and st.gate > 100 then
                            r = F.clamp(r + 48, 0, 127);
                            g = F.clamp(g + 24, 0, 127);
                        elseif st.prob < 100 then
                            g = F.clamp(g + 24, 0, 127);
                        end
                        F.setDesiredPadRGB(idx, r, g, b);
                    elseif (col % 4) == 0 then
                        if laneIdx == grid.activeLane then
                            if col == 0 then
                                F.setDesiredPadRGB(idx, 14, 14, 16);
                            else
                                F.setDesiredPadRGB(idx, 10, 10, 12);
                            end
                        else
                            if col == 0 then
                                F.setDesiredPadRGB(idx, 10, 10, 12);
                            else
                                F.setDesiredPadRGB(idx, 7, 7, 9);
                            end
                        end
                    else
                        F.setDesiredPadRGB(idx, 0, 0, 0);
                    end
                end
            end
        end
        return;
    end

    -- Polyphonic Melodic / Chord Sequencer (PSEQ)
    local p = pat.poly;
    local stepPulses = C.SEQ_DIV_PULSES[p.divIdx];
    local pageOffset = p.stepPage * C.PAD_COLS;
    local _, polyLoopLen = F.getSeqEmitSteps(p.steps, p.length, p.divIdx);
    local phStep = playheadPulse and (((playheadPulse // stepPulses) % polyLoopLen) + 1) or -1;
    local editStep = (S.seqHeldStep ~= nil and S.seqHeldStep.kind == "poly")
        and p.steps[S.seqHeldStep.stepIdx] or nil;
    local selDeg = editStep and editStep.degree or p.brushDegree;
    local selChord = editStep and editStep.chord or p.brushChord;
    local selInv = editStep and editStep.inv or p.brushInv;
    local selVelLevel = editStep and F.clamp(math.floor(editStep.vel * 16 + 0.5), 1, 16) or p.brushVel;
    local scaleLen = #C.SEQ_SCALES[p.scaleIdx].iv;

    -- Row 0: 16 steps (visible bar page)
    for col = 0, C.PAD_COLS - 1 do
        local stepIdx = pageOffset + col + 1;
        if p.length > 0 and stepIdx > p.length then
            F.setDesiredPadRGB(col, 0, 0, 0);
        elseif S.seqHeldStep ~= nil and S.seqHeldStep.kind == "poly" and S.seqHeldStep.stepIdx == stepIdx then
            F.setDesiredPadRGB(col, 127, 127, 127);
        else
            local st = p.steps[stepIdx];
            if stepIdx == phStep then
                if st ~= nil and st.active then
                    F.setDesiredPadRGB(col, 127, 127, 127);
                else
                    F.setDesiredPadRGB(col, 0, 64, 96);
                end
            elseif st ~= nil and st.active then
                if st.customNotes ~= nil and #st.customNotes > 0 then
                    F.setDesiredPadRGB(col, 0, 108, 127);
                elseif st.gate > 100 then
                    F.setDesiredPadRGB(col, 127, 68, 0);
                else
                    F.setDesiredPadRGB(col, 92, 24, 127);
                end
            elseif (col % 4) == 0 then
                if col == 0 then
                    F.setDesiredPadRGB(col, 14, 14, 16);
                else
                    F.setDesiredPadRGB(col, 10, 10, 12);
                end
            else
                F.setDesiredPadRGB(col, 0, 0, 0);
            end
        end
    end

    -- Row 1: 16 scale degrees
    for col = 0, C.PAD_COLS - 1 do
        local idx = C.PAD_COLS + col;
        if col == selDeg then
            F.setDesiredPadRGB(idx, 127, 127, 127);
        elseif (col % scaleLen) == 0 then
            F.setDesiredPadRGB(idx, 0, 56, 127);
        else
            F.setDesiredPadRGB(idx, 10, 34, 48);
        end
    end

    -- Row 2: 0..7 voicings, 8..10 inversions, 11..12 oct -/+, 13 root, 14 scale, 15 mutate
    local r2 = C.PAD_COLS * 2;
    for col = 0, 7 do
        if (col + 1) == selChord then
            F.setDesiredPadRGB(r2 + col, 127, 127, 127);
        else
            F.setDesiredPadRGB(r2 + col, 32, 12, 56);
        end
    end
    for col = 8, 10 do
        if (col - 8) == selInv then
            F.setDesiredPadRGB(r2 + col, 127, 127, 127);
        else
            F.setDesiredPadRGB(r2 + col, 8, 36, 44);
        end
    end
    F.setDesiredPadRGB(r2 + 11, 64, 36, 0);
    F.setDesiredPadRGB(r2 + 12, 96, 56, 0);
    F.setDesiredPadRGB(r2 + 13, 0, 40, 110);
    F.setDesiredPadRGB(r2 + 14, 0, 64, 24);
    F.setDesiredPadRGB(r2 + 15, 110, 0, 72);

    -- Row 3: 16-level velocity bar
    F.renderVelocityBarRow(3, selVelLevel);
end

function F.snapshotMpcPads()
    for p = 1, 16 do
        local ok, down = pcall(mpc.controlSurface.pads.IsPressed, p);
        S.seqPrevMpcPadDown[p] = ok and (down == true) or false;
    end
end

function F.drainExternalMidi()
    if S.cbLib ~= nil and S.cbLib.midiClear ~= nil then
        pcall(S.cbLib.midiClear);
    end
end

function F.pollMpcPadsForStepCapture()
    if S.padMode ~= C.MODE_SEQ or S.seqHeldStep == nil then
        return;
    end
    local pat = F.getSeqPattern();
    local curBank = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
    for p = 1, 16 do
        local okD, down = pcall(mpc.controlSurface.pads.IsPressed, p);
        local isDown = okD and (down == true) or false;
        if isDown and not S.seqPrevMpcPadDown[p] then
            local okV, rawVel = pcall(mpc.controlSurface.pads.Velocity, p);
            local vel = (okV and type(rawVel) == "number" and rawVel > 0.05) and F.clamp(rawVel, 0.1, 1.0) or 0.85;
            if S.seqHeldStep.kind == "grid" then
                local grid, isDrum = F.getActiveGridState(pat);
                local laneIdx = S.seqHeldStep.laneIdx;
                local lane = F.getGridLane(grid, laneIdx);
                local st = F.getGridStep(lane, S.seqHeldStep.stepIdx);
                -- Keep lanes locked to screen order; capture live MPC pad velocity on this step
                st.active = true;
                st.vel = vel;
                S.seqHeldStep.modified = true;
                F.syncGridLaneEvents(pat, laneIdx, S.seqHeldStep.stepIdx);
                F.showNotify(string.format("%s S%02d V%d%%",
                    F.getGridLaneLabel(isDrum, laneIdx), S.seqHeldStep.stepIdx, math.floor(vel * 100 + 0.5)));
            else
                local stepIdx = S.seqHeldStep.stepIdx;
                local st = F.getPolyStep(pat.poly, stepIdx);
                local midiNote = F.clamp(36 + curBank * 16 + (p - 1), 0, 127);
                if not S.seqHeldStep.mpcCaptureStarted then
                    st.customNotes = { midiNote };
                    st.vel = vel;
                    S.seqHeldStep.mpcCaptureStarted = true;
                else
                    local exists = false;
                    for _, n in ipairs(st.customNotes) do
                        if n == midiNote then
                            exists = true;
                            break;
                        end
                    end
                    if not exists and #st.customNotes < 6 then
                        st.customNotes[#st.customNotes + 1] = midiNote;
                        table.sort(st.customNotes);
                    end
                end
                st.active = true;
                S.seqHeldStep.modified = true;
                F.syncPolyEvents(pat, stepIdx);
                F.showNotify(string.format("S%02d CHORD (%d)", stepIdx, #st.customNotes));
            end
            F.refreshSeqPads();
            S.oledDirty = true;
        end
        S.seqPrevMpcPadDown[p] = isDown;
    end
end

function F.pollExternalMidiForStepCapture()
    if S.padMode ~= C.MODE_SEQ or S.seqHeldStep == nil
        or S.cbLib == nil or S.cbLib.midiBegin == nil or S.cbLib.midiRx == nil then
        return;
    end
    if not S.cbLib.midiBegin(true) then
        return;
    end
    local chunks = {};
    local rx = S.cbLib.midiRx;
    while true do
        local ch = rx("0", "1", "2", "3", "4", "5", "6", "7", "8", "9", ",", ";");
        if ch == nil then
            break;
        end
        chunks[#chunks + 1] = ch;
    end
    if #chunks == 0 then
        return;
    end
    local raw = table.concat(chunks);
    local captured = {};
    for nStr, vStr in raw:gmatch("(%d+),(%d+)") do
        local note = tonumber(nStr);
        local vel7 = tonumber(vStr);
        if note ~= nil and vel7 ~= nil and note >= 0 and note <= 127 and vel7 > 0 then
            captured[#captured + 1] = {
                note = note,
                vel = F.clamp(vel7 / 127.0, 0.1, 1.0),
            };
        end
    end
    if #captured == 0 then
        return;
    end

    local pat = F.getSeqPattern();
    local stepIdx = S.seqHeldStep.stepIdx;
    if S.seqHeldStep.kind == "poly" then
        local st = F.getPolyStep(pat.poly, stepIdx);
        for _, ev in ipairs(captured) do
            if not S.seqHeldStep.extMidiCaptureStarted then
                st.customNotes = { ev.note };
                st.vel = ev.vel;
                S.seqHeldStep.extMidiCaptureStarted = true;
            else
                local exists = false;
                for _, n in ipairs(st.customNotes) do
                    if n == ev.note then
                        exists = true;
                        break;
                    end
                end
                if not exists and #st.customNotes < 6 then
                    st.customNotes[#st.customNotes + 1] = ev.note;
                    table.sort(st.customNotes);
                end
                if ev.vel > st.vel then
                    st.vel = ev.vel;
                end
            end
        end
        st.active = true;
        S.seqHeldStep.modified = true;
        F.syncPolyEvents(pat, stepIdx);
        F.showNotify(string.format("S%02d CHORD (%d)", stepIdx, #st.customNotes));
    else
        local grid, isDrum = F.getActiveGridState(pat);
        if isDrum then
            local ev = captured[#captured];
            local laneIdx = S.seqHeldStep.laneIdx;
            local lane = F.getGridLane(grid, laneIdx);
            local st = F.getGridStep(lane, stepIdx);
            st.active = true;
            st.vel = ev.vel;
            S.seqHeldStep.modified = true;
            F.syncGridLaneEvents(pat, laneIdx, stepIdx);
            F.showNotify(string.format("%s S%02d V%d%%",
                F.getGridLaneLabel(true, laneIdx), stepIdx, math.floor(ev.vel * 100 + 0.5)));
        else
            -- MSEQ: stamp every played note across the full 0-127 piano roll on this step
            if not S.seqHeldStep.extMidiCaptureStarted then
                S.seqHeldStep.extMidiCaptureStarted = true;
                if not S.seqHeldStep.wasActive then
                    local phLaneIdx = S.seqHeldStep.laneIdx;
                    local keepPh = false;
                    for _, ev in ipairs(captured) do
                        if (ev.note + 1) == phLaneIdx then
                            keepPh = true;
                            break;
                        end
                    end
                    if not keepPh then
                        local phLane = F.getGridLane(grid, phLaneIdx);
                        local phStep = phLane.steps[stepIdx];
                        if phStep ~= nil then
                            phStep.active = false;
                            phStep.lenTicks = nil;
                            F.syncGridLaneEvents(pat, phLaneIdx, stepIdx);
                        end
                    end
                end
            end
            for _, ev in ipairs(captured) do
                local targetLaneIdx = ev.note + 1;
                local lane = F.getGridLane(grid, targetLaneIdx);
                local st = F.getGridStep(lane, stepIdx);
                st.active = true;
                st.vel = ev.vel;
                st.lenTicks = nil;
                F.syncGridLaneEvents(pat, targetLaneIdx, stepIdx);
                S.seqHeldStep.extCapturedCount = (S.seqHeldStep.extCapturedCount or 0) + 1;
            end
            S.seqHeldStep.modified = true;
            if #captured == 1 then
                F.showNotify(string.format("S%02d +%s", stepIdx, F.getGridLaneLabel(false, captured[1].note + 1)));
            else
                F.showNotify(string.format("S%02d CHORD (%d)", stepIdx, S.seqHeldStep.extCapturedCount));
            end
        end
    end
    F.refreshSeqPads();
    S.oledDirty = true;
end

function F.handleSeqPadPress(col, row)
    local pat = F.getSeqPattern();
    if not F.isChordSeqActive() then
        local grid, isDrum = F.getActiveGridState(pat);
        local laneIdx = F.gridRowToLaneIdx(grid, row);
        local stepIdx = grid.stepPage * C.PAD_COLS + col + 1;
        local lane = F.getGridLane(grid, laneIdx);
        local laneLabel = F.getGridLaneLabel(isDrum, laneIdx);
        grid.activeLane = laneIdx;
        if S.shiftHeld then
            if lane.length == stepIdx then
                lane.length = 0;
                F.showNotify(laneLabel .. " LEN AUTO");
            else
                lane.length = stepIdx;
                F.showNotify(string.format("%s LEN %d", laneLabel, lane.length));
            end
            F.syncGridLaneEvents(pat, laneIdx);
        elseif S.altHeld then
            local st = F.getGridStep(lane, stepIdx);
            st.active = true;
            if isDrum then
                st.vel = (st.vel >= 0.90) and 0.55 or 1.0;
                F.showNotify(string.format("%s S%02d V%d%%", laneLabel, stepIdx, math.floor(st.vel * 100 + 0.5)));
            else
                st.gate = (st.gate > 100) and 90 or 115;
                F.showNotify(laneLabel .. (st.gate > 100 and " SLIDE ON" or " SLIDE OFF"));
            end
            F.syncGridLaneEvents(pat, laneIdx, stepIdx);
        else
            F.commitHeldSeqStep();
            local st = F.getGridStep(lane, stepIdx);
            local wasActive = st.active;
            if not wasActive then
                st.active = true;
                st.lenTicks = nil;
                F.syncGridLaneEvents(pat, laneIdx, stepIdx);
            end
            S.seqHeldStep = {
                kind = "grid",
                row = row,
                col = col,
                laneIdx = laneIdx,
                stepIdx = stepIdx,
                wasActive = wasActive,
                modified = false,
                mpcCaptureStarted = false,
                extMidiCaptureStarted = false,
                extCapturedCount = 0,
            };
            F.snapshotMpcPads();
            F.drainExternalMidi();
            F.applyKnobMappings();
        end
        F.refreshRowLEDs();
        F.refreshSeqPads();
        S.oledDirty = true;
        return;
    end

    -- Polyphonic Melodic / Chord Sequencer (PSEQ)
    local p = pat.poly;
    if row == 0 then
        local stepIdx = p.stepPage * C.PAD_COLS + col + 1;
        if S.shiftHeld then
            if p.length == stepIdx then
                p.length = 0;
                F.showNotify("POLY LEN AUTO");
            else
                p.length = stepIdx;
                F.showNotify(string.format("POLY LEN %d", p.length));
            end
            F.syncPolyEvents(pat);
        elseif S.altHeld then
            local st = F.getPolyStep(p, stepIdx);
            st.active = true;
            st.gate = (st.gate > 100) and 90 or 115;
            F.syncPolyEvents(pat, stepIdx);
            F.showNotify(st.gate > 100 and "SLIDE ON" or "SLIDE OFF");
        else
            F.commitHeldSeqStep();
            local st = F.getPolyStep(p, stepIdx);
            local wasActive = st.active;
            if not wasActive then
                st.active = true;
                st.degree = p.brushDegree;
                st.chord = p.brushChord;
                st.inv = p.brushInv;
                st.octave = p.octave;
                st.vel = p.brushVel / 16.0;
                st.gate = p.brushGate;
                st.strum = p.brushStrum;
                st.prob = p.brushProb;
                st.customNotes = nil;
                F.syncPolyEvents(pat, stepIdx);
            end
            S.seqHeldStep = {
                kind = "poly",
                row = 0,
                col = col,
                stepIdx = stepIdx,
                wasActive = wasActive,
                modified = false,
                mpcCaptureStarted = false,
                extMidiCaptureStarted = false,
                extCapturedCount = 0,
            };
            F.snapshotMpcPads();
            F.drainExternalMidi();
            F.applyKnobMappings();
        end
    elseif row == 1 then
        if S.seqHeldStep ~= nil and S.seqHeldStep.kind == "poly" then
            local st = F.getPolyStep(p, S.seqHeldStep.stepIdx);
            st.degree = col;
            st.customNotes = nil;
            st.active = true;
            S.seqHeldStep.modified = true;
            F.syncPolyEvents(pat, S.seqHeldStep.stepIdx);
        else
            p.brushDegree = col;
        end
        F.showNotify(string.format("DEG %d", col + 1));
    elseif row == 2 then
        local editStep = (S.seqHeldStep ~= nil and S.seqHeldStep.kind == "poly")
            and F.getPolyStep(p, S.seqHeldStep.stepIdx) or nil;
        if col <= 7 then
            if editStep then
                editStep.chord = col + 1;
                editStep.customNotes = nil;
                editStep.active = true;
                S.seqHeldStep.modified = true;
                F.syncPolyEvents(pat, S.seqHeldStep.stepIdx);
            else
                p.brushChord = col + 1;
            end
            F.showNotify(C.SEQ_CHORD_NAMES[col + 1]);
        elseif col <= 10 then
            local inv = col - 8;
            if editStep then
                editStep.inv = inv;
                editStep.customNotes = nil;
                editStep.active = true;
                S.seqHeldStep.modified = true;
                F.syncPolyEvents(pat, S.seqHeldStep.stepIdx);
            else
                p.brushInv = inv;
            end
            F.showNotify("INV " .. tostring(inv));
        elseif col == 11 or col == 12 then
            local delta = (col == 11) and -1 or 1;
            if editStep then
                editStep.octave = F.clamp(editStep.octave + delta, 1, 6);
                editStep.customNotes = nil;
                editStep.active = true;
                S.seqHeldStep.modified = true;
                F.syncPolyEvents(pat, S.seqHeldStep.stepIdx);
                F.showNotify("STEP OCT " .. tostring(editStep.octave));
            else
                p.octave = F.clamp(p.octave + delta, 1, 6);
                F.showNotify("OCT " .. tostring(p.octave));
            end
        elseif col == 13 then
            p.rootPc = (p.rootPc + 1) % 12;
            F.syncPolyEvents(pat);
            F.showNotify("ROOT " .. C.NOTE_NAMES[p.rootPc + 1]);
        elseif col == 14 then
            p.scaleIdx = (p.scaleIdx % #C.SEQ_SCALES) + 1;
            F.syncPolyEvents(pat);
            F.showNotify("SCALE " .. C.SEQ_SCALES[p.scaleIdx].name);
        else
            F.mutatePolyPattern(pat);
        end
    elseif row == 3 then
        local velLevel = col + 1;
        if S.seqHeldStep ~= nil and S.seqHeldStep.kind == "poly" then
            local st = F.getPolyStep(p, S.seqHeldStep.stepIdx);
            st.vel = velLevel / 16.0;
            st.active = true;
            S.seqHeldStep.modified = true;
            F.syncPolyEvents(pat, S.seqHeldStep.stepIdx);
        else
            p.brushVel = velLevel;
        end
        F.showNotify(string.format("VEL %d%%", math.floor((velLevel / 16.0) * 100 + 0.5)));
    end
    F.refreshSeqPads();
    S.oledDirty = true;
end

function F.commitHeldSeqStep()
    if S.seqHeldStep == nil then
        return;
    end
    local held = S.seqHeldStep;
    S.seqHeldStep = nil;

    if held.wasActive and not held.modified then
        local pat = F.getSeqPattern();
        if held.kind == "grid" then
            local grid = F.getActiveGridState(pat);
            local laneIdx = held.laneIdx;
            local st = F.getGridStep(F.getGridLane(grid, laneIdx), held.stepIdx);
            st.active = false;
            st.lenTicks = nil;
            F.syncGridLaneEvents(pat, laneIdx, held.stepIdx);
        else
            F.getPolyStep(pat.poly, held.stepIdx).active = false;
            F.syncPolyEvents(pat, held.stepIdx);
        end
    end
end

function F.handleSeqPadRelease(col, row)
    if S.seqHeldStep == nil then
        return;
    end
    if S.seqHeldStep.row ~= row or S.seqHeldStep.col ~= col then
        return;
    end
    F.commitHeldSeqStep();
    F.applyKnobMappings();
    F.refreshSeqPads();
    S.oledDirty = true;
end

function F.handlePerfPadPress(col, row)
    local arp = mpc.sequencer.arpeggiator;
    if F.isDrumPerfActive() then
        if col < 8 then
            return;
        end
        if row == 0 then
            local div = C.PERF_RATE_DIVS[col - 7];
            pcall(mpc.sequencer.quantiser.SetTimeDivision, div);
            if S.shiftHeld then
                local okAct, act = pcall(arp.GetAction);
                if okAct and act == 0 then
                    pcall(arp.SetAction, 1);
                end
                pcall(arp.SetEnabled, true);
            end
            F.showNotify("ROLL " .. div);
        elseif row == 1 then
            if col == 8 then
                local okEn, en = pcall(arp.GetEnabled);
                local nextEn = not (okEn and en == true);
                if nextEn then
                    local okAct, act = pcall(arp.GetAction);
                    if okAct and act == 0 then
                        pcall(arp.SetAction, 1);
                    end
                end
                pcall(arp.SetEnabled, nextEn);
                F.showNotify(nextEn and "REPEAT ON" or "REPEAT OFF");
            elseif col == 9 then
                if S.perfMomentaryRoll == nil then
                    local okEn, en = pcall(arp.GetEnabled);
                    local okAct, act = pcall(arp.GetAction);
                    local prevEn = (okEn and en == true);
                    local prevAct = (okAct and type(act) == "number") and math.floor(act) or 0;
                    S.perfMomentaryRoll = { prevEnabled = prevEn, prevAction = prevAct };
                    if prevAct ~= 1 and prevAct ~= 2 then
                        pcall(arp.SetAction, 1);
                    end
                    pcall(arp.SetEnabled, true);
                    F.showNotify("ROLL HOLD");
                end
            elseif col == 10 then
                if S.shiftHeld then
                    local okLM, lm = pcall(arp.GetLatchMode);
                    local nextLM = ((okLM and lm == 1) and 0 or 1);
                    pcall(arp.SetLatchMode, nextLM);
                    F.showNotify((nextLM == 1) and "LATCH ADD" or "LATCH RESET");
                else
                    local okLat, lat = pcall(arp.GetLatch);
                    local nextLat = not (okLat and lat == true);
                    pcall(arp.SetLatch, nextLat);
                    F.showNotify(nextLat and "LATCH ON" or "LATCH OFF");
                end
            elseif col == 11 then
                local okAct, act = pcall(arp.GetAction);
                local nextAct = (okAct and act == 2) and 1 or 2;
                pcall(arp.SetAction, nextAct);
                F.showNotify(C.ARP_ACTION_NAMES[nextAct + 1]);
            elseif col == 12 or col == 13 then
                local okAct, act = pcall(arp.GetAction);
                local curAct = (okAct and type(act) == "number") and math.floor(act) or 1;
                local delta = (col == 12) and -1 or 1;
                local nextIdx = F.setActiveArpPatternIndex(curAct, F.getActiveArpPatternIndex(curAct) + delta);
                F.showNotify(((curAct == 2) and "RHYTHM " or "VAR ") .. tostring(nextIdx + 1));
            elseif col == 14 then
                local okVel, vel = pcall(arp.GetVelocity);
                local curVel = (okVel and type(vel) == "number") and math.floor(vel) or 0;
                local slot = 1;
                for i, v in ipairs(C.PERF_VEL_MODES) do
                    if v == curVel then
                        slot = i;
                        break;
                    end
                end
                local nextSlot = (slot % #C.PERF_VEL_MODES) + 1;
                pcall(arp.SetVelocity, C.PERF_VEL_MODES[nextSlot]);
                F.showNotify("VEL " .. C.PERF_VEL_LABELS[nextSlot]);
            elseif col == 15 then
                F.safeRequestMode(S.shiftHeld and "Arpeggiator" or "Sixteen Level");
            end
        else
            -- 16-Level fixed velocity trigger (Rows 2-3, Cols 8-15)
            local level = (row == 3) and (col - 7) or (col + 1);
            local vel = level / 16.0;
            local lane = F.getCurrentDrumLane() or (S.drumPerfPair * 32);
            if S.perfHeldVelPad ~= nil then
                pcall(mpc.controlSurface.pads.ReleaseVirtual, S.perfHeldVelPad.vp1);
                S.perfHeldVelPad = nil;
            end
            pcall(mpc.controlSurface.pads.PressVirtual, lane + 1, vel);
            S.perfHeldVelPad = { vp1 = lane + 1, col = col, row = row };
            F.showNotify(string.format("%s VEL %d%%", F.getLanePadLabel(lane), math.floor(vel * 100 + 0.5)));
        end
        F.refreshPerfPads();
        S.oledDirty = true;
        return;
    end

    -- Melodic Live Arpeggiator Deck (ARPP): Rows 0-1 controls
    if row > 1 then
        return;
    end
    if row == 0 then
        if col == 0 then
            local okEn, en = pcall(arp.GetEnabled);
            local nextEn = not (okEn and en == true);
            pcall(arp.SetEnabled, nextEn);
            F.showNotify(nextEn and "ARP ON" or "ARP OFF");
        elseif col == 1 then
            local okLat, lat = pcall(arp.GetLatch);
            local nextLat = not (okLat and lat == true);
            pcall(arp.SetLatch, nextLat);
            F.showNotify(nextLat and "LATCH ON" or "LATCH OFF");
        elseif col == 2 then
            local okLM, lm = pcall(arp.GetLatchMode);
            local nextLM = ((okLM and lm == 1) and 0 or 1);
            pcall(arp.SetLatchMode, nextLM);
            F.showNotify((nextLM == 1) and "LATCH ADD" or "LATCH RESET");
        elseif col == 3 then
            F.safeRequestMode("Arpeggiator");
        elseif col <= 7 then
            local act = col - 4;
            pcall(arp.SetAction, act);
            F.showNotify("ARP: " .. C.ARP_ACTION_NAMES[act + 1]);
        else
            local div = C.PERF_RATE_DIVS[col - 7];
            pcall(mpc.sequencer.quantiser.SetTimeDivision, div);
            if S.shiftHeld then
                pcall(arp.SetEnabled, true);
            end
            F.showNotify("ARP " .. div);
        end
    else
        if col <= 3 then
            local oct = col + 1;
            pcall(arp.SetOctaves, oct);
            F.showNotify("ARP OCT " .. tostring(oct));
        elseif col <= 9 then
            local okAct, act = pcall(arp.GetAction);
            local curAct = (okAct and type(act) == "number") and math.floor(act) or 0;
            local idx = F.setActiveArpPatternIndex(curAct, col - 4);
            F.showNotify(((curAct == 1) and "VAR " or "PAT ") .. tostring(idx + 1));
        elseif col == 10 or col == 11 then
            local okAct, act = pcall(arp.GetAction);
            local curAct = (okAct and type(act) == "number") and math.floor(act) or 0;
            local delta = (col == 10) and -1 or 1;
            local idx = F.setActiveArpPatternIndex(curAct, F.getActiveArpPatternIndex(curAct) + delta);
            F.showNotify(((curAct == 1) and "VAR " or "PAT ") .. tostring(idx + 1));
        else
            local slot = col - 11;
            pcall(arp.SetVelocity, C.PERF_VEL_MODES[slot]);
            F.showNotify("VEL " .. C.PERF_VEL_LABELS[slot]);
        end
    end
    F.refreshPerfPads();
    S.oledDirty = true;
end

function F.handlePerfPadRelease(col, row)
    local dirty = false;
    if S.perfHeldVelPad ~= nil and S.perfHeldVelPad.col == col and S.perfHeldVelPad.row == row then
        pcall(mpc.controlSurface.pads.ReleaseVirtual, S.perfHeldVelPad.vp1);
        S.perfHeldVelPad = nil;
        dirty = true;
    end
    if S.perfMomentaryRoll ~= nil and F.isDrumPerfActive() and row == 1 and col == 9 then
        local prev = S.perfMomentaryRoll;
        S.perfMomentaryRoll = nil;
        local arp = mpc.sequencer.arpeggiator;
        pcall(arp.SetAction, prev.prevAction);
        pcall(arp.SetEnabled, prev.prevEnabled);
        dirty = true;
    end
    if dirty then
        F.refreshPerfPads();
        S.oledDirty = true;
    end
end

function F.handlePadPress(note)
    local _, col, row = F.padNoteToCoords(note);
    if S.padMode == C.MODE_CLIP then
        F.handleClipPad(col, row);
    elseif S.padMode == C.MODE_TRACK then
        F.handleTrackPad(col, row);
    elseif S.padMode == C.MODE_STEP then
        F.handleStepPad(col, row);
    elseif S.padMode == C.MODE_SEQ then
        F.handleSeqPadPress(col, row);
    elseif F.isDrumPerfActive() or F.isMelodicArpActive() then
        F.handlePerfPadPress(col, row);
    end
end

function F.handleRowButton(rowIdx)
    if S.padMode == C.MODE_CLIP then
        local ap = akaiFire.clipMatrixAperture;
        local gRow = ap.ToGlobalRow(rowIdx);
        if S.altHeld then
            if F.isPopupOpen() then
                F.showNotify("CLOSE POPUP FIRST");
                return;
            end
            if ap.ActiveMatrix.value == "Master" then
                F.showNotify("NORMAL MATRIX ONLY");
                return;
            end
            mpc.clipMatrix.InsertRowAndCapture(gRow);
            F.showNotify("CAPTURE SCENE");
        elseif S.shiftHeld then
            if ap.ActiveMatrix.value ~= "Master" then
                mpc.clipMatrix.SelectRow(gRow);
            end
        else
            ap.TriggerRow(rowIdx);
        end
    elseif S.padMode == C.MODE_TRACK then
        local originX = F.getActiveTrackOriginX();
        local normalCount = F.getNormalTrackCount();
        if rowIdx == 0 then
            if not F.isPopupOpen() then
                mpc.clipMatrix.StopAllClips();
                F.showNotify("STOP ALL CLIPS");
            end
        elseif rowIdx == 1 then
            for col = 0, C.PAD_COLS - 1 do
                local tIdx = originX + col;
                if tIdx < normalCount then
                    mpc.tracks.normalTracks[tIdx].Mute.value = false;
                end
            end
            F.showNotify("UNMUTE ALL");
        elseif rowIdx == 2 then
            for col = 0, C.PAD_COLS - 1 do
                local tIdx = originX + col;
                if tIdx < normalCount then
                    mpc.tracks.normalTracks[tIdx].Solo.value = false;
                end
            end
            F.showNotify("UNSOLO ALL");
        elseif rowIdx == 3 then
            for col = 0, C.PAD_COLS - 1 do
                local tIdx = originX + col;
                if tIdx < normalCount then
                    mpc.tracks.normalTracks[tIdx].RecArm.value = false;
                end
            end
            F.showNotify("DISARM ALL");
        end
        F.refreshTrackPads();
    elseif S.padMode == C.MODE_STEP then
        if S.shiftHeld then
            local div = C.STEP_TIME_DIVS[rowIdx + 1];
            local ok = pcall(mpc.sequencer.quantiser.SetTimeDivision, div);
            if ok then
                F.showNotify("TC DIV " .. div);
            else
                F.showNotify("TC ERR");
            end
        elseif S.altHeld then
            if rowIdx == 0 then
                F.tapControlButton(mpc.controlSurface.fKey5);
                local lane = F.getCurrentDrumLane();
                if lane ~= nil then
                    S.nativeStepLane = lane;
                    S.nativeStepBank = lane // 16;
                end
                F.showNotify("PAD -");
                F.refreshStepPads();
                F.refreshNavLEDs();
            elseif rowIdx == 1 then
                F.tapControlButton(mpc.controlSurface.fKey6);
                local lane = F.getCurrentDrumLane();
                if lane ~= nil then
                    S.nativeStepLane = lane;
                    S.nativeStepBank = lane // 16;
                end
                F.showNotify("PAD +");
                F.refreshStepPads();
                F.refreshNavLEDs();
            elseif rowIdx == 2 then
                mpc.commandManager.Undo();
                F.showNotify("UNDO");
            elseif rowIdx == 3 then
                mpc.commandManager.Redo();
                F.showNotify("REDO");
            end
        elseif rowIdx == 0 then
            F.stepNativeBank(-1);
            F.refreshNavLEDs();
        elseif rowIdx == 1 then
            F.stepNativeBank(1);
            F.refreshNavLEDs();
        elseif rowIdx == 2 then
            local nextLoop = not mpc.sequencer.Loop.value;
            mpc.sequencer.Loop.value = nextLoop;
            F.showNotify(nextLoop and "LOOP ON" or "LOOP OFF");
        elseif rowIdx == 3 then
            local nextTc = not mpc.sequencer.quantiser.Enabled.value;
            mpc.sequencer.quantiser.Enabled.value = nextTc;
            F.showNotify(nextTc and "TC ON" or "TC OFF");
        end
        F.refreshRowLEDs();
        S.oledDirty = true;
    elseif S.padMode == C.MODE_SEQ then
        local pat = F.getSeqPattern();
        if not F.isChordSeqActive() then
            local grid, isDrum = F.getActiveGridState(pat);
            local laneIdx = F.gridRowToLaneIdx(grid, rowIdx);
            local lane = F.getGridLane(grid, laneIdx);
            local laneLabel = F.getGridLaneLabel(isDrum, laneIdx);
            grid.activeLane = laneIdx;
            if S.shiftHeld then
                lane.steps = {};
                lane.length = 0;
                lane.euclidIdx = 0;
                F.syncGridLaneEvents(pat, laneIdx);
                F.showNotify(laneLabel .. " CLEARED");
            elseif S.altHeld then
                lane.euclidIdx = (lane.euclidIdx % #C.SEQ_EUCLID_HITS) + 1;
                local hits = C.SEQ_EUCLID_HITS[lane.euclidIdx];
                local startS = (lane.length > 0 and lane.length <= C.PAD_COLS) and 1 or (grid.stepPage * C.PAD_COLS + 1);
                local span = (lane.length > 0 and lane.length <= C.PAD_COLS) and lane.length or C.PAD_COLS;
                local mask = F.buildEuclideanMask(span, hits);
                for i = 1, span do
                    if mask[i] then
                        F.getGridStep(lane, startS + i - 1).active = true;
                    else
                        lane.steps[startS + i - 1] = nil;
                    end
                end
                F.syncGridLaneEvents(pat, laneIdx);
                F.showNotify(string.format("%s EUC %d/%d", laneLabel, hits, span));
            else
                F.showNotify("LANE " .. laneLabel);
            end
        else
            local p = pat.poly;
            if rowIdx == 0 then
                p.gatePresetIdx = (p.gatePresetIdx % #C.SEQ_GATE_PRESETS) + 1;
                p.brushGate = C.SEQ_GATE_PRESETS[p.gatePresetIdx];
                F.showNotify(string.format("GATE %d%%", p.brushGate));
            elseif rowIdx == 1 then
                p.strumPresetIdx = (p.strumPresetIdx % #C.SEQ_STRUM_PRESETS) + 1;
                p.brushStrum = C.SEQ_STRUM_PRESETS[p.strumPresetIdx];
                F.showNotify(string.format("STRUM %dT", p.brushStrum));
            elseif rowIdx == 2 then
                if S.shiftHeld then
                    p.steps = {};
                    p.length = 0;
                    F.syncPolyEvents(pat);
                    F.showNotify("POLY CLEARED");
                else
                    local nextLoop = not mpc.sequencer.Loop.value;
                    mpc.sequencer.Loop.value = nextLoop;
                    F.showNotify(nextLoop and "LOOP ON" or "LOOP OFF");
                end
            elseif rowIdx == 3 then
                if S.shiftHeld then
                    F.rotatePolyPattern(pat, 1);
                    F.showNotify("POLY ROT +1");
                else
                    F.mutatePolyPattern(pat);
                end
            end
        end
        F.refreshRowLEDs();
        F.refreshSeqPads();
        S.oledDirty = true;
    elseif F.isDrumPerfActive() then
        S.drumPerfPair = F.clamp(rowIdx, 0, 3);
        mpc.controlSurface.pads.CurrentBank.value = S.drumPerfPair * 2;
        F.applyPadMappings();
        local bankA = C.BANK_NAMES[S.drumPerfPair * 2 + 1] or "A";
        local bankB = C.BANK_NAMES[S.drumPerfPair * 2 + 2] or "B";
        F.showNotify(string.format("BANKS %s+%s", bankA, bankB));
        F.refreshRowLEDs();
        F.refreshNavLEDs();
        F.refreshPerfPads();
        S.oledDirty = true;
    elseif S.padMode == C.MODE_DRUM then
        local targetBank = S.drumBankGroup * 4 + rowIdx;
        mpc.controlSurface.pads.CurrentBank.value = targetBank;
        F.showNotify("PAD BANK " .. C.BANK_NAMES[targetBank + 1]);
        F.refreshRowLEDs();
        F.refreshNavLEDs();
        S.oledDirty = true;
    elseif F.isNoteMode() or F.isMelodicArpActive() then
        if S.shiftHeld then
            local pages = F.getNotePages();
            S.noteBaseOffset = F.clamp(pages[rowIdx + 1], 0, F.getMaxNoteBase());
            F.applyPadMappings();
            F.showNotify(string.format("NOTE P%d %s-%s",
                4 - rowIdx, F.getLanePadLabel(S.noteBaseOffset), F.getLanePadLabel(S.noteBaseOffset + F.getNoteSpan())));
            F.refreshNavLEDs();
            if F.isMelodicArpActive() then
                F.refreshPerfPads();
            else
                F.refreshNotePads();
            end
        else
            local tIdx = F.resolveCurrentNormalTrackIndex();
            if tIdx < 0 then
                F.showNotify("NO NORMAL TRACK");
                return;
            end
            local tr = mpc.tracks.normalTracks[tIdx];
            if rowIdx == 0 then
                if not F.isPopupOpen() then
                    mpc.clipMatrix.StopTrackClips(tIdx);
                    F.showNotify("STOP TRACK CLIPS");
                end
            elseif rowIdx == 1 then
                tr.Mute.value = not tr.Mute.value;
                F.showNotify(tr.Mute.value and "MUTE ON" or "MUTE OFF");
            elseif rowIdx == 2 then
                tr.Solo.value = not tr.Solo.value;
                F.showNotify(tr.Solo.value and "SOLO ON" or "SOLO OFF");
            elseif rowIdx == 3 then
                tr.RecArm.value = not tr.RecArm.value;
                F.showNotify(tr.RecArm.value and "REC ARM ON" or "REC ARM OFF");
            end
        end
        F.refreshRowLEDs();
        S.oledDirty = true;
    end
end

function F.toggleActiveMatrix()
    if S.apertureFollowsTUI then
        F.showNotify("UNFOLLOW TUI FIRST");
        return;
    end
    local ap = akaiFire.clipMatrixAperture;
    local nextMat = (ap.ActiveMatrix.value == "Master") and "Normal" or "Master";
    local curName = mpc.tracks.currentTrack.Name.value or "";
    local normalCount = F.getNormalTrackCount();
    local masterCount = F.getMasterTrackCount();

    if nextMat == "Master" then
        if F.resolveCurrentNormalTrackIndex() >= 0 and curName ~= "" then
            S.lastNormalTrackName = curName;
        end
        ap.ActiveMatrix.value = "Master";
        if F.resolveCurrentMasterTrackIndex(normalCount) < 0 and masterCount > 0 then
            local target = F.findTrackNameInPool(mpc.tracks.masterTracks, masterCount, S.lastMasterTrackName)
                or mpc.tracks.masterTracks[0].Name.value;
            if target ~= nil and target ~= "" then
                mpc.tracks.SetCurrentTrack(target);
                S.pendingRecArmFollow = false;
            end
        end
    else
        if F.resolveCurrentMasterTrackIndex(normalCount) >= 0 and curName ~= "" then
            S.lastMasterTrackName = curName;
        end
        ap.ActiveMatrix.value = "Normal";
        if F.resolveCurrentNormalTrackIndex() < 0 and normalCount > 0 then
            local target = F.findTrackNameInPool(mpc.tracks.normalTracks, normalCount, S.lastNormalTrackName)
                or mpc.tracks.normalTracks[0].Name.value;
            if target ~= nil and target ~= "" then
                mpc.tracks.SetCurrentTrack(target);
                S.pendingRecArmFollow = false;
            end
        end
    end

    F.showNotify("MATRIX: " .. string.upper(nextMat));
    F.refreshNavLEDs();
    F.refreshRowLEDs();
    F.refreshPadGrid();
    S.oledDirty = true;
end

function F.handleModeButton(note)
    -- Toggle Chord/Scale-Degree Sequencer (PSEQ) <-> Piano-Roll Grid (MSEQ) on non-Drum tracks
    if S.shiftHeld and S.altHeld and note == C.NOTE_STEP then
        F.commitHeldSeqStep();
        S.seqPolyChordMode = not S.seqPolyChordMode;
        if S.padMode ~= C.MODE_SEQ then
            F.setPadMode(C.MODE_SEQ);
        else
            F.applyKnobMappings();
            F.refreshRowLEDs();
            F.refreshNavLEDs();
            F.refreshSeqPads();
            F.showNotify(F.isDrumTrack() and "CHORD MODE (NON-DRUM)"
                or (S.seqPolyChordMode and "GRID SEQ: CHORD" or "GRID SEQ: PIANO"));
            S.oledDirty = true;
        end
        return;
    end

    -- Explicit Main Mode jump (does not hijack Grid View on plain DRUM taps)
    if S.shiftHeld and S.altHeld and note == C.NOTE_DRUM then
        F.safeRequestMode("Main Mode");
        return;
    end

    -- MPC X / Live III direct screen jumps
    if S.altHeld then
        if note == C.NOTE_PERFORM then
            F.safeRequestMode("Arrange");
        elseif note == C.NOTE_STEP then
            F.safeRequestMode("Track Mute");
        elseif note == C.NOTE_DRUM then
            F.safeRequestMode("Pad Mute");
        elseif note == C.NOTE_NOTE then
            F.safeRequestMode("Pad Perform");
        end
        return;
    end

    if S.shiftHeld then
        if note == C.NOTE_PERFORM then
            F.toggleActiveMatrix();
        elseif note == C.NOTE_STEP then
            F.safeRequestMode("Grid View");
        elseif note == C.NOTE_DRUM then
            F.safeRequestMode("Pad Mixer");
        elseif note == C.NOTE_NOTE then
            F.safeRequestMode("Track Edit");
        end
        return;
    end

    if note == C.NOTE_PERFORM then
        if S.padMode == C.MODE_CLIP then
            if F.isPopupOpen() or mpc.engineMode.CurrentMode.value ~= "Clip Matrix" then
                F.safeRequestMode("Clip Matrix");
            else
                F.setPadMode(C.MODE_TRACK);
            end
        elseif S.padMode == C.MODE_TRACK then
            F.setPadMode(C.MODE_CLIP);
        else
            F.setPadMode(S.lastPerformMode);
        end
    elseif note == C.NOTE_STEP then
        if S.padMode == C.MODE_STEP then
            F.setPadMode(C.MODE_SEQ);
        elseif S.padMode == C.MODE_SEQ then
            F.setPadMode(C.MODE_STEP);
        else
            F.setPadMode(S.lastStepMode);
        end
    elseif note == C.NOTE_DRUM then
        if S.padMode == C.MODE_DRUM then
            F.setPadMode(C.MODE_PERF);
        elseif S.padMode == C.MODE_PERF then
            F.setPadMode(C.MODE_DRUM);
        else
            F.setPadMode(S.lastDrumMode);
        end
    elseif note == C.NOTE_NOTE then
        if S.padMode == C.MODE_NOTE_4TH then
            F.setPadMode(C.MODE_NOTE_PIANO);
        elseif S.padMode == C.MODE_NOTE_PIANO then
            F.setPadMode(C.MODE_NOTE_4TH);
        else
            F.setPadMode(S.lastNoteMode);
        end
    end
end

function F.handleBankButton()
    if S.shiftHeld then
        S.apertureFollowsTUI = not S.apertureFollowsTUI;
        local ap = akaiFire.clipMatrixAperture;
        if S.apertureFollowsTUI then
            ap.SetFollowsTUIActiveMatrix(true);
            ap.SetFollowsTUI(true);
            F.showNotify("FOLLOW TUI ON");
        else
            ap.SetFollowsTUI(false);
            ap.SetFollowsTUIActiveMatrix(false);
            F.showNotify("FOLLOW TUI OFF");
        end
        F.refreshNavLEDs();
        S.oledDirty = true;
        return;
    end

    if S.altHeld then
        if S.knobMode == C.KNOB_MODE_SMART then
            S.smartPadMixLock = not S.smartPadMixLock;
            F.applyKnobMappings();
            F.showNotify(S.smartPadMixLock and "PAD/LAYER MIX" or "SMART KNOBS");
        elseif S.knobMode == C.KNOB_MODE_MIXER then
            S.mixerBank = (S.mixerBank + 1) % 4;
            local firstT = F.getActiveTrackOriginX() + S.mixerBank * 4 + 1;
            F.applyKnobMappings();
            F.showNotify(string.format("MIXER T%d-%d", firstT, firstT + 3));
        elseif S.knobMode == C.KNOB_MODE_GROOVE then
            S.grooveSubMode = 1 - S.grooveSubMode;
            F.applyKnobMappings();
            F.showNotify((S.grooveSubMode == 1) and "ARP KNOBS" or "GROOVE TC");
        else
            S.qlinkBank = (S.qlinkBank + 1) % 4;
            F.applyKnobMappings();
            F.showNotify(string.format("Q-LINKS %d-%d", S.qlinkBank * 4 + 1, S.qlinkBank * 4 + 4));
        end
        return;
    end

    -- 4-LED hardware mapping: CHANNEL (Smart) -> MIXER (4-Trk) -> USER 1 (Groove/Arp) -> USER 2 (Q-Links)
    S.knobMode = (S.knobMode + 1) % 4;
    F.applyKnobMappings();
    if S.knobMode == C.KNOB_MODE_SMART then
        F.showNotify(S.smartPadMixLock and "PAD/LAYER MIX" or "SMART KNOBS");
    elseif S.knobMode == C.KNOB_MODE_MIXER then
        local firstT = F.getActiveTrackOriginX() + S.mixerBank * 4 + 1;
        F.showNotify(string.format("MIXER T%d-%d", firstT, firstT + 3));
    elseif S.knobMode == C.KNOB_MODE_GROOVE then
        F.showNotify((S.grooveSubMode == 1) and "ARP KNOBS" or "GROOVE TC");
    else
        F.showNotify(string.format("Q-LINKS %d-%d", S.qlinkBank * 4 + 1, S.qlinkBank * 4 + 4));
    end
end

function F.handleTouchKnob(knobIdx)
    S.lastTouchedKnob = knobIdx + 1;
    if S.padMode == C.MODE_SEQ and S.seqHeldStep ~= nil then
        S.activeParamName, S.activeParamValue = F.readSeqStepKnobDisplay(knobIdx);
    elseif S.knobMode ~= C.KNOB_MODE_QLINK then
        S.activeParamName, S.activeParamValue = F.readScriptKnobDisplay(knobIdx);
    else
        local qIdx = S.qlinkBank * 4 + knobIdx;
        if qIdx < mpc.controlSurface.qlinks.GetNumQLinks() then
            local ql = mpc.controlSurface.qlinks[qIdx];
            if ql then
                ql.Touch();
                S.activeParamName = ql.TargetName.value or "";
                S.activeParamValue = ql.ValueString.value or "";
            end
        end
    end
    S.oledDirty = true;
end

function F.handleBrowserButton()
    if S.shiftHeld and S.altHeld then
        F.safeRequestMode("Sample Edit");
    elseif S.altHeld then
        local curMode = mpc.engineMode.CurrentMode.value;
        F.safeRequestMode((curMode == "Track Mixer") and "Pad Mixer" or "Track Mixer");
    elseif S.shiftHeld then
        F.safeRequestMode("Sounds");
    else
        if not F.closeDismissiblePopup() then
            F.showNotify("CLOSE POPUP FIRST");
            return;
        end
        local curMode = mpc.engineMode.CurrentMode.value;
        if curMode == "Browser" then
            mpc.engineMode.RequestModeChange(S.previousScreenMode or "Clip Matrix");
        else
            S.previousScreenMode = (curMode ~= "") and curMode or "Clip Matrix";
            mpc.engineMode.RequestModeChange("Browser");
        end
        F.refreshNavLEDs();
    end
end

function F.handlePluginPresetStep(nextPreset)
    local tType = mpc.tracks.currentTrack.Type.value;
    if tType ~= "Plugin" then
        F.showNotify("NOT PLUGIN TRK");
        return;
    end
    if nextPreset then
        mpc.tracks.currentTrack.NextPluginPreset();
    else
        mpc.tracks.currentTrack.PrevPluginPreset();
    end
    local presetName = mpc.tracks.currentTrack.PluginPresetName.value;
    if presetName and presetName ~= "" then
        F.showNotify(presetName);
    else
        F.showNotify(nextPreset and "NEXT PRESET" or "PREV PRESET");
    end
end

function F.getTuiApertureDims()
    local tAp = mpc.clipMatrixAperture;
    local okW, w = pcall(tAp.GetColumns);
    local okH, h = pcall(tAp.GetRows);
    if not okW or type(w) ~= "number" or w < 1 then
        w = 8;
    end
    if not okH or type(h) ~= "number" or h < 1 then
        h = 8;
    end
    return w, h;
end

function F.syncTuiVerticalToFire()
    local fAp = akaiFire.clipMatrixAperture;
    local tAp = mpc.clipMatrixAperture;
    local fy = fAp.OriginY.value;
    local ty = tAp.OriginY.value;
    local _, tuiH = F.getTuiApertureDims();
    local okR, globalRows = pcall(tAp.GetGlobalRows);
    if not okR or type(globalRows) ~= "number" then
        globalRows = 0;
    end
    local maxTy = math.max(0, globalRows - tuiH);
    local targetTy = ty;
    if tuiH >= C.PAD_ROWS then
        if fy < ty then
            targetTy = fy;
        elseif fy + C.PAD_ROWS > ty + tuiH then
            targetTy = fy + C.PAD_ROWS - tuiH;
        end
    else
        targetTy = fy;
    end
    targetTy = F.clamp(targetTy, 0, maxTy);
    if targetTy ~= ty then
        pcall(tAp.MoveToRow, targetTy);
    end
end

function F.getClipHorizontalBounds()
    local fAp = akaiFire.clipMatrixAperture;
    local tAp = mpc.clipMatrixAperture;
    local tuiW = F.getTuiApertureDims();
    local fx = fAp.OriginX.value;
    local tx = tAp.OriginX.value;
    local okFC, fireGlobalCols = pcall(fAp.GetGlobalColumns);
    local okTC, tuiGlobalCols = pcall(tAp.GetGlobalColumns);
    if not okFC or type(fireGlobalCols) ~= "number" then
        fireGlobalCols = 0;
    end
    if not okTC or type(tuiGlobalCols) ~= "number" then
        tuiGlobalCols = 0;
    end
    local wantCols = fireGlobalCols;
    if fAp.ActiveMatrix.value ~= "Master" then
        -- Include 1 empty column past active tracks for MPC's "+" Add-Track slot
        wantCols = F.getNormalTrackCount() + 1;
    end
    local fireCols = (fireGlobalCols > 0) and math.min(wantCols, fireGlobalCols) or wantCols;
    local tuiCols = (tuiGlobalCols > 0) and math.min(wantCols, tuiGlobalCols) or wantCols;
    local maxFx = math.max(0, fireCols - C.PAD_COLS);
    local maxTuiX = math.max(0, tuiCols - tuiW);
    local span = math.max(0, C.PAD_COLS - tuiW);
    local minTx = F.clamp(fx, 0, maxTuiX);
    local maxTx = (fx >= maxFx) and maxTuiX or F.clamp(fx + span, 0, maxTuiX);
    return tuiW, fx, tx, maxFx, maxTuiX, span, minTx, maxTx;
end

function F.navigateClipHorizontal(dir, bank)
    local fAp = akaiFire.clipMatrixAperture;
    local tAp = mpc.clipMatrixAperture;
    local tuiW, fx, tx, maxFx, maxTuiX, span, minTx, maxTx = F.getClipHorizontalBounds();

    if dir > 0 then
        if tx < maxTx and tAp.CanMoveRight.value then
            local targetTx = F.clamp(bank and maxTx or (tx < minTx and minTx or math.min(maxTx, tx + 1)), 0, maxTuiX);
            if targetTx > tx then
                pcall(tAp.MoveToColumn, targetTx);
                F.showNotify(string.format("SCR T%d-%d", targetTx + 1, targetTx + tuiW));
            end
        elseif fx < maxFx and fAp.CanMoveRight.value then
            local targetFx = math.min(maxFx, fx + (bank and tuiW or 1));
            pcall(fAp.MoveToColumn, targetFx);
            local newFx = fAp.OriginX.value;
            local targetTx = F.clamp(newFx + span, 0, maxTuiX);
            if targetTx ~= tx then
                pcall(tAp.MoveToColumn, targetTx);
            end
        end
    else
        if tx > minTx and tAp.CanMoveLeft.value then
            local targetTx = F.clamp(bank and minTx or (tx > maxTx and maxTx or math.max(minTx, tx - 1)), 0, maxTuiX);
            if targetTx < tx then
                pcall(tAp.MoveToColumn, targetTx);
                F.showNotify(string.format("SCR T%d-%d", targetTx + 1, targetTx + tuiW));
            end
        elseif fx > 0 and fAp.CanMoveLeft.value then
            local targetFx = math.max(0, fx - (bank and tuiW or 1));
            pcall(fAp.MoveToColumn, targetFx);
            local newFx = fAp.OriginX.value;
            local targetTx = F.clamp(newFx, 0, maxTuiX);
            if targetTx ~= tx then
                pcall(tAp.MoveToColumn, targetTx);
            end
        end
    end
end

function F.handleNavButton(note)
    -- Global MPC X / Live III track & plugin preset navigation
    if S.altHeld then
        if note == C.NOTE_GRID_LEFT then
            mpc.tracks.currentTrack.Previous();
            local newIdx = F.resolveCurrentNormalTrackIndex();
            if newIdx >= 0 then
                F.followSingleRecArm(newIdx);
            end
        elseif note == C.NOTE_GRID_RIGHT then
            mpc.tracks.currentTrack.Next();
            local newIdx = F.resolveCurrentNormalTrackIndex();
            if newIdx >= 0 then
                F.followSingleRecArm(newIdx);
            end
        elseif note == C.NOTE_PAT_UP then
            F.handlePluginPresetStep(false);
        elseif note == C.NOTE_PAT_DOWN then
            F.handlePluginPresetStep(true);
        end
        S.oledDirty = true;
        return;
    end

    if S.padMode == C.MODE_STEP then
        if note == C.NOTE_PAT_UP then
            if S.shiftHeld then
                F.tapControlButton(mpc.controlSurface.fKey6);
                local lane = F.getCurrentDrumLane();
                if lane ~= nil then
                    S.nativeStepLane = lane;
                    S.nativeStepBank = lane // 16;
                end
                F.showNotify("PAD +");
            else
                S.nativeStepBank = F.clamp(S.nativeStepBank + 1, 0, 7);
                F.showNotify("DRUM BANK " .. C.BANK_NAMES[S.nativeStepBank + 1]);
            end
        elseif note == C.NOTE_PAT_DOWN then
            if S.shiftHeld then
                F.tapControlButton(mpc.controlSurface.fKey5);
                local lane = F.getCurrentDrumLane();
                if lane ~= nil then
                    S.nativeStepLane = lane;
                    S.nativeStepBank = lane // 16;
                end
                F.showNotify("PAD -");
            else
                S.nativeStepBank = F.clamp(S.nativeStepBank - 1, 0, 7);
                F.showNotify("DRUM BANK " .. C.BANK_NAMES[S.nativeStepBank + 1]);
            end
        elseif note == C.NOTE_GRID_LEFT then
            if S.shiftHeld then
                F.stepNativeBank(-1);
            else
                F.tapControlButton(mpc.controlSurface.fKey2);
                F.showNotify("STEP BAR -");
            end
        elseif note == C.NOTE_GRID_RIGHT then
            if S.shiftHeld then
                F.stepNativeBank(1);
            else
                F.tapControlButton(mpc.controlSurface.fKey3);
                F.showNotify("STEP BAR +");
            end
        end
        F.refreshNavLEDs();
        F.refreshStepPads();
        S.oledDirty = true;
        return;
    end

    if S.padMode == C.MODE_SEQ then
        local pat = F.getSeqPattern();
        if note == C.NOTE_GRID_LEFT or note == C.NOTE_GRID_RIGHT then
            local stepDir = (note == C.NOTE_GRID_RIGHT) and 1 or -1;
            if not F.isChordSeqActive() then
                local grid = F.getActiveGridState(pat);
                if S.shiftHeld then
                    grid.divIdx = F.clamp(grid.divIdx + stepDir, 1, #C.SEQ_DIV_NAMES);
                    for l, ln in pairs(grid.lanes) do
                        local hasActive = (#ln.eventHandles > 0);
                        if not hasActive then
                            for _, st in pairs(ln.steps) do
                                if st ~= nil and st.active then
                                    hasActive = true;
                                    break;
                                end
                            end
                        end
                        if hasActive then
                            F.syncGridLaneEvents(pat, l);
                        end
                    end
                    F.showNotify("SEQ DIV " .. C.SEQ_DIV_NAMES[grid.divIdx]);
                else
                    grid.stepPage = F.clamp(grid.stepPage + stepDir, 0, F.getSeqMaxPages(grid.divIdx) - 1);
                    F.showNotify(string.format("BAR %d (S%d-%d)",
                        grid.stepPage + 1, grid.stepPage * C.PAD_COLS + 1, grid.stepPage * C.PAD_COLS + C.PAD_COLS));
                end
            else
                local p = pat.poly;
                if S.shiftHeld then
                    p.divIdx = F.clamp(p.divIdx + stepDir, 1, #C.SEQ_DIV_NAMES);
                    F.syncPolyEvents(pat);
                    F.showNotify("SEQ DIV " .. C.SEQ_DIV_NAMES[p.divIdx]);
                else
                    p.stepPage = F.clamp(p.stepPage + stepDir, 0, F.getSeqMaxPages(p.divIdx) - 1);
                    F.showNotify(string.format("BAR %d (S%d-%d)",
                        p.stepPage + 1, p.stepPage * C.PAD_COLS + 1, p.stepPage * C.PAD_COLS + C.PAD_COLS));
                end
            end
        elseif note == C.NOTE_PAT_UP or note == C.NOTE_PAT_DOWN then
            if not F.isChordSeqActive() then
                local grid, isDrum = F.getActiveGridState(pat);
                if S.shiftHeld then
                    local dir = (note == C.NOTE_PAT_UP) and 1 or -1;
                    F.rotateGridLane(pat, grid.activeLane, dir);
                    F.showNotify(string.format("%s ROT %+d", F.getGridLaneLabel(isDrum, grid.activeLane), dir));
                else
                    local dir = (note == C.NOTE_PAT_UP) and 1 or -1;
                    F.setGridLanePage(grid, isDrum, grid.lanePage + dir);
                end
            else
                local p = pat.poly;
                local dir = (note == C.NOTE_PAT_UP) and 1 or -1;
                if S.shiftHeld then
                    p.rootPc = (p.rootPc + dir) % 12;
                    F.syncPolyEvents(pat);
                    F.showNotify("ROOT " .. C.NOTE_NAMES[p.rootPc + 1]);
                else
                    p.octave = F.clamp(p.octave + dir, 1, 6);
                    F.showNotify("OCT " .. tostring(p.octave));
                end
            end
        end
        F.refreshRowLEDs();
        F.refreshNavLEDs();
        F.refreshSeqPads();
        S.oledDirty = true;
        return;
    end

    if F.isDrumPerfActive() then
        if note == C.NOTE_PAT_UP then
            if S.drumPerfPair < 3 then
                S.drumPerfPair = S.drumPerfPair + 1;
                mpc.controlSurface.pads.CurrentBank.value = S.drumPerfPair * 2;
                F.applyPadMappings();
                F.showNotify(string.format("BANKS %s+%s",
                    C.BANK_NAMES[S.drumPerfPair * 2 + 1], C.BANK_NAMES[S.drumPerfPair * 2 + 2]));
            end
        elseif note == C.NOTE_PAT_DOWN then
            if S.drumPerfPair > 0 then
                S.drumPerfPair = S.drumPerfPair - 1;
                mpc.controlSurface.pads.CurrentBank.value = S.drumPerfPair * 2;
                F.applyPadMappings();
                F.showNotify(string.format("BANKS %s+%s",
                    C.BANK_NAMES[S.drumPerfPair * 2 + 1], C.BANK_NAMES[S.drumPerfPair * 2 + 2]));
            end
        elseif note == C.NOTE_GRID_LEFT then
            local cur = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
            if cur > 0 then
                mpc.controlSurface.pads.CurrentBank.value = cur - 1;
                local newPair = (cur - 1) // 2;
                if newPair ~= S.drumPerfPair then
                    S.drumPerfPair = newPair;
                    F.applyPadMappings();
                end
                F.showNotify("PAD BANK " .. C.BANK_NAMES[cur]);
            end
        elseif note == C.NOTE_GRID_RIGHT then
            local cur = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
            if cur < 7 then
                mpc.controlSurface.pads.CurrentBank.value = cur + 1;
                local newPair = (cur + 1) // 2;
                if newPair ~= S.drumPerfPair then
                    S.drumPerfPair = newPair;
                    F.applyPadMappings();
                end
                F.showNotify("PAD BANK " .. C.BANK_NAMES[cur + 2]);
            end
        end
        F.refreshRowLEDs();
        F.refreshNavLEDs();
        F.refreshPerfPads();
        S.oledDirty = true;
        return;
    end

    if F.isNoteMode() or F.isMelodicArpActive() then
        if S.shiftHeld and note == C.NOTE_GRID_LEFT then
            mpc.controlSurface.octDown.Press();
            F.showNotify("MPC OCT -");
        elseif S.shiftHeld and note == C.NOTE_GRID_RIGHT then
            mpc.controlSurface.octUp.Press();
            F.showNotify("MPC OCT +");
        else
            local delta = 0;
            if note == C.NOTE_PAT_UP then
                delta = S.shiftHeld and 1 or 12;
            elseif note == C.NOTE_PAT_DOWN then
                delta = S.shiftHeld and -1 or -12;
            elseif note == C.NOTE_GRID_LEFT then
                delta = -12;
            elseif note == C.NOTE_GRID_RIGHT then
                delta = 12;
            end
            if delta ~= 0 then
                local newBase = F.clamp(S.noteBaseOffset + delta, 0, F.getMaxNoteBase());
                if newBase ~= S.noteBaseOffset then
                    S.noteBaseOffset = newBase;
                    F.applyPadMappings();
                end
                F.showNotify(string.format("NOTE %s-%s",
                    F.getLanePadLabel(S.noteBaseOffset), F.getLanePadLabel(S.noteBaseOffset + F.getNoteSpan())));
            end
        end
        F.refreshRowLEDs();
        F.refreshNavLEDs();
        if F.isMelodicArpActive() then
            F.refreshPerfPads();
        else
            F.refreshNotePads();
        end
        S.oledDirty = true;
        return;
    end

    if S.padMode == C.MODE_DRUM then
        if note == C.NOTE_PAT_UP or note == C.NOTE_PAT_DOWN then
            S.drumBankGroup = (S.drumBankGroup == 0) and 1 or 0;
            F.applyPadMappings();
            local firstBank = S.drumBankGroup * 4 + 1;
            F.showNotify(string.format("DRUMS %s-%s", C.BANK_NAMES[firstBank], C.BANK_NAMES[firstBank + 3]));
        elseif note == C.NOTE_GRID_LEFT then
            local cur = mpc.controlSurface.pads.CurrentBank.value;
            if cur > 0 then
                mpc.controlSurface.pads.CurrentBank.value = cur - 1;
                if (cur - 1) < S.drumBankGroup * 4 then
                    S.drumBankGroup = (cur - 1) // 4;
                    F.applyPadMappings();
                end
                F.showNotify("PAD BANK " .. C.BANK_NAMES[cur]);
            end
        elseif note == C.NOTE_GRID_RIGHT then
            local cur = mpc.controlSurface.pads.CurrentBank.value;
            if cur < 7 then
                mpc.controlSurface.pads.CurrentBank.value = cur + 1;
                if (cur + 1) >= (S.drumBankGroup + 1) * 4 then
                    S.drumBankGroup = (cur + 1) // 4;
                    F.applyPadMappings();
                end
                F.showNotify("PAD BANK " .. C.BANK_NAMES[cur + 2]);
            end
        end
        F.refreshRowLEDs();
        F.refreshNavLEDs();
        F.refreshDrumPads();
        S.oledDirty = true;
        return;
    end

    -- Clip Matrix & Track Control navigation
    if S.apertureFollowsTUI then
        local ap = mpc.clipMatrixAperture;
        if note == C.NOTE_GRID_LEFT then
            if S.shiftHeld then
                ap.BankLeft(1);
            else
                ap.MoveLeft(1);
            end
        elseif note == C.NOTE_GRID_RIGHT then
            if S.shiftHeld then
                ap.BankRight(1);
            else
                ap.MoveRight(1);
            end
        elseif note == C.NOTE_PAT_UP then
            if S.shiftHeld then
                ap.BankUp(1);
            else
                ap.MoveUp(1);
            end
        elseif note == C.NOTE_PAT_DOWN then
            if S.shiftHeld then
                ap.BankDown(1);
            else
                ap.MoveDown(1);
            end
        end
    else
        local fAp = akaiFire.clipMatrixAperture;
        if note == C.NOTE_GRID_LEFT then
            F.navigateClipHorizontal(-1, S.shiftHeld);
        elseif note == C.NOTE_GRID_RIGHT then
            F.navigateClipHorizontal(1, S.shiftHeld);
        elseif note == C.NOTE_PAT_UP then
            if S.shiftHeld then
                fAp.BankUp(1);
            else
                fAp.MoveUp(1);
            end
            F.syncTuiVerticalToFire();
        elseif note == C.NOTE_PAT_DOWN then
            if S.shiftHeld then
                fAp.BankDown(1);
            else
                fAp.MoveDown(1);
            end
            F.syncTuiVerticalToFire();
        end
    end
    F.refreshNavLEDs();
    F.refreshPadGrid();
    S.oledDirty = true;
end

function F.handlePlayPress()
    if S.altHeld then
        local nextLoop = not mpc.sequencer.Loop.value;
        mpc.sequencer.Loop.value = nextLoop;
        F.showNotify(nextLoop and "LOOP ON" or "LOOP OFF");
    elseif S.shiftHeld then
        mpc.sequencer.PlayStart();
    else
        mpc.sequencer.TogglePlay();
    end
    F.refreshTransportLEDs();
    S.oledDirty = true;
end

function F.handleRecRelease()
    local arp = mpc.sequencer.arpeggiator;
    if S.shiftHeld and S.altHeld then
        local nextAction = ((arp.GetAction() or 0) + 1) % 4;
        arp.SetAction(nextAction);
        F.showNotify(C.ARP_ACTION_NAMES[nextAction + 1]);
    elseif S.altHeld then
        local enabled = not arp.GetEnabled();
        arp.SetEnabled(enabled);
        local actionName = C.ARP_ACTION_NAMES[(arp.GetAction() or 0) + 1] or "ARP";
        F.showNotify(actionName .. (enabled and " ON" or " OFF"));
    elseif S.shiftHeld then
        if mpc.sequencer.RecordState.value == 0 then
            mpc.sequencer.Record();
        else
            mpc.sequencer.RecordOff();
        end
    else
        -- Overdub-first workflow
        if mpc.sequencer.RecordState.value == 0 and mpc.sequencer.OverdubState.value == 0 then
            mpc.sequencer.Overdub();
        else
            mpc.sequencer.RecordOff();
        end
    end
end

function F.handleStopRelease()
    if S.altHeld then
        mpc.project.AdvanceGlobalAutomationFilterType();
        F.showNotify("AUTO " .. string.upper(tostring(mpc.project.GlobalAutomationFilterType.value)));
    elseif S.shiftHeld then
        if not F.isPopupOpen() then
            mpc.clipMatrix.StopAllClips();
            F.showNotify("STOP ALL CLIPS");
        end
    else
        if mpc.sequencer.Playing.value then
            mpc.sequencer.Stop();
        else
            mpc.sequencer.JumpToBeginning();
        end
    end
end

function F.handlePatternRelease()
    if S.patternComboUsed then
        return;
    end
    if S.shiftHeld and S.altHeld then
        local enabled = not mpc.sequencer.quantiser.Enabled.value;
        mpc.sequencer.quantiser.Enabled.value = enabled;
        F.showNotify(enabled and "TC ON" or "TC OFF");
    elseif S.altHeld then
        mpc.commandManager.Redo();
        F.showNotify("REDO");
    elseif S.shiftHeld then
        mpc.commandManager.Undo();
        F.showNotify("UNDO");
    else
        local metro = not mpc.sequencer.MetronomeEnabled.value;
        mpc.sequencer.MetronomeEnabled.value = metro;
        F.showNotify(metro and "METRO ON" or "METRO OFF");
    end
    F.refreshTransportLEDs();
    S.oledDirty = true;
end

function F.stepTrackByDelta(delta)
    if delta == 0 then
        return;
    end
    local normalCount = F.getNormalTrackCount();
    local masterCount = F.getMasterTrackCount();
    local totalCount = normalCount + masterCount;
    local curAllIdx = F.resolveCurrentNormalTrackIndex();
    if curAllIdx < 0 then
        local curMasterIdx = F.resolveCurrentMasterTrackIndex(normalCount);
        if curMasterIdx >= 0 then
            curAllIdx = normalCount + curMasterIdx;
        end
    end
    if curAllIdx >= 0 and totalCount > 0 then
        local targetAllIdx = F.clamp(curAllIdx + delta, 0, totalCount - 1);
        if targetAllIdx ~= curAllIdx then
            if targetAllIdx < normalCount then
                mpc.tracks.SetCurrentTrack(mpc.tracks.normalTracks[targetAllIdx].Name.value);
                S.pendingRecArmFollow = true;
            else
                mpc.tracks.SetCurrentTrack(mpc.tracks.masterTracks[targetAllIdx - normalCount].Name.value);
                S.pendingRecArmFollow = false;
            end
        end
        return;
    end
    if delta > 0 then
        for _ = 1, delta do
            mpc.tracks.currentTrack.Next();
        end
    else
        for _ = 1, -delta do
            mpc.tracks.currentTrack.Previous();
        end
    end
    S.pendingRecArmFollow = (F.resolveCurrentNormalTrackIndex() >= 0);
end

function F.flushPendingTrackScroll()
    if S.pendingTrackDelta ~= 0 then
        local d = S.pendingTrackDelta;
        S.pendingTrackDelta = 0;
        F.stepTrackByDelta(d);
        S.oledDirty = true;
    elseif S.pendingRecArmFollow and F.elapsedMs(S.lastTrackScrollTime) >= C.REC_ARM_FOLLOW_DELAY_MS then
        S.pendingRecArmFollow = false;
        local newIdx = F.resolveCurrentNormalTrackIndex();
        if newIdx >= 0 then
            F.followSingleRecArm(newIdx);
        end
    end
end

function F.handleSelectEncoder(rawValue)
    local delta = F.decodeRelativeCC(rawValue);
    if delta == 0 then
        return;
    end

    if S.patternHeld then
        S.patternComboUsed = true;
        local step = S.shiftHeld and 0.1 or 1.0;
        local bpm = F.clamp(mpc.sequencer.GetBPM() + delta * step, C.BPM_MIN, C.BPM_MAX);
        mpc.sequencer.SetBPM(bpm);
        F.showNotify(string.format("BPM %.1f", bpm));
        return;
    end

    if S.altHeld or F.isPopupOpen() or mpc.engineMode.CurrentMode.value == "Browser" then
        mpc.controlSurface.dataDial.Twist(delta);
        S.oledDirty = true;
        return;
    end

    if not S.shiftHeld then
        -- Global fast-coalesced track select across all modes
        local now = akaiFire.timer.Now();
        if S.pendingTrackDelta == 0
            and (S.lastTrackScrollTime == 0 or F.elapsedMs(S.lastTrackScrollTime) >= C.TRACK_SCROLL_COALESCE_MS) then
            S.lastTrackScrollTime = now;
            F.stepTrackByDelta(delta);
        else
            S.pendingTrackDelta = S.pendingTrackDelta + delta;
            S.lastTrackScrollTime = now;
            return;
        end
        S.oledDirty = true;
        return;
    end

    if S.padMode == C.MODE_CLIP or S.padMode == C.MODE_TRACK then
        local ap = F.getActiveAperture();
        if delta > 0 then
            ap.MoveDown(delta);
        else
            ap.MoveUp(-delta);
        end
        if not S.apertureFollowsTUI then
            F.syncTuiVerticalToFire();
        end
        F.refreshNavLEDs();
        F.refreshPadGrid();
    elseif S.padMode == C.MODE_STEP then
        F.stepNativeBank(delta);
        F.refreshNavLEDs();
        F.refreshStepPads();
    elseif S.padMode == C.MODE_SEQ then
        local pat = F.getSeqPattern();
        if not F.isChordSeqActive() then
            local grid, isDrum = F.getActiveGridState(pat);
            local lane = F.getGridLane(grid, grid.activeLane);
            lane.length = F.clamp(lane.length + delta, 0, C.SEQ_MAX_STEPS);
            F.syncGridLaneEvents(pat, grid.activeLane);
            F.showNotify(string.format("%s LEN %s",
                F.getGridLaneLabel(isDrum, grid.activeLane), (lane.length > 0) and tostring(lane.length) or "AUTO"));
        else
            local p = pat.poly;
            p.rootPc = (p.rootPc + delta) % 12;
            F.syncPolyEvents(pat);
            F.showNotify("ROOT " .. C.NOTE_NAMES[p.rootPc + 1]);
        end
        F.refreshRowLEDs();
        F.refreshNavLEDs();
        F.refreshSeqPads();
    elseif F.isDrumPerfActive() then
        local nextPair = F.clamp(S.drumPerfPair + delta, 0, 3);
        if nextPair ~= S.drumPerfPair then
            S.drumPerfPair = nextPair;
            mpc.controlSurface.pads.CurrentBank.value = nextPair * 2;
            F.applyPadMappings();
        end
        F.showNotify(string.format("BANKS %s+%s",
            C.BANK_NAMES[S.drumPerfPair * 2 + 1], C.BANK_NAMES[S.drumPerfPair * 2 + 2]));
        F.refreshRowLEDs();
        F.refreshNavLEDs();
        F.refreshPerfPads();
    elseif S.padMode == C.MODE_DRUM then
        S.drumBankGroup = (S.drumBankGroup == 0) and 1 or 0;
        F.applyPadMappings();
        local firstBank = S.drumBankGroup * 4 + 1;
        F.showNotify(string.format("DRUMS %s-%s", C.BANK_NAMES[firstBank], C.BANK_NAMES[firstBank + 3]));
        F.refreshRowLEDs();
        F.refreshNavLEDs();
        F.refreshDrumPads();
    elseif F.isNoteMode() or F.isMelodicArpActive() then
        local newBase = F.clamp(S.noteBaseOffset + delta, 0, F.getMaxNoteBase());
        if newBase ~= S.noteBaseOffset then
            S.noteBaseOffset = newBase;
            F.applyPadMappings();
        end
        F.showNotify(string.format("NOTE %s-%s",
            F.getLanePadLabel(S.noteBaseOffset), F.getLanePadLabel(S.noteBaseOffset + F.getNoteSpan())));
        F.refreshNavLEDs();
        F.refreshRowLEDs();
        if F.isMelodicArpActive() then
            F.refreshPerfPads();
        else
            F.refreshNotePads();
        end
    end
    S.oledDirty = true;
end

function F.handleSelectPress()
    if S.shiftHeld then
        mpc.controlSurface.tapTempo.Press();
        F.showNotify("TAP TEMPO");
    elseif S.altHeld then
        F.safeRequestMode("Clip Matrix");
    else
        mpc.controlSurface.dataDial.Press();
    end
end

-- Lightweight property diff-polling (replaces C++ :listen hooks for reload stability)

function F.pollStateChanges()
    local c = S.pollCache;
    local playing = mpc.sequencer.Playing.value;
    local recState = mpc.sequencer.RecordState.value;
    local overdubState = mpc.sequencer.OverdubState.value;
    local loop = mpc.sequencer.Loop.value;
    local metro = mpc.sequencer.MetronomeEnabled.value;
    local tc = mpc.sequencer.quantiser.Enabled.value;
    if c.playing ~= playing or c.recState ~= recState or c.overdubState ~= overdubState
        or c.loop ~= loop or c.metro ~= metro or c.tc ~= tc then
        c.playing = playing;
        c.recState = recState;
        c.overdubState = overdubState;
        c.loop = loop;
        c.metro = metro;
        c.tc = tc;
        F.refreshTransportLEDs();
        F.refreshRowLEDs();
        S.oledDirty = true;
    end

    local bpm = mpc.project.BPM.value;
    local autoMode = mpc.project.GlobalAutomationFilterType.value;
    if c.bpm ~= bpm or c.autoMode ~= autoMode then
        c.bpm = bpm;
        c.autoMode = autoMode;
        S.oledDirty = true;
    end

    local trkCount = mpc.tracks.Count.value;
    local normCount = mpc.tracks.normalTracks.Count.value;
    local curName = mpc.tracks.currentTrack.Name.value;
    local curIdx = mpc.tracks.currentTrack.Index.value;
    local curType = mpc.tracks.currentTrack.Type.value;
    local presetName = mpc.tracks.currentTrack.PluginPresetName.value;
    if c.trkCount ~= trkCount or c.normCount ~= normCount
        or c.curName ~= curName or c.curIdx ~= curIdx or c.curType ~= curType or c.presetName ~= presetName then
        local crossedDrumBoundary = (c.curType ~= nil) and ((c.curType == "Drum") ~= (curType == "Drum"));
        c.trkCount = trkCount;
        c.normCount = normCount;
        c.curName = curName;
        c.curIdx = curIdx;
        c.curType = curType;
        c.presetName = presetName;
        if S.seqHeldStep ~= nil then
            S.seqHeldStep = nil;
            F.applyKnobMappings();
        end
        if crossedDrumBoundary and (S.padMode == C.MODE_PERF or F.isNoteMode()) then
            F.releasePerfHeldState();
            if F.isDrumPerfActive() then
                S.drumPerfPair = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7) // 2;
            elseif F.isNoteMode() or F.isMelodicArpActive() then
                S.noteBaseOffset = F.clamp(S.noteBaseOffset, 0, F.getMaxNoteBase());
            end
            F.applyPadMappings();
            F.applyKnobMappings();
            F.refreshRowLEDs();
            F.refreshNavLEDs();
            F.refreshPadGrid();
        elseif S.padMode == C.MODE_SEQ then
            if S.cbLib ~= nil then
                F.requestClipBridgeSync();
            end
            F.refreshRowLEDs();
            F.refreshNavLEDs();
            F.refreshSeqPads();
        elseif S.padMode == C.MODE_STEP and S.laneSelectStage == 0 then
            local lane = F.getCurrentDrumLane();
            if lane ~= nil then
                S.nativeStepLane = lane;
                S.nativeStepBank = lane // 16;
            end
        elseif F.isNoteMode() or F.isMelodicArpActive() then
            F.refreshRowLEDs();
        end
        if S.knobMode ~= C.KNOB_MODE_QLINK then
            S.activeParamName, S.activeParamValue = F.readScriptKnobDisplay(S.lastTouchedKnob - 1);
        end
        S.oledDirty = true;
    end

    local padBank = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
    if c.padBank ~= padBank then
        c.padBank = padBank;
        if F.isDrumPerfActive() then
            local newPair = padBank // 2;
            if newPair ~= S.drumPerfPair then
                S.drumPerfPair = newPair;
                F.applyPadMappings();
            end
            F.refreshRowLEDs();
            F.refreshNavLEDs();
            F.refreshPerfPads();
            S.oledDirty = true;
        elseif S.padMode == C.MODE_DRUM then
            F.refreshRowLEDs();
            F.refreshNavLEDs();
            S.oledDirty = true;
        end
    end

    local engMode = mpc.engineMode.CurrentMode.value;
    if c.engMode ~= engMode then
        c.engMode = engMode;
        F.refreshNavLEDs();
        S.oledDirty = true;
    end

    local ap = akaiFire.clipMatrixAperture;
    local ox = ap.OriginX.value;
    local oy = ap.OriginY.value;
    local cL = ap.CanMoveLeft.value;
    local cR = ap.CanMoveRight.value;
    local cU = ap.CanMoveUp.value;
    local cD = ap.CanMoveDown.value;
    local mat = ap.ActiveMatrix.value;
    local tuiOx = c.tuiOx;
    local tuiOy = c.tuiOy;
    local tuiCL = c.tuiCL;
    local tuiCR = c.tuiCR;
    if not F.isPopupOpen() and (S.padMode == C.MODE_CLIP or S.padMode == C.MODE_TRACK) then
        local tAp = mpc.clipMatrixAperture;
        tuiOx = tAp.OriginX.value;
        tuiOy = tAp.OriginY.value;
        tuiCL = tAp.CanMoveLeft.value;
        tuiCR = tAp.CanMoveRight.value;
    end
    if c.ox ~= ox or c.oy ~= oy or c.cL ~= cL or c.cR ~= cR or c.cU ~= cU or c.cD ~= cD or c.mat ~= mat
        or c.tuiOx ~= tuiOx or c.tuiOy ~= tuiOy or c.tuiCL ~= tuiCL or c.tuiCR ~= tuiCR then
        c.ox = ox;
        c.oy = oy;
        c.cL = cL;
        c.cR = cR;
        c.cU = cU;
        c.cD = cD;
        c.mat = mat;
        c.tuiOx = tuiOx;
        c.tuiOy = tuiOy;
        c.tuiCL = tuiCL;
        c.tuiCR = tuiCR;
        F.refreshNavLEDs();
        F.refreshRowLEDs();
        S.oledDirty = true;
    end

    if S.knobMode == C.KNOB_MODE_QLINK and S.seqHeldStep == nil then
        local qIdx = S.qlinkBank * 4 + (S.lastTouchedKnob - 1);
        if qIdx < S.cachedNumQLinks then
            local ql = mpc.controlSurface.qlinks[qIdx];
            if ql then
                local qName = ql.TargetName.value or "";
                local qVal = ql.ValueString.value or "";
                if qName ~= S.activeParamName or qVal ~= S.activeParamValue then
                    S.activeParamName = qName;
                    S.activeParamValue = qVal;
                    S.oledDirty = true;
                end
            end
        end
    end
end

--------------------------- REQUIRED FUNCTIONS -------------------------
---------------------------- Called from MPC ---------------------------

function akaiFire.HandleMIDINoteOn(channel, note, velocity)
    if channel ~= midiChannel then
        return;
    end

    if F.isPreferencesOpen() then
        return;
    end

    if note == C.NOTE_SHIFT then
        S.shiftHeld = true;
        if S.knobMode == C.KNOB_MODE_QLINK then
            akaiFire.mappings.controlSurface.qlinks.SetQLinkFineAdjust(true);
        end
        F.refreshTransportLEDs();
        F.refreshNavLEDs();
        F.refreshRowLEDs();
        S.oledDirty = true;
        return;
    elseif note == C.NOTE_ALT then
        S.altHeld = true;
        if S.knobMode ~= C.KNOB_MODE_QLINK and S.seqHeldStep == nil then
            S.activeParamName, S.activeParamValue = F.readScriptKnobDisplay(S.lastTouchedKnob - 1);
        end
        F.refreshTransportLEDs();
        F.refreshNavLEDs();
        S.oledDirty = true;
        return;
    elseif note == C.NOTE_PATTERN then
        S.patternHeld = true;
        S.patternComboUsed = false;
        return;
    elseif note == C.NOTE_REC then
        if S.patternHeld then
            S.patternComboUsed = true;
            S.clipQueuedWhileRec = true;
            mpc.controlSurface.shift.Hold();
            mpc.controlSurface.record.Press();
            mpc.controlSurface.record.Release();
            mpc.controlSurface.shift.Release();
            F.showNotify("RETRO REC");
            F.refreshTransportLEDs();
            S.oledDirty = true;
            return;
        end
        S.recHeld = true;
        S.clipQueuedWhileRec = false;
        F.refreshTransportLEDs();
        return;
    elseif note == C.NOTE_STOP then
        S.stopHeld = true;
        S.trackStoppedWhileStop = false;
        F.refreshTransportLEDs();
        return;
    end

    if note >= C.FIRST_PAD_NOTE and note < C.FIRST_PAD_NOTE + C.NUM_PADS then
        F.handlePadPress(note);
        return;
    end

    local touchIdx = S.touchIndexForNote[note];
    if touchIdx ~= nil then
        F.handleTouchKnob(touchIdx);
        return;
    end

    local rowIdx = S.rowIndexForNote[note];
    if rowIdx ~= nil then
        F.handleRowButton(rowIdx);
        return;
    end

    if note == C.NOTE_PERFORM or note == C.NOTE_STEP or note == C.NOTE_DRUM or note == C.NOTE_NOTE then
        F.handleModeButton(note);
        return;
    end

    if note == C.NOTE_PLAY then
        F.handlePlayPress();
    elseif note == C.NOTE_BANK then
        F.handleBankButton();
    elseif note == C.NOTE_BROWSER then
        F.handleBrowserButton();
    elseif note == C.NOTE_PAT_UP or note == C.NOTE_PAT_DOWN or note == C.NOTE_GRID_LEFT or note == C.NOTE_GRID_RIGHT then
        F.handleNavButton(note);
    elseif note == C.NOTE_SELECT_PRESS then
        F.handleSelectPress();
    end
end

function akaiFire.HandleMIDINoteOff(channel, note, velocity)
    if channel ~= midiChannel then
        return;
    end

    if note >= C.FIRST_PAD_NOTE and note < C.FIRST_PAD_NOTE + C.NUM_PADS then
        local _, col, row = F.padNoteToCoords(note);
        if S.padMode == C.MODE_SEQ then
            F.handleSeqPadRelease(col, row);
        elseif F.isDrumPerfActive() or F.isMelodicArpActive() then
            F.handlePerfPadRelease(col, row);
        end
        return;
    end

    if note == C.NOTE_SHIFT then
        S.shiftHeld = false;
        if S.knobMode == C.KNOB_MODE_QLINK then
            akaiFire.mappings.controlSurface.qlinks.SetQLinkFineAdjust(false);
        end
        F.refreshTransportLEDs();
        F.refreshNavLEDs();
        F.refreshRowLEDs();
        S.oledDirty = true;
    elseif note == C.NOTE_ALT then
        S.altHeld = false;
        if S.knobMode ~= C.KNOB_MODE_QLINK and S.seqHeldStep == nil then
            S.activeParamName, S.activeParamValue = F.readScriptKnobDisplay(S.lastTouchedKnob - 1);
        end
        F.refreshTransportLEDs();
        F.refreshNavLEDs();
        S.oledDirty = true;
    elseif note == C.NOTE_PATTERN then
        F.handlePatternRelease();
        S.patternHeld = false;
        S.patternComboUsed = false;
    elseif note == C.NOTE_REC then
        if not S.clipQueuedWhileRec then
            F.handleRecRelease();
        end
        S.recHeld = false;
        S.clipQueuedWhileRec = false;
        F.refreshTransportLEDs();
        S.oledDirty = true;
    elseif note == C.NOTE_STOP then
        if not S.trackStoppedWhileStop then
            F.handleStopRelease();
        end
        S.stopHeld = false;
        S.trackStoppedWhileStop = false;
        F.refreshTransportLEDs();
        S.oledDirty = true;
    end
end

function akaiFire.HandleMIDICC(channel, cc, value)
    if channel ~= midiChannel then
        return;
    end

    if F.isPreferencesOpen() then
        return;
    end

    if cc == C.CC_SELECT then
        F.handleSelectEncoder(value);
        return;
    end

    if S.padMode == C.MODE_SEQ and S.seqHeldStep ~= nil then
        local knobIdx = S.knobIndexForCC[cc];
        if knobIdx ~= nil then
            F.handleSeqStepKnob(knobIdx, value);
        end
        return;
    end

    if S.knobMode ~= C.KNOB_MODE_QLINK then
        local knobIdx = S.knobIndexForCC[cc];
        if knobIdx ~= nil then
            F.handleScriptKnob(knobIdx, value);
        end
    end
end

function akaiFire.HandleMIDISysex(sysexChars)
end

function akaiFire.HandleTimer()
    if S.readyToastPending and not F.isPopupOpen() then
        S.readyToastPending = false;
        pcall(mpc.ui.ShowTUIFeedback, "Akai Fire: " .. C.STARTUP_BANNER);
    end

    if S.allowApertureOverlay and not S.apertureShown and not F.isPopupOpen() then
        akaiFire.clipMatrixAperture.Show();
        S.apertureShown = true;
    end

    F.advanceLaneSelectMachine();
    F.advanceAddTrackFallback();
    F.pollMpcPadsForStepCapture();
    F.pollExternalMidiForStepCapture();
    F.flushPendingTrackScroll();
    F.pollStateChanges();
    F.pollClipBridge();

    if F.elapsedMs(S.lastBlinkTime) >= C.BLINK_PERIOD_MS then
        S.blinkState = not S.blinkState;
        S.lastBlinkTime = akaiFire.timer.Now();
        if S.padMode == C.MODE_STEP and S.laneSelectStage == 0 then
            local lane = F.getCurrentDrumLane();
            if lane ~= nil and lane ~= S.nativeStepLane then
                S.nativeStepLane = lane;
                S.oledDirty = true;
            end
        end
        F.refreshTransportLEDs();
        F.refreshRowLEDs();
    end

    F.refreshPadGrid();
    F.flushPads(false);
    F.flushOled();
end

function akaiFire.OnLoad()
    if S.isLoaded then
        return;
    end

    F.resetState();
    S.isLoaded = true;

    local now = akaiFire.timer.Now();
    S.lastBlinkTime = now;
    S.lastOledSendTime = now;
    S.notifyStartTime = now;
    S.seqRng = (now & 0x7FFFFFFF) + 1;

    -- Configure device-specific 16x4 clip matrix aperture
    local ap = akaiFire.clipMatrixAperture;
    ap.SetColumns(C.PAD_COLS);
    ap.SetRows(C.PAD_ROWS);
    ap.SetFollowsTUI(false);
    ap.SetFollowsTUIActiveMatrix(false);
    ap.ActiveMatrix.value = "Normal";
    ap.SetLabel("Akai Fire");
    S.allowApertureOverlay = C.ENABLE_APERTURE_OVERLAY;
    S.apertureShown = false;

    -- Static script mappings: buttons, capacitive touches, select encoder
    for _, note in ipairs(C.BUTTON_NOTES) do
        akaiFire.mappings.script.AddNoteToScript(midiChannel, note);
    end
    akaiFire.mappings.script.AddCCToScript(midiChannel, C.CC_SELECT);

    -- Mode-dependent pad and knob mappings
    F.applyPadMappings();
    F.applyKnobMappings();

    -- Seed diff-poll cache (zero C++ :listen bindings for hot-reload stability)
    F.pollStateChanges();

    -- Optional native Clip Bridge helper (also gates safe Load #1 aperture overlay)
    F.initClipBridge();

    if S.allowApertureOverlay and not F.isPopupOpen() then
        ap.Show();
        S.apertureShown = true;
    end

    -- Initial hardware sync (Ready TUI toast is deferred until no popup owns the UI)
    S.notifyText = C.STARTUP_BANNER;
    S.notifyStartTime = now;
    S.readyToastPending = true;
    S.oledDirty = true;
    F.refreshAllLEDs();
    F.flushPads(true);
    F.flushOled();

    akaiFire.timer.Start(C.TIMER_INTERVAL_MS);
end

function akaiFire.OnUnload()
    if not S.isLoaded then
        return;
    end

    pcall(function() akaiFire.timer.Stop(); end);
    if S.cbLib ~= nil and S.cbLib.stop ~= nil then
        pcall(S.cbLib.stop);
        S.cbLib = nil;
    end
    if S.laneSelectStage >= 10 and F.isStepPadSelActive() then
        pcall(F.tapControlButton, mpc.controlSurface.fKey4);
    end
    pcall(F.restoreLaneSelectRec);
    pcall(F.releasePerfHeldState);
    S.laneSelectStage = 0;
    S.seqHeldStep = nil;
    pcall(F.clearKnobMappings);
    pcall(F.clearPadMappings);

    for _, note in ipairs(C.BUTTON_NOTES) do
        pcall(akaiFire.mappings.script.RemoveNoteToScript, midiChannel, note);
    end
    pcall(akaiFire.mappings.script.RemoveCCToScript, midiChannel, C.CC_SELECT);
    pcall(function() akaiFire.ResetControls(); end);

    if S.apertureShown then
        pcall(function() akaiFire.clipMatrixAperture.Hide(); end);
        S.apertureShown = false;
    end

    S.readyToastPending = false;
    S.allowApertureOverlay = false;
    S.pendingTrackDelta = 0;
    S.lastTrackScrollTime = 0;
    S.pendingRecArmFollow = false;
    S.addTrackPending = false;
    S.addTrackReqTime = 0;
    S.isLoaded = false;
end
