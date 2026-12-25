-----------------------------------------------------------------------------------------------
-- akaiFire.lua
--
-- Akai Force + MPC Live III / MPC X companion script for the Akai Fire on MPC Live (3.11.0+).
-- Scripting interface version: 1.0
--
-- Pad Grid Modes (4 Mode buttons):
--   PERFORM (toggle) : Clip Matrix Launch (Orange) <-> Track Control Strip (Red)
--   STEP             : Native MPC 16-Step Sequencer (A01-A16 direct, lane & track strips)
--   DRUM             : 64-Pad MPC Virtual Pads (4x4 banks A-D or E-H, direct low-latency)
--   NOTE (toggle)    : Isomorphic 4ths (Orange) <-> 2-Octave Stacked Piano (Red)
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
C.BANK_LED_QLINK = { 0x11, 0x12, 0x14, 0x18 }; -- Channel, Mixer, User 1, User 2
C.BANK_LED_TRACK_MIX = 0x13;                   -- Channel + Mixer
C.BANK_LED_PAD_MIX = 0x1C;                     -- User 1 + User 2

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
C.MODE_STEP = "step";              -- Native MPC 16-Step Sequencer (STEP)
C.MODE_DRUM = "drum";              -- 64-Pad MPC Virtual Pads (DRUM)
C.MODE_NOTE_4TH = "note_4th";      -- Isomorphic 4ths Grid (NOTE primary)
C.MODE_NOTE_PIANO = "note_piano";  -- 2-Octave Stacked Piano Grid (NOTE toggle)

-- Knob Modes (BANK cycles Q-Links; ALT+BANK cycles knob modes)
C.KNOB_MODE_QLINK = 0;             -- Q-Links 1-16 (4 banks of 4)
C.KNOB_MODE_TRACK_MIX = 1;         -- Selected track Vol / Pan / Send 1-2 (ALT: 3-4)
C.KNOB_MODE_PAD_MIX = 2;           -- Current instrument Vol / Pan + track Vol / Pan

-- Note Mode Page Presets (SOLO 1 = highest, SOLO 4 = lowest)
C.NOTE_4TH_PAGES = { 84, 48, 24, 0 };
C.NOTE_PIANO_PAGES = { 72, 48, 24, 0 };

-- Piano layout key offsets across 16 columns (-1 = gap with no black key)
C.PIANO_WHITE_OFFSETS = { 0, 2, 4, 5, 7, 9, 11, 12, 14, 16, 17, 19, 21, 23, 24, 26 };
C.PIANO_BLACK_OFFSETS = { -1, 1, 3, -1, 6, 8, 10, -1, 13, 15, -1, 18, 20, 22, -1, 25 };

-- Step & Arp presets
C.STEP_TIME_DIVS = { "1/8", "1/16", "1/16T", "1/32" };
C.ARP_ACTION_NAMES = { "ARP", "NOTE RPT", "RHYTHM", "PATTERN" };

-- Shared lookup tables
C.SHARP_SEMITONES = { [1] = true, [3] = true, [6] = true, [8] = true, [10] = true };
C.BANK_NAMES = { "A", "B", "C", "D", "E", "F", "G", "H" };

-- Timing & Feature Flags
C.ENABLE_APERTURE_OVERLAY = true;
C.TIMER_INTERVAL_MS = 50;
C.BLINK_PERIOD_MS = 250;
C.LANE_SELECT_DELAY_MS = 50;
C.LANE_SELECT_TIMEOUT_MS = 500;
C.OLED_NOTIFY_MS = 1500;
C.OLED_KEEPALIVE_MS = 3000;
C.MAX_OLED_STRIPES_PER_TICK = 2;
C.OLED_STRIPE_SIZE = 147;
C.OLED_NUM_STRIPES = 8;
C.OLED_WIDTH = 128;
C.OLED_HEIGHT = 64;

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
S.lastNoteMode = C.MODE_NOTE_4TH;
S.noteBaseOffset = 0;              -- 0-based starting virtual pad in NOTE modes (0 = A01)
S.padMappingKind = "none";         -- none | script | virtual | hybrid
S.knobMode = C.KNOB_MODE_QLINK;    -- 0 = Q-Link, 1 = Track Mix, 2 = Pad/Layer Mix
S.qlinkBank = 0;                   -- 0..3 (Q-Links 1-4 .. 13-16)
S.drumBankGroup = 0;               -- 0 = A-D (vp 0..63), 1 = E-H (vp 64..127)
S.apertureFollowsTUI = false;
S.apertureShown = false;
S.previousScreenMode = "Clip Matrix";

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

function F.getCurrentDrumLane()
    if mpc.tracks.currentTrack.Type.value ~= "Drum" then
        return nil;
    end
    return F.clamp(mpc.tracks.currentTrack.currentInstrument.Index.value or 0, 0, 127);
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

function F.resolveCurrentNormalTrackIndex()
    local count = mpc.tracks.normalTracks.Count.value;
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

function F.getNoteSpan()
    if S.padMode == C.MODE_NOTE_PIANO then
        return 50;
    end
    -- 4ths grid: 3 rows * +5 + 15 columns = 30 semitones
    return (C.PAD_ROWS - 1) * 5 + (C.PAD_COLS - 1);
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
    S.selectTurnedWhilePattern = false;
    S.recHeld = false;
    S.clipQueuedWhileRec = false;
    S.stopHeld = false;
    S.trackStoppedWhileStop = false;

    S.padMode = C.MODE_CLIP;
    S.lastPerformMode = C.MODE_CLIP;
    S.lastNoteMode = C.MODE_NOTE_4TH;
    S.noteBaseOffset = 0;
    S.padMappingKind = "none";
    S.knobMode = C.KNOB_MODE_QLINK;
    S.qlinkBank = 0;
    S.drumBankGroup = 0;
    S.apertureFollowsTUI = false;
    S.apertureShown = false;
    S.previousScreenMode = "Clip Matrix";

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
    S.savedStepPageBank = 0;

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
    elseif S.padMode == C.MODE_DRUM then
        return "DRUM";
    elseif S.padMode == C.MODE_NOTE_PIANO then
        return "PIANO";
    end
    return "NT4TH";
end

function F.getKnobModeLabel()
    if S.knobMode == C.KNOB_MODE_TRACK_MIX then
        return S.altHeld and "MIX S3/4" or "TRK MIX";
    elseif S.knobMode == C.KNOB_MODE_PAD_MIX then
        return "PAD MIX";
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

-- Knob modes: Q-Links (0), Track Mix (1), Pad / Instrument Mix (2)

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
    if S.knobMode == C.KNOB_MODE_PAD_MIX then
        return F.readPadMixDisplay(knobIdx);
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

    if S.knobMode == C.KNOB_MODE_PAD_MIX then
        F.handlePadMixKnob(knobIdx, step);
    else
        F.handleTrackMixKnob(knobIdx, step);
    end

    S.activeParamName, S.activeParamValue = F.readScriptKnobDisplay(knobIdx);
    S.oledDirty = true;
end

function F.updateBankLED()
    if S.knobMode == C.KNOB_MODE_TRACK_MIX then
        F.sendButtonLED(C.CC_BANK_LEDS, C.BANK_LED_TRACK_MIX);
    elseif S.knobMode == C.KNOB_MODE_PAD_MIX then
        F.sendButtonLED(C.CC_BANK_LEDS, C.BANK_LED_PAD_MIX);
    else
        F.sendButtonLED(C.CC_BANK_LEDS, C.BANK_LED_QLINK[S.qlinkBank + 1] or C.BANK_LED_OFF);
    end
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
    if S.knobMode ~= C.KNOB_MODE_QLINK then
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
    elseif S.padMode == C.MODE_STEP then
        -- All 64 pads script-handled: steps 1-16, lane select, track select, 16-level velocity bar
        for offset = 0, C.NUM_PADS - 1 do
            local note = C.FIRST_PAD_NOTE + offset;
            akaiFire.mappings.script.AddNoteToScript(midiChannel, note);
            S.mappedScriptPadNotes[#S.mappedScriptPadNotes + 1] = note;
        end
        S.padMappingKind = "script";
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
    local normalCount = mpc.tracks.normalTracks.Count.value;
    local originX = ap.OriginX.value;

    for col = 0, C.PAD_COLS - 1 do
        local trackArmed = false;
        if isNormalMatrix then
            local gCol = originX + col;
            if gCol >= 0 and gCol < normalCount then
                trackArmed = mpc.tracks.normalTracks[gCol].RecArm.value;
            end
        end
        for row = 0, C.PAD_ROWS - 1 do
            local clip = ap.clipProperties[col][row];
            local r, g, b = F.clipColorForState(clip.State.value, clip.Colour.value, trackArmed);
            F.setDesiredPadRGB(row * C.PAD_COLS + col, r, g, b);
        end
    end
end

function F.refreshTrackPads()
    local originX = F.getActiveTrackOriginX();
    local normalCount = mpc.tracks.normalTracks.Count.value;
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
        else
            for row = 0, C.PAD_ROWS - 1 do
                F.setDesiredPadRGB(row * C.PAD_COLS + col, 0, 0, 0);
            end
        end
    end
end

function F.refreshStepPads()
    local curName = mpc.tracks.currentTrack.Name.value;
    local normalCount = mpc.tracks.normalTracks.Count.value;
    local originX = F.getActiveTrackOriginX();

    -- Row 0: Steps 1-16 mirroring live MPC physical pad colours
    for col = 0, C.PAD_COLS - 1 do
        local argb = mpc.controlSurface.pads[col].Colour.value;
        local r, g, b = F.argbToRgb7(argb, 0, 0, 0);
        if r == 0 and g == 0 and b == 0 and (col % 4) == 0 then
            r, g, b = 6, 6, 8;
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
    local selCol = F.clamp(S.stepVelocityLevel, 1, 16) - 1;
    for col = 0, C.PAD_COLS - 1 do
        if col == selCol then
            F.setDesiredPadRGB(C.PAD_COLS * 3 + col, 127, 127, 127);
        elseif col < selCol then
            if col <= 4 then
                F.setDesiredPadRGB(C.PAD_COLS * 3 + col, 0, 48, 110);
            elseif col <= 8 then
                F.setDesiredPadRGB(C.PAD_COLS * 3 + col, 16, 96, 20);
            elseif col <= 11 then
                F.setDesiredPadRGB(C.PAD_COLS * 3 + col, 110, 76, 0);
            else
                F.setDesiredPadRGB(C.PAD_COLS * 3 + col, 127, 24, 0);
            end
        elseif col == 3 or col == 7 or col == 11 or col == 15 then
            F.setDesiredPadRGB(C.PAD_COLS * 3 + col, 8, 8, 12);
        else
            F.setDesiredPadRGB(C.PAD_COLS * 3 + col, 0, 0, 0);
        end
    end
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

function F.refreshNotePads()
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

    -- Isomorphic 4ths
    for row = 0, C.PAD_ROWS - 1 do
        for col = 0, C.PAD_COLS - 1 do
            local vp = F.note4thCoordsToVirtualPad(col, row);
            local argb = mpc.controlSurface.pads.virtual[vp].Colour.value;
            local r, g, b = F.argbToRgb7(argb, 0, 0, 0);
            if r == 0 and g == 0 and b == 0 then
                local semitone = vp % 12;
                if semitone == 0 then
                    r, g, b = 0, 36, 127;
                elseif C.SHARP_SEMITONES[semitone] then
                    r, g, b = 18, 0, 28;
                else
                    r, g, b = 48, 48, 48;
                end
            end
            F.setDesiredPadRGB(row * C.PAD_COLS + col, r, g, b);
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
            local loopOn = mpc.sequencer.Loop.value;
            local tcOn = mpc.sequencer.quantiser.Enabled.value;
            F.sendButtonLED(C.ROW_NOTES[1], C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[1], C.RECT_OFF);
            F.sendButtonLED(C.ROW_NOTES[2], C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[2], C.RECT_OFF);
            F.sendButtonLED(C.ROW_NOTES[3], loopOn and C.LED_BRIGHT or C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[3], loopOn and C.RECT_BRIGHT_GREEN or C.RECT_OFF);
            F.sendButtonLED(C.ROW_NOTES[4], tcOn and C.LED_BRIGHT or C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[4], tcOn and C.RECT_BRIGHT_GREEN or C.RECT_OFF);
        end
    elseif S.padMode == C.MODE_DRUM then
        local curBank = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
        for i = 1, 4 do
            local active = ((S.drumBankGroup * 4 + (i - 1)) == curBank);
            F.sendButtonLED(C.ROW_NOTES[i], active and C.LED_BRIGHT or C.LED_DIM);
            F.sendButtonLED(C.ROW_LED_CCS[i], active and C.RECT_BRIGHT_GREEN or C.RECT_OFF);
        end
    elseif F.isNoteMode() then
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

    F.sendButtonLED(C.NOTE_STEP, S.padMode == C.MODE_STEP and C.DUAL_BRIGHT_ORANGE or C.DUAL_OFF);
    F.sendButtonLED(C.NOTE_DRUM, S.padMode == C.MODE_DRUM and C.DUAL_BRIGHT_ORANGE or C.DUAL_OFF);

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
    elseif S.padMode == C.MODE_DRUM then
        local curBank = mpc.controlSurface.pads.CurrentBank.value;
        F.sendButtonLED(C.NOTE_PAT_UP, S.drumBankGroup == 0 and C.LED_BRIGHT or C.LED_DIM);
        F.sendButtonLED(C.NOTE_PAT_DOWN, S.drumBankGroup == 1 and C.LED_BRIGHT or C.LED_DIM);
        F.sendButtonLED(C.NOTE_GRID_LEFT, curBank > 0 and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_GRID_RIGHT, curBank < 7 and C.LED_BRIGHT or C.LED_OFF);
    elseif F.isNoteMode() then
        local maxBase = F.getMaxNoteBase();
        F.sendButtonLED(C.NOTE_PAT_UP, S.noteBaseOffset < maxBase and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_PAT_DOWN, S.noteBaseOffset > 0 and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_GRID_LEFT, S.noteBaseOffset > 0 and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_GRID_RIGHT, S.noteBaseOffset < maxBase and C.LED_BRIGHT or C.LED_OFF);
    elseif S.padMode == C.MODE_STEP then
        local curStepBank = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
        F.sendButtonLED(C.NOTE_PAT_UP, S.nativeStepBank < 7 and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_PAT_DOWN, S.nativeStepBank > 0 and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_GRID_LEFT, curStepBank > 0 and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_GRID_RIGHT, curStepBank < 7 and C.LED_BRIGHT or C.LED_OFF);
    else
        local ap = F.getActiveAperture();
        F.sendButtonLED(C.NOTE_PAT_UP, ap.CanMoveUp.value and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_PAT_DOWN, ap.CanMoveDown.value and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_GRID_LEFT, ap.CanMoveLeft.value and C.LED_BRIGHT or C.LED_OFF);
        F.sendButtonLED(C.NOTE_GRID_RIGHT, ap.CanMoveRight.value and C.LED_BRIGHT or C.LED_OFF);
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
    elseif S.padMode == C.MODE_DRUM then
        F.refreshDrumPads();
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
        F.showNotify("CLOSE POPUP FIRST");
        return;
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
            and not F.isPopupOpen()
            and curEngineMode == "Step Sequencer"
            and S.modeBeforeStep ~= ""
            and S.modeBeforeStep ~= "Step Sequencer" then
            mpc.engineMode.RequestModeChange(S.modeBeforeStep);
        end
    end

    S.padMode = newMode;
    if newMode == C.MODE_CLIP or newMode == C.MODE_TRACK then
        S.lastPerformMode = newMode;
    elseif F.isNoteMode(newMode) then
        S.lastNoteMode = newMode;
        S.noteBaseOffset = F.clamp(S.noteBaseOffset, 0, F.getMaxNoteBase());
    end

    if newMode == C.MODE_CLIP then
        if not F.isPopupOpen() and curEngineMode ~= "Clip Matrix" then
            mpc.engineMode.RequestModeChange("Clip Matrix");
        end
    elseif newMode == C.MODE_STEP then
        if oldMode ~= C.MODE_STEP
            and curEngineMode ~= "Step Sequencer"
            and curEngineMode ~= "" then
            S.modeBeforeStep = curEngineMode;
        end
        if not F.isPopupOpen() and curEngineMode ~= "Step Sequencer" then
            mpc.engineMode.RequestModeChange("Step Sequencer");
        end
        local lane = F.getCurrentDrumLane();
        if lane ~= nil then
            S.nativeStepLane = lane;
            S.nativeStepBank = lane // 16;
        end
    end

    F.applyPadMappings();
    S.activeParamName = "";
    S.activeParamValue = "";

    if newMode == C.MODE_CLIP then
        F.showNotify("CLIP MATRIX");
    elseif newMode == C.MODE_TRACK then
        F.showNotify("TRACK CONTROL");
    elseif newMode == C.MODE_STEP then
        F.showNotify("STEP SEQ " .. F.getLanePadLabel(S.nativeStepLane));
    elseif newMode == C.MODE_DRUM then
        local firstBank = S.drumBankGroup * 4 + 1;
        F.showNotify(string.format("DRUMS %s-%s", C.BANK_NAMES[firstBank], C.BANK_NAMES[firstBank + 3]));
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

-- Fast Main Mode lane-select hop (safely pauses/restores REC/OVERDUB to avoid ghost notes)

function F.startLaneSelect(bank, pad1Based)
    if F.isPopupOpen() then
        F.showNotify("CLOSE POPUP FIRST");
        return;
    end
    if S.laneSelectStage == 0 then
        S.savedStepPageBank = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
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
    S.laneSelectVelocity = S.altHeld and 0.85 or 0.01;
    mpc.engineMode.RequestModeChange("Main Mode");
    S.laneSelectStage = 2;
    S.laneSelectTime = akaiFire.timer.Now();
end

function F.advanceLaneSelectMachine()
    if S.laneSelectStage == 0 then
        return;
    end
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
            local prefix = (S.laneSelectVelocity > 0.5) and "AUDITION " or "LANE ";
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

function F.handleClipPad(col, row)
    local ap = akaiFire.clipMatrixAperture;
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
            if gCol >= 0 and gCol < mpc.tracks.normalTracks.Count.value then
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
    else
        ap.TriggerClip(col, row);
    end
end

function F.handleTrackPad(col, row)
    local tIdx = F.getActiveTrackOriginX() + col;
    if tIdx < 0 or tIdx >= mpc.tracks.normalTracks.Count.value then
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
        mpc.tracks.SetCurrentTrack(tr.Name.value);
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
        if tIdx < 0 or tIdx >= mpc.tracks.normalTracks.Count.value then
            return;
        end
        local tr = mpc.tracks.normalTracks[tIdx];
        F.restoreLaneSelectRec();
        S.laneSelectStage = 0;
        mpc.tracks.SetCurrentTrack(tr.Name.value);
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

function F.handlePadPress(note)
    local _, col, row = F.padNoteToCoords(note);
    if S.padMode == C.MODE_CLIP then
        F.handleClipPad(col, row);
    elseif S.padMode == C.MODE_TRACK then
        F.handleTrackPad(col, row);
    elseif S.padMode == C.MODE_STEP then
        F.handleStepPad(col, row);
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
        local normalCount = mpc.tracks.normalTracks.Count.value;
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
        elseif rowIdx == 0 then
            mpc.sequencer.BarBack();
            F.showNotify("SEQ BAR <");
        elseif rowIdx == 1 then
            mpc.sequencer.BarForward();
            F.showNotify("SEQ BAR >");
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
    elseif S.padMode == C.MODE_DRUM then
        local targetBank = S.drumBankGroup * 4 + rowIdx;
        mpc.controlSurface.pads.CurrentBank.value = targetBank;
        F.showNotify("PAD BANK " .. C.BANK_NAMES[targetBank + 1]);
        F.refreshRowLEDs();
        F.refreshNavLEDs();
        S.oledDirty = true;
    elseif F.isNoteMode() then
        if S.shiftHeld then
            local pages = F.getNotePages();
            S.noteBaseOffset = F.clamp(pages[rowIdx + 1], 0, F.getMaxNoteBase());
            F.applyPadMappings();
            F.showNotify(string.format("NOTE P%d %s-%s",
                4 - rowIdx, F.getLanePadLabel(S.noteBaseOffset), F.getLanePadLabel(S.noteBaseOffset + F.getNoteSpan())));
            F.refreshNavLEDs();
            F.refreshNotePads();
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
    ap.ActiveMatrix.value = nextMat;
    F.showNotify("MATRIX: " .. string.upper(nextMat));
    S.oledDirty = true;
end

function F.handleModeButton(note)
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
            if mpc.engineMode.CurrentMode.value ~= "Clip Matrix" then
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
        F.setPadMode(C.MODE_STEP);
    elseif note == C.NOTE_DRUM then
        F.setPadMode(C.MODE_DRUM);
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
        S.knobMode = (S.knobMode + 1) % 3;
        F.applyKnobMappings();
        if S.knobMode == C.KNOB_MODE_QLINK then
            F.showNotify(string.format("Q-LINKS %d-%d", S.qlinkBank * 4 + 1, S.qlinkBank * 4 + 4));
        elseif S.knobMode == C.KNOB_MODE_TRACK_MIX then
            F.showNotify("TRACK MIX KNOBS");
        else
            F.showNotify("PAD/LAYER MIX KNOBS");
        end
        return;
    end

    -- MPC X Q-Link button feel: return to Q-Links from any mix mode, or cycle banks 1-4
    if S.knobMode ~= C.KNOB_MODE_QLINK then
        S.knobMode = C.KNOB_MODE_QLINK;
    else
        S.qlinkBank = (S.qlinkBank + 1) % 4;
    end
    F.applyKnobMappings();
    F.showNotify(string.format("Q-LINKS %d-%d", S.qlinkBank * 4 + 1, S.qlinkBank * 4 + 4));
end

function F.handleTouchKnob(knobIdx)
    S.lastTouchedKnob = knobIdx + 1;
    if S.knobMode ~= C.KNOB_MODE_QLINK then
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
        if F.isPopupOpen() then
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

function F.handleNavButton(note)
    -- Global MPC X / Live III track & plugin preset navigation
    if S.altHeld then
        if note == C.NOTE_GRID_LEFT then
            mpc.tracks.currentTrack.Previous();
        elseif note == C.NOTE_GRID_RIGHT then
            mpc.tracks.currentTrack.Next();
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
            S.nativeStepBank = F.clamp(S.nativeStepBank + 1, 0, 7);
            F.showNotify("DRUM BANK " .. C.BANK_NAMES[S.nativeStepBank + 1]);
        elseif note == C.NOTE_PAT_DOWN then
            S.nativeStepBank = F.clamp(S.nativeStepBank - 1, 0, 7);
            F.showNotify("DRUM BANK " .. C.BANK_NAMES[S.nativeStepBank + 1]);
        elseif note == C.NOTE_GRID_LEFT then
            if S.shiftHeld then
                F.getActiveAperture().BankLeft(1);
            else
                local cur = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
                local nextBank = F.clamp(cur - 1, 0, 7);
                mpc.controlSurface.pads.CurrentBank.value = nextBank;
                local firstStep = nextBank * C.PAD_COLS + 1;
                F.showNotify(string.format("STEPS %d-%d (%s)", firstStep, firstStep + C.PAD_COLS - 1, C.BANK_NAMES[nextBank + 1]));
            end
        elseif note == C.NOTE_GRID_RIGHT then
            if S.shiftHeld then
                F.getActiveAperture().BankRight(1);
            else
                local cur = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
                local nextBank = F.clamp(cur + 1, 0, 7);
                mpc.controlSurface.pads.CurrentBank.value = nextBank;
                local firstStep = nextBank * C.PAD_COLS + 1;
                F.showNotify(string.format("STEPS %d-%d (%s)", firstStep, firstStep + C.PAD_COLS - 1, C.BANK_NAMES[nextBank + 1]));
            end
        end
        F.refreshNavLEDs();
        F.refreshStepPads();
        S.oledDirty = true;
        return;
    end

    if F.isNoteMode() then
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
        F.refreshNotePads();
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
    local ap = F.getActiveAperture();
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
    if S.selectTurnedWhilePattern then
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

function F.handleSelectEncoder(rawValue)
    local delta = F.decodeRelativeCC(rawValue);
    if delta == 0 then
        return;
    end

    if S.patternHeld then
        S.selectTurnedWhilePattern = true;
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

    if S.padMode == C.MODE_CLIP or S.padMode == C.MODE_TRACK then
        if S.shiftHeld then
            local ap = F.getActiveAperture();
            if delta > 0 then
                ap.MoveDown(delta);
            else
                ap.MoveUp(-delta);
            end
            F.refreshNavLEDs();
            F.refreshPadGrid();
        else
            if delta > 0 then
                for _ = 1, delta do
                    mpc.tracks.currentTrack.Next();
                end
            else
                for _ = 1, -delta do
                    mpc.tracks.currentTrack.Previous();
                end
            end
        end
    elseif S.padMode == C.MODE_STEP then
        if S.shiftHeld then
            local cur = F.clamp(mpc.controlSurface.pads.CurrentBank.value, 0, 7);
            local nextBank = F.clamp(cur + delta, 0, 7);
            mpc.controlSurface.pads.CurrentBank.value = nextBank;
            local firstStep = nextBank * C.PAD_COLS + 1;
            F.showNotify(string.format("STEPS %d-%d (%s)", firstStep, firstStep + C.PAD_COLS - 1, C.BANK_NAMES[nextBank + 1]));
        else
            local nextBank = F.clamp(S.nativeStepBank + delta, 0, 7);
            if nextBank ~= S.nativeStepBank then
                S.nativeStepBank = nextBank;
                F.applyPadMappings();
            end
            F.showNotify("DRUM BANK " .. C.BANK_NAMES[S.nativeStepBank + 1]);
        end
        F.refreshNavLEDs();
        F.refreshStepPads();
    elseif S.padMode == C.MODE_DRUM then
        if S.shiftHeld then
            S.drumBankGroup = (S.drumBankGroup == 0) and 1 or 0;
            F.applyPadMappings();
            local firstBank = S.drumBankGroup * 4 + 1;
            F.showNotify(string.format("DRUMS %s-%s", C.BANK_NAMES[firstBank], C.BANK_NAMES[firstBank + 3]));
        else
            local curBank = mpc.controlSurface.pads.CurrentBank.value;
            local newBank = F.clamp(curBank + delta, 0, 7);
            if newBank ~= curBank then
                mpc.controlSurface.pads.CurrentBank.value = newBank;
                local newGroup = newBank // 4;
                if newGroup ~= S.drumBankGroup then
                    S.drumBankGroup = newGroup;
                    F.applyPadMappings();
                end
                F.showNotify("PAD BANK " .. C.BANK_NAMES[newBank + 1]);
            end
        end
        F.refreshRowLEDs();
        F.refreshNavLEDs();
        F.refreshDrumPads();
    elseif F.isNoteMode() then
        local step = S.shiftHeld and 1 or 12;
        local newBase = F.clamp(S.noteBaseOffset + delta * step, 0, F.getMaxNoteBase());
        if newBase ~= S.noteBaseOffset then
            S.noteBaseOffset = newBase;
            F.applyPadMappings();
        end
        F.showNotify(string.format("NOTE %s-%s",
            F.getLanePadLabel(S.noteBaseOffset), F.getLanePadLabel(S.noteBaseOffset + F.getNoteSpan())));
        F.refreshNavLEDs();
        F.refreshRowLEDs();
        F.refreshNotePads();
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
    local presetName = mpc.tracks.currentTrack.PluginPresetName.value;
    if c.trkCount ~= trkCount or c.normCount ~= normCount
        or c.curName ~= curName or c.curIdx ~= curIdx or c.presetName ~= presetName then
        c.trkCount = trkCount;
        c.normCount = normCount;
        c.curName = curName;
        c.curIdx = curIdx;
        c.presetName = presetName;
        if S.knobMode ~= C.KNOB_MODE_QLINK then
            S.activeParamName, S.activeParamValue = F.readScriptKnobDisplay(S.lastTouchedKnob - 1);
        end
        if F.isNoteMode() then
            F.refreshRowLEDs();
        end
        S.oledDirty = true;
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
    if c.ox ~= ox or c.oy ~= oy or c.cL ~= cL or c.cR ~= cR or c.cU ~= cU or c.cD ~= cD or c.mat ~= mat then
        c.ox = ox;
        c.oy = oy;
        c.cL = cL;
        c.cR = cR;
        c.cU = cU;
        c.cD = cD;
        c.mat = mat;
        F.refreshNavLEDs();
        F.refreshRowLEDs();
        S.oledDirty = true;
    end

    if S.knobMode == C.KNOB_MODE_QLINK then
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

    if note == C.NOTE_SHIFT then
        S.shiftHeld = true;
        if S.knobMode == C.KNOB_MODE_QLINK then
            akaiFire.mappings.controlSurface.qlinks.SetQLinkFineAdjust(true);
        end
        F.refreshTransportLEDs();
        F.refreshRowLEDs();
        S.oledDirty = true;
        return;
    elseif note == C.NOTE_ALT then
        S.altHeld = true;
        if S.knobMode == C.KNOB_MODE_TRACK_MIX then
            S.activeParamName, S.activeParamValue = F.readScriptKnobDisplay(S.lastTouchedKnob - 1);
        end
        F.refreshTransportLEDs();
        F.refreshNavLEDs();
        S.oledDirty = true;
        return;
    elseif note == C.NOTE_PATTERN then
        S.patternHeld = true;
        S.selectTurnedWhilePattern = false;
        return;
    elseif note == C.NOTE_REC then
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

    if note == C.NOTE_SHIFT then
        S.shiftHeld = false;
        if S.knobMode == C.KNOB_MODE_QLINK then
            akaiFire.mappings.controlSurface.qlinks.SetQLinkFineAdjust(false);
        end
        F.refreshTransportLEDs();
        F.refreshRowLEDs();
        S.oledDirty = true;
    elseif note == C.NOTE_ALT then
        S.altHeld = false;
        if S.knobMode == C.KNOB_MODE_TRACK_MIX then
            S.activeParamName, S.activeParamValue = F.readScriptKnobDisplay(S.lastTouchedKnob - 1);
        end
        F.refreshTransportLEDs();
        F.refreshNavLEDs();
        S.oledDirty = true;
    elseif note == C.NOTE_PATTERN then
        F.handlePatternRelease();
        S.patternHeld = false;
        S.selectTurnedWhilePattern = false;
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

    if cc == C.CC_SELECT then
        F.handleSelectEncoder(value);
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
    if C.ENABLE_APERTURE_OVERLAY and not S.apertureShown and not F.isPopupOpen() then
        akaiFire.clipMatrixAperture.Show();
        S.apertureShown = true;
    end

    F.advanceLaneSelectMachine();
    F.pollStateChanges();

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

    -- Configure device-specific 16x4 clip matrix aperture
    local ap = akaiFire.clipMatrixAperture;
    ap.SetColumns(C.PAD_COLS);
    ap.SetRows(C.PAD_ROWS);
    ap.SetFollowsTUI(false);
    ap.SetFollowsTUIActiveMatrix(false);
    ap.SetLabel("Akai Fire");
    if C.ENABLE_APERTURE_OVERLAY and not F.isPopupOpen() then
        ap.Show();
        S.apertureShown = true;
    else
        S.apertureShown = false;
    end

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

    -- Initial hardware sync (avoid ShowTUIFeedback while Preferences popup may own the UI)
    S.notifyText = "FIRE READY V9";
    S.notifyStartTime = now;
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

    S.isLoaded = false;
end
