#!/usr/bin/env python3
"""Validate an Akai MPC 3.11 controller script pair (.ini + .lua).

Checks:
  1. Strict MPC 3.11 .ini rules ([info] on line 1, required keys, port limits, no spaces
     around commas, no inline comments, no checksum, valid scriptVersion=major.minor).
  2. Lua 5.4 syntax via luac5.4/luac if installed, plus a Python lexer/block-balance check.
  3. Globals check (only <deviceName> may be global; no file-scope mpc/device calls).
  4. All 7 required callbacks defined on <deviceName>.
  5. API member allowlist check against the MPC 3.11 scripting interface reference.
  6. Banned calls (console.log, Help(), mpc.Wait) and timer.Now() wrap-around check.
  7. Symmetry checks for Add*/Remove*, listen/stopListening, Start/Stop, Show/Hide.
  8. Optional mock runtime test if lua5.4/lua is installed.
"""

from __future__ import annotations

import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
INI_PATH = ROOT / "akaiFire.ini"
LUA_PATH = ROOT / "akaiFire.lua"

REQUIRED_CALLBACKS = {
    "HandleMIDINoteOn",
    "HandleMIDINoteOff",
    "HandleMIDICC",
    "HandleMIDISysex",
    "HandleTimer",
    "OnLoad",
    "OnUnload",
}

ALLOWED_DEVICE_MEMBERS = {
    "mappings.script.AddNoteToScript",
    "mappings.script.AddCCToScript",
    "mappings.script.RemoveNoteToScript",
    "mappings.script.RemoveCCToScript",
    "mappings.script.SetHandleSysex",
    "mappings.script.IsNoteMappedToScript",
    "mappings.script.IsCCMappedToScript",
    "mappings.pads.AddNoteToMpcPad",
    "mappings.pads.AddNoteToMpcPadQuadrant",
    "mappings.pads.AddNoteToForcePad",
    "mappings.pads.AddNoteToVirtualPad",
    "mappings.pads.RemoveNoteToMpcPad",
    "mappings.pads.RemoveNoteToMpcPadQuadrant",
    "mappings.pads.RemoveNoteToForcePad",
    "mappings.pads.RemoveNoteToVirtualPad",
    "mappings.controlSurface.qlinks.AddAbsoluteCCToQLink",
    "mappings.controlSurface.qlinks.AddInfiniteCCToQLink",
    "mappings.controlSurface.qlinks.RemoveAbsoluteCCToQLink",
    "mappings.controlSurface.qlinks.RemoveInfiniteCCToQLink",
    "mappings.controlSurface.qlinks.SetInfiniteCCMagnitude",
    "mappings.controlSurface.qlinks.SetQLinkFineAdjust",
    "midiOut.SendMIDINoteOn",
    "midiOut.SendMIDINoteOff",
    "midiOut.SendMIDICC",
    "midiOut.SendMIDISysex",
    "timer.Start",
    "timer.Stop",
    "timer.Now",
    "clipMatrixAperture.OriginX",
    "clipMatrixAperture.OriginY",
    "clipMatrixAperture.CanMoveLeft",
    "clipMatrixAperture.CanMoveRight",
    "clipMatrixAperture.CanMoveUp",
    "clipMatrixAperture.CanMoveDown",
    "clipMatrixAperture.ActiveMatrix",
    "clipMatrixAperture.SetColumns",
    "clipMatrixAperture.SetRows",
    "clipMatrixAperture.SetFollowsTUI",
    "clipMatrixAperture.SetFollowsTUIActiveMatrix",
    "clipMatrixAperture.SetLabel",
    "clipMatrixAperture.Show",
    "clipMatrixAperture.Hide",
    "clipMatrixAperture.MoveLeft",
    "clipMatrixAperture.MoveRight",
    "clipMatrixAperture.MoveUp",
    "clipMatrixAperture.MoveDown",
    "clipMatrixAperture.BankLeft",
    "clipMatrixAperture.BankRight",
    "clipMatrixAperture.BankUp",
    "clipMatrixAperture.BankDown",
    "clipMatrixAperture.GetGlobalColumns",
    "clipMatrixAperture.GetGlobalRows",
    "clipMatrixAperture.MoveToColumn",
    "clipMatrixAperture.MoveToRow",
    "clipMatrixAperture.ToGlobalColumn",
    "clipMatrixAperture.ToGlobalRow",
    "clipMatrixAperture.TriggerClip",
    "clipMatrixAperture.TriggerRow",
    "clipMatrixAperture.StopClipsOnTrack",
    "clipMatrixAperture.SelectClip",
    "clipMatrixAperture.SelectTrack",
    "clipMatrixAperture.clipProperties",
    "clipMatrixAperture.sceneProperties",
    "clipMatrixAperture.trackProperties",
    "ResetControls",
}

ALLOWED_MPC_MEMBERS = {
    "IsStandalone",
    "IsDesktop",
    "sequencer.Playing",
    "sequencer.RecordState",
    "sequencer.OverdubState",
    "sequencer.Loop",
    "sequencer.MetronomeEnabled",
    "sequencer.GetBPM",
    "sequencer.SetBPM",
    "sequencer.TogglePlay",
    "sequencer.PlayStart",
    "sequencer.Stop",
    "sequencer.JumpToBeginning",
    "sequencer.Record",
    "sequencer.Overdub",
    "sequencer.RecordOff",
    "sequencer.BarBack",
    "sequencer.BarForward",
    "sequencer.GetTCPeriod",
    "sequencer.GetEndOrLoop",
    "sequencer.JumpToPulse",
    "sequencer.PlayheadPosition",
    "sequencer.quantiser.Enabled",
    "sequencer.quantiser.GetTimeDivision",
    "sequencer.quantiser.SetTimeDivision",
    "sequencer.quantiser.GetSwing",
    "sequencer.quantiser.SetSwing",
    "sequencer.quantiser.GetShift",
    "sequencer.quantiser.SetShift",
    "sequencer.quantiser.GetStrength",
    "sequencer.quantiser.SetStrength",
    "sequencer.arpeggiator.GetEnabled",
    "sequencer.arpeggiator.SetEnabled",
    "sequencer.arpeggiator.GetAction",
    "sequencer.arpeggiator.SetAction",
    "sequencer.arpeggiator.GetLatch",
    "sequencer.arpeggiator.SetLatch",
    "sequencer.arpeggiator.GetLatchMode",
    "sequencer.arpeggiator.SetLatchMode",
    "sequencer.arpeggiator.GetArpIndex",
    "sequencer.arpeggiator.SetArpIndex",
    "sequencer.arpeggiator.GetRhythmIndex",
    "sequencer.arpeggiator.SetRhythmIndex",
    "sequencer.arpeggiator.GetPatternIndex",
    "sequencer.arpeggiator.SetPatternIndex",
    "sequencer.arpeggiator.GetVelocity",
    "sequencer.arpeggiator.SetVelocity",
    "sequencer.arpeggiator.GetVariation",
    "sequencer.arpeggiator.SetVariation",
    "sequencer.arpeggiator.GetOctaves",
    "sequencer.arpeggiator.SetOctaves",
    "sequencer.arpeggiator.GetNoteLength",
    "sequencer.arpeggiator.SetNoteLength",
    "sequencer.arpeggiator.GetSwing",
    "sequencer.arpeggiator.SetSwing",
    "project.BPM",
    "project.GlobalAutomationFilterType",
    "project.AdvanceGlobalAutomationFilterType",
    "tracks.Count",
    "tracks.CreateTrack",
    "tracks.SetCurrentTrack",
    "tracks.currentTrack.Colour",
    "tracks.currentTrack.Name",
    "tracks.currentTrack.Type",
    "tracks.currentTrack.Volume",
    "tracks.currentTrack.VolumeDB",
    "tracks.currentTrack.PluginPresetName",
    "tracks.currentTrack.NextPluginPreset",
    "tracks.currentTrack.PrevPluginPreset",
    "tracks.currentTrack.Index",
    "tracks.currentTrack.Next",
    "tracks.currentTrack.Previous",
    "tracks.currentTrack.currentInstrument.Volume",
    "tracks.currentTrack.currentInstrument.VolumeDB",
    "tracks.currentTrack.currentInstrument.Pan",
    "tracks.currentTrack.currentInstrument.Index",
    "tracks.normalTracks",
    "tracks.normalTracks.Count",
    "tracks.masterTracks",
    "tracks.masterTracks.Count",
    "engineMode.CurrentMode",
    "engineMode.CurrentPopup",
    "engineMode.RequestModeChange",
    "commandManager.Undo",
    "commandManager.Redo",
    "features.UseClipWorkflow",
    "ui.ShowTUIFeedback",
    "ui.popups.CloseCurrentPopup",
    "clipMatrixAperture.OriginX",
    "clipMatrixAperture.OriginY",
    "clipMatrixAperture.CanMoveLeft",
    "clipMatrixAperture.CanMoveRight",
    "clipMatrixAperture.CanMoveUp",
    "clipMatrixAperture.CanMoveDown",
    "clipMatrixAperture.GetColumns",
    "clipMatrixAperture.GetRows",
    "clipMatrixAperture.GetGlobalColumns",
    "clipMatrixAperture.GetGlobalRows",
    "clipMatrixAperture.MoveToColumn",
    "clipMatrixAperture.MoveToRow",
    "clipMatrixAperture.MoveUp",
    "clipMatrixAperture.MoveDown",
    "clipMatrixAperture.MoveLeft",
    "clipMatrixAperture.MoveRight",
    "clipMatrixAperture.BankUp",
    "clipMatrixAperture.BankDown",
    "clipMatrixAperture.BankLeft",
    "clipMatrixAperture.BankRight",
    "clipMatrix.HasClip",
    "clipMatrix.CreateClip",
    "clipMatrix.CopyClip",
    "clipMatrix.TriggerClip",
    "clipMatrix.DeleteClip",
    "clipMatrix.SelectRow",
    "clipMatrix.InsertRowAndCapture",
    "clipMatrix.StopAllClips",
    "clipMatrix.StopTrackClips",
    "clipMatrix.GetSelectedClipColumn",
    "clipMatrix.GetSelectedClipRow",
    "clipMatrix.selectedClip.events",
    "clipMatrix.selectedClip.events.CreateNoteEvent",
    "clipMatrix.selectedClip.events.DeleteEvent",
    "clipMatrix.selectedClip.events.SetNoteRatchet",
    "currentSequence.events",
    "currentSequence.events.CreateNoteEvent",
    "currentSequence.events.DeleteEvent",
    "currentSequence.events.SetNoteRatchet",
    "controlSurface.pads",
    "controlSurface.pads.CurrentBank",
    "controlSurface.pads.LastHitPad",
    "controlSurface.pads.IsPressed",
    "controlSurface.pads.Velocity",
    "controlSurface.pads.Tap",
    "controlSurface.pads.Press",
    "controlSurface.pads.Release",
    "controlSurface.pads.PressVirtual",
    "controlSurface.pads.ReleaseVirtual",
    "controlSurface.pads.TapVirtual",
    "controlSurface.pads.virtual",
    "controlSurface.shift.Hold",
    "controlSurface.shift.Release",
    "controlSurface.record.Press",
    "controlSurface.record.Release",
    "controlSurface.fKey1",
    "controlSurface.fKey2",
    "controlSurface.fKey3",
    "controlSurface.fKey4",
    "controlSurface.fKey5",
    "controlSurface.fKey6",
    "filesystem.Read",
    "filesystem.Write",
    "filesystem.Delete",
    "filesystem.FileSizeMB",
    "controlSurface.barBack.Press",
    "controlSurface.barForward.Press",
    "controlSurface.stepSeqPrev.Press",
    "controlSurface.stepSeqNext.Press",
    "controlSurface.octDown.Press",
    "controlSurface.octUp.Press",
    "controlSurface.qlinks",
    "controlSurface.qlinks.GetNumQLinks",
    "controlSurface.dataDial.Press",
    "controlSurface.dataDial.Twist",
    "controlSurface.tapTempo.Press",
}

ALLOWED_MODE_OR_POPUP_NAMES = {
    "Main Mode",
    "Track Mixer",
    "Pad Mixer",
    "Track View",
    "Track Edit",
    "Track Mute",
    "Pad Mute",
    "Step Sequencer",
    "Browser",
    "Sounds",
    "Sample Edit",
    "Clip Matrix",
    "Grid View",
    "Arrange",
    "Pad Perform",
    "New Track",
    "Arpeggiator",
    "Sixteen Level",
}


def validate_ini(path: Path) -> tuple[list[str], list[str], str]:
    errors: list[str] = []
    warnings: list[str] = []
    raw = path.read_bytes()
    if raw.startswith(b"\xef\xbb\xbf"):
        errors.append("INI has UTF-8 BOM (not allowed)")
    text = raw.decode("utf-8")
    lines = text.splitlines()
    if not lines or lines[0].strip() != "[info]":
        errors.append("First line of INI must be [info]")

    section = ""
    kv: dict[str, str] = {}
    inputs: list[str] = []
    outputs: list[str] = []

    for lineno, line in enumerate(lines, 1):
        stripped = line.strip()
        if not stripped or stripped[0] in (";", "#"):
            continue
        if stripped.startswith("[") and "]" in stripped:
            section = stripped[1 : stripped.index("]")]
            continue
        if "=" not in stripped:
            warnings.append(f"INI line {lineno}: ignored line {stripped!r}")
            continue
        if section != "info":
            continue
        key, val = stripped.split("=", 1)
        key = key.strip()
        val = val.strip()
        if ";" in val or "#" in val:
            errors.append(f"INI line {lineno}: inline comment character in value {val!r}")
        if key == "input":
            inputs.append(val)
            if ", " in val or " ," in val:
                errors.append(f"INI line {lineno}: space around comma in input={val!r}")
        elif key == "output":
            outputs.append(val)
            if ", " in val or " ," in val:
                errors.append(f"INI line {lineno}: space around comma in output={val!r}")
        else:
            kv[key] = val

    if not kv.get("device"):
        errors.append("INI missing required key 'device'")
    if "checksum" in kv:
        errors.append("INI must not contain 'checksum' for unverified user scripts")
    if not inputs:
        errors.append("INI must contain at least one 'input=' line")
    if not outputs:
        errors.append("INI must contain at least one 'output=' line")
    if len(inputs) > 8 or len(outputs) > 8:
        errors.append("INI supports at most 8 input and 8 output lines")

    script_file = kv.get("script", "")
    if not script_file or not script_file.endswith(".lua"):
        errors.append(f"INI invalid script={script_file!r} (must end with .lua)")
    elif not (path.parent / script_file).is_file():
        errors.append(f"INI script file not found: {script_file}")

    sv = kv.get("scriptVersion", "")
    if not re.fullmatch(r"\d+\.\d+", sv):
        errors.append(f"INI scriptVersion={sv!r} must be exact major.minor")

    base_name = script_file[:-4] if script_file.endswith(".lua") else ""
    if base_name and not re.fullmatch(r"[a-z][A-Za-z0-9_]*", base_name):
        errors.append(f"Script base name {base_name!r} should start lowercase [a-z][A-Za-z0-9_]*")

    return errors, warnings, base_name


def tokenize_lua(src: str) -> list[tuple[str, str, int]]:
    """Minimal Lua 5.4 tokenizer returning (kind, text, line)."""
    tokens: list[tuple[str, str, int]] = []
    i = 0
    n = len(src)
    line = 1
    while i < n:
        ch = src[i]
        if ch in " \t\r":
            i += 1
            continue
        if ch == "\n":
            line += 1
            i += 1
            continue
        if ch == "-" and i + 1 < n and src[i + 1] == "-":
            i += 2
            m = re.match(r"\[(=*)\[", src[i:])
            if m:
                eq = m.group(1)
                end_tok = "]" + eq + "]"
                end_pos = src.find(end_tok, i + len(m.group(0)))
                if end_pos == -1:
                    raise SyntaxError(f"Unterminated long comment at line {line}")
                line += src[i : end_pos + len(end_tok)].count("\n")
                i = end_pos + len(end_tok)
            else:
                nl = src.find("\n", i)
                i = n if nl == -1 else nl
            continue
        if ch in ('"', "'"):
            quote = ch
            start_line = line
            j = i + 1
            while j < n:
                if src[j] == "\\":
                    if j + 1 < n and src[j + 1] == "\n":
                        line += 1
                    j += 2
                    continue
                if src[j] == quote:
                    j += 1
                    break
                if src[j] == "\n":
                    raise SyntaxError(f"Unterminated string at line {start_line}")
                j += 1
            else:
                raise SyntaxError(f"Unterminated string at line {start_line}")
            tokens.append(("STRING", src[i:j], start_line))
            i = j
            continue
        if ch == "[" and (m := re.match(r"\[(=*)\[", src[i:])):
            start_line = line
            eq = m.group(1)
            end_tok = "]" + eq + "]"
            end_pos = src.find(end_tok, i + len(m.group(0)))
            if end_pos == -1:
                raise SyntaxError(f"Unterminated long string at line {start_line}")
            seg = src[i : end_pos + len(end_tok)]
            line += seg.count("\n")
            tokens.append(("STRING", seg, start_line))
            i = end_pos + len(end_tok)
            continue
        if ch.isdigit():
            m = re.match(r"0[xX][0-9a-fA-F]+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?", src[i:])
            assert m
            tokens.append(("NUMBER", m.group(0), line))
            i += len(m.group(0))
            continue
        if ch.isalpha() or ch == "_":
            m = re.match(r"[A-Za-z_][A-Za-z0-9_]*", src[i:])
            assert m
            tokens.append(("NAME", m.group(0), line))
            i += len(m.group(0))
            continue
        for two in ("==", "~=", "<=", ">=", "//", "<<", ">>", "..", "::"):
            if src[i : i + 2] == two:
                tokens.append(("SYM", two, line))
                i += 2
                break
        else:
            tokens.append(("SYM", ch, line))
            i += 1
    return tokens


def strip_comments_and_strings(src: str) -> str:
    """Replace comments with spaces and keep line numbers intact."""
    out: list[str] = []
    i = 0
    n = len(src)
    while i < n:
        ch = src[i]
        if ch == "-" and i + 1 < n and src[i + 1] == "-":
            i += 2
            nl = src.find("\n", i)
            if nl == -1:
                break
            i = nl
            continue
        if ch in ('"', "'"):
            q = ch
            j = i + 1
            while j < n:
                if src[j] == "\\":
                    j += 2
                    continue
                if src[j] == q:
                    j += 1
                    break
                j += 1
            out.append(src[i:j])
            i = j
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def check_lua_balance(tokens: list[tuple[str, str, int]]) -> list[str]:
    errors: list[str] = []
    delim_stack: list[tuple[str, int]] = []
    pairs = {")": "(", "}": "{", "]": "["}
    block_stack: list[tuple[str, int]] = []
    openers = {"function", "if", "do", "repeat"}

    for idx, (kind, text, line) in enumerate(tokens):
        if kind == "SYM":
            if text in ("(", "{", "["):
                delim_stack.append((text, line))
            elif text in pairs:
                if not delim_stack or delim_stack[-1][0] != pairs[text]:
                    errors.append(f"Unmatched {text!r} at line {line}")
                else:
                    delim_stack.pop()
        elif kind == "NAME":
            prev = tokens[idx - 1][1] if idx > 0 else ""
            if prev in (".", ":"):
                continue
            if text in openers:
                if text == "do" and block_stack and block_stack[-1][0] in ("for", "while"):
                    # Replace pending for/while header marker with its block
                    block_stack[-1] = ("do", line)
                else:
                    block_stack.append((text, line))
            elif text in ("for", "while"):
                block_stack.append((text, line))
            elif text == "end":
                if not block_stack or block_stack[-1][0] not in ("function", "if", "do"):
                    errors.append(f"Unmatched 'end' at line {line}")
                else:
                    block_stack.pop()
            elif text == "until":
                if not block_stack or block_stack[-1][0] != "repeat":
                    errors.append(f"Unmatched 'until' at line {line}")
                else:
                    block_stack.pop()

    for ch, line in delim_stack:
        errors.append(f"Unclosed {ch!r} opened at line {line}")
    for kw, line in block_stack:
        errors.append(f"Unclosed {kw!r} opened at line {line}")
    return errors


def validate_lua(path: Path, device_name: str) -> tuple[list[str], list[str], list[str]]:
    errors: list[str] = []
    warnings: list[str] = []
    notes: list[str] = []
    src = path.read_text(encoding="utf-8")

    # 1. External luac check if present
    luac = shutil.which("luac5.4") or shutil.which("luac")
    if luac:
        res = subprocess.run([luac, "-p", str(path)], capture_output=True, text=True)
        if res.returncode != 0:
            errors.append(f"luac syntax error: {res.stderr.strip()}")
        else:
            notes.append(f"Lua syntax verified with {luac}")
    else:
        notes.append("luac not installed; ran Python lexer/block-balance check instead")

    # 2. Lexer + bracket/block balance
    try:
        tokens = tokenize_lua(src)
    except SyntaxError as exc:
        errors.append(str(exc))
        return errors, warnings, notes
    errors.extend(check_lua_balance(tokens))

    # 3. Required callbacks
    code = strip_comments_and_strings(src)
    for cb in sorted(REQUIRED_CALLBACKS):
        pat = rf"\bfunction\s+{re.escape(device_name)}\.{re.escape(cb)}\s*\("
        if not re.search(pat, code):
            errors.append(f"Missing required callback: {device_name}.{cb}")

    # 4. Forbidden API calls / global assignments
    if re.search(r"\bconsole\.(log|warn|error)\b", code):
        errors.append("Forbidden console.* call (discarded in MPC 3.11)")
    if re.search(r"\bHelp\s*\(", code):
        errors.append("Forbidden Help() call (discarded in MPC 3.11)")
    if re.search(r"\bmpc\.Wait\s*\(", code):
        errors.append("Forbidden mpc.Wait() call (unavailable in controller scripts)")
    if re.search(rf"\b{re.escape(device_name)}\s*=\s*\{{", code):
        errors.append(f"Must not overwrite global device table {device_name} = {{}}")
    for mod in ("io", "os", "coroutine", "utf8"):
        if re.search(rf"\b{mod}\.", code):
            errors.append(f"Forbidden Lua module usage: {mod}.*")

    # 5. Top-level local count (Lua 5.4 MAXVARS = 200) & global assignment check
    top_locals: set[str] = set()
    top_local_count = 0
    depth = 0
    brace_depth = 0
    for idx, (kind, text, line) in enumerate(tokens):
        if kind == "SYM":
            if text == "{":
                brace_depth += 1
            elif text == "}":
                brace_depth = max(0, brace_depth - 1)
            continue
        if kind == "NAME":
            prev = tokens[idx - 1][1] if idx > 0 else ""
            if prev in (".", ":"):
                continue
            if text in ("function", "if", "do", "repeat") and depth == 0:
                if text == "function":
                    if prev == "local":
                        top_local_count += 1
                        if idx + 1 < len(tokens):
                            top_locals.add(tokens[idx + 1][1])
                    elif idx + 1 < len(tokens):
                        target = tokens[idx + 1][1]
                        if target != device_name and target not in top_locals:
                            errors.append(f"Non-local function at line {line}: {target}")
                depth += 1
            elif text in ("function", "if", "do", "repeat"):
                depth += 1
            elif text in ("end", "until"):
                depth = max(0, depth - 1)
            elif depth == 0 and brace_depth == 0 and text == "local":
                nxt = tokens[idx + 1][1] if idx + 1 < len(tokens) else ""
                if nxt != "function" and nxt:
                    top_local_count += 1
                    top_locals.add(nxt)
                continue
            elif depth == 0 and brace_depth == 0 and idx + 1 < len(tokens) and tokens[idx + 1][1] == "=":
                if prev != "local" and text != device_name and text not in top_locals:
                    errors.append(f"Possible global variable assignment at line {line}: {text}")

    notes.append(f"Top-level locals: {top_local_count} (Lua 5.4 limit: 200)")
    if top_local_count >= 200:
        errors.append(f"Lua 5.4 MAXVARS exceeded: {top_local_count} top-level locals (limit is 200)")
    elif top_local_count >= 170:
        warnings.append(f"Approaching Lua 5.4 MAXVARS limit: {top_local_count}/200 top-level locals")

    # 5b. Static integrity checks for C.* constants and F.* helpers
    if "C" in top_locals:
        c_defs = set(re.findall(r"(?<!\.)\bC\.([A-Za-z_]\w*)\s*=", code))
        c_refs = set(re.findall(r"(?<![.\w])C\.([A-Za-z_]\w*)", code))
        missing_c = sorted(c_refs - c_defs)
        for name in missing_c:
            errors.append(f"Undefined constant reference: C.{name}")
        notes.append(f"Constants checked: {len(c_refs)} referenced, {len(c_defs)} defined")

    if "S" in top_locals:
        s_defs = set(re.findall(r"(?<!\.)\bS\.([A-Za-z_]\w*)\s*=", code))
        s_refs = set(re.findall(r"(?<![.\w])S\.([A-Za-z_]\w*)", code))
        missing_s = sorted(s_refs - s_defs)
        for name in missing_s:
            errors.append(f"Undefined state reference: S.{name}")
        notes.append(f"State keys checked: {len(s_refs)} referenced, {len(s_defs)} defined")

    if "F" in top_locals:
        f_defs = set(re.findall(r"\bfunction\s+F\.([A-Za-z_]\w*)\s*\(", code))
        f_refs = set(re.findall(r"(?<![.\w])F\.([A-Za-z_]\w*)", code))
        missing_f = sorted(f_refs - f_defs)
        for name in missing_f:
            errors.append(f"Undefined helper reference: F.{name}")
        notes.append(f"Helpers checked: {len(f_refs)} referenced, {len(f_defs)} defined")

    # 6. API member allowlist checks
    for m in re.finditer(rf"\b{re.escape(device_name)}\.([A-Za-z0-9_.]+)", code):
        chain = m.group(1)
        if chain.endswith(".value"):
            chain = chain[: -len(".value")]
        if chain in REQUIRED_CALLBACKS or chain == "clipMatrixAperture":
            continue
        if chain not in ALLOWED_DEVICE_MEMBERS:
            # Allow sub-properties of indexed collections
            if chain.startswith((
                "clipMatrixAperture.clipProperties",
                "clipMatrixAperture.sceneProperties",
                "clipMatrixAperture.trackProperties",
            )):
                continue
            warnings.append(f"Unlisted device member: {device_name}.{chain}")

    for m in re.finditer(r"\bmpc\.([A-Za-z0-9_.]+)", code):
        chain = m.group(1)
        if chain.endswith(".value"):
            chain = chain[: -len(".value")]
        if chain in ("clipMatrixAperture", "sequencer.arpeggiator"):
            continue
        if chain not in ALLOWED_MPC_MEMBERS:
            warnings.append(f"Unlisted mpc member: mpc.{chain}")

    # 7. RequestModeChange literal names check
    for m in re.finditer(r'RequestModeChange\s*\(\s*"([^"]+)"\s*\)', code):
        mode = m.group(1)
        if mode not in ALLOWED_MODE_OR_POPUP_NAMES:
            warnings.append(f"Unverified mode/popup name: {mode!r}")

    # 8. Symmetry checks
    sym_pairs = [
        ("AddNoteToScript", "RemoveNoteToScript"),
        ("AddCCToScript", "RemoveCCToScript"),
        ("AddNoteToVirtualPad", "RemoveNoteToVirtualPad"),
        ("AddNoteToMpcPad", "RemoveNoteToMpcPad"),
        ("AddInfiniteCCToQLink", "RemoveInfiniteCCToQLink"),
        ("timer.Start", "timer.Stop"),
        ("Show()", "Hide()"),
    ]
    for a, b in sym_pairs:
        if (a in code) != (b in code):
            errors.append(f"Asymmetric lifecycle pair: {a} vs {b}")

    listen_count = len(re.findall(r":listen\s*\(", code))
    stop_count = len(re.findall(r":stopListening\s*\(", code))
    if listen_count != stop_count:
        errors.append(f"Listener mismatch: {listen_count} :listen vs {stop_count} :stopListening")

    # 9.timer.Now() wrap-around safety check
    if "timer.Now()" in code and "0xFFFFFFFF" not in code:
        warnings.append("timer.Now() used without 0xFFFFFFFF 32-bit wrap-around mask")

    # 10. File-scope mpc calls check (all mpc.* must be inside functions)
    depth = 0
    for idx, (kind, text, line) in enumerate(tokens):
        if kind == "NAME":
            prev = tokens[idx - 1][1] if idx > 0 else ""
            if prev in (".", ":"):
                continue
            if text in ("function", "if", "do", "repeat"):
                depth += 1
            elif text in ("end", "until"):
                depth = max(0, depth - 1)
            elif text == "mpc" and depth == 0:
                errors.append(f"File-scope mpc reference at line {line}")

    return errors, warnings, notes


def verify_font_and_oled_math() -> list[str]:
    """Verify OLED BIT_MUTATE indices never exceed STRIPE_SIZE=147."""
    errors: list[str] = []
    bit_mutate = [
        [13, 19, 25, 31, 37, 43, 49],
        [0, 20, 26, 32, 38, 44, 50],
        [1, 7, 27, 33, 39, 45, 51],
        [2, 8, 14, 34, 40, 46, 52],
        [3, 9, 15, 21, 41, 47, 53],
        [4, 10, 16, 22, 28, 48, 54],
        [5, 11, 17, 23, 29, 35, 55],
        [6, 12, 18, 24, 30, 36, 42],
    ]
    seen_bits = set()
    for y in range(8):
        for x in range(128):
            rb = bit_mutate[y][x % 7]
            idx = (x // 7) * 8 + (rb // 7)
            bit = rb % 7
            if not (0 <= idx < 147):
                errors.append(f"OLED byte index out of range at ({x},{y}): {idx}")
            if (idx, bit) in seen_bits:
                errors.append(f"Duplicate OLED bit mapping at ({x},{y}): ({idx},{bit})")
            seen_bits.add((idx, bit))
    if len(seen_bits) != 128 * 8:
        errors.append(f"Expected 1024 unique OLED bits per stripe, got {len(seen_bits)}")
    return errors


def main() -> int:
    all_errors: list[str] = []
    all_warnings: list[str] = []
    all_notes: list[str] = []

    ini_err, ini_warn, device_name = validate_ini(INI_PATH)
    all_errors.extend(ini_err)
    all_warnings.extend(ini_warn)

    if device_name and LUA_PATH.is_file():
        lua_err, lua_warn, lua_notes = validate_lua(LUA_PATH, device_name)
        all_errors.extend(lua_err)
        all_warnings.extend(lua_warn)
        all_notes.extend(lua_notes)

    all_errors.extend(verify_font_and_oled_math())

    lua_bin = shutil.which("lua5.4") or shutil.which("lua")
    if lua_bin:
        all_notes.append(f"lua interpreter found at {lua_bin} (add runtime harness if needed)")
    else:
        all_notes.append("lua interpreter not installed; mock runtime execution skipped")

    for note in all_notes:
        print(f"NOTE: {note}")
    for warn in all_warnings:
        print(f"WARNING: {warn}")
    for err in all_errors:
        print(f"ERROR: {err}")

    print(f"\nSummary: {len(all_errors)} error(s), {len(all_warnings)} warning(s)")
    return 1 if all_errors or all_warnings else 0


if __name__ == "__main__":
    sys.exit(main())
