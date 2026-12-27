#!/usr/bin/env python3
"""Host integration test for native/clipbridge_lua_host.so zero-symbol IPC against a mock Clip Bridge v2 socket."""

from __future__ import annotations

import ctypes
import os
import socket
import tempfile
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SO_PATH = ROOT / "clipbridge_lua_host.so"

RX_ARGS = ("0", "1", "2", "3", "4", "5", "6", "7", "8", "9", ",", ";", "-", "V")


class MockClipBridgeServer:
    def __init__(self, sock_path: Path):
        self.sock_path = sock_path
        self.stop_ev = threading.Event()
        self.lock = threading.Lock()
        self.epoch = 42
        self.rev = 1
        self.sel_col = 0
        self.sel_row = 1
        self.clip_len = 3840
        self.notes = [
            (36, 0, 110, 200, 100),
            (36, 960, 96, 200, 80),
            (38, 480, 102, 200, 100),
        ]
        self.replace_headers: list[str] = []
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.bind(str(sock_path))
        self.sock.listen(4)
        self.sock.settimeout(0.2)
        self.thread = threading.Thread(target=self._serve, daemon=True)

    def start(self) -> None:
        self.thread.start()

    def stop(self) -> None:
        self.stop_ev.set()
        self.thread.join(timeout=2.0)
        self.sock.close()
        if self.sock_path.exists():
            self.sock_path.unlink()

    def _serve(self) -> None:
        while not self.stop_ev.is_set():
            try:
                conn, _ = self.sock.accept()
            except socket.timeout:
                continue
            except OSError:
                break
            conn.settimeout(0.2)
            buf = b""
            try:
                while not self.stop_ev.is_set():
                    try:
                        chunk = conn.recv(4096)
                    except socket.timeout:
                        continue
                    if not chunk:
                        break
                    buf += chunk
                    while b"\n" in buf:
                        raw, buf = buf.split(b"\n", 1)
                        line = raw.decode("utf-8").strip()
                        if not line:
                            continue
                        if line == "HELLO":
                            with self.lock:
                                resp = (
                                    f"OK proto=2 fw=3.11.0.12 caps=native_clips_rw,tracks,epoch,set_len "
                                    f"epoch={self.epoch} rev={self.rev} ready=1 cols=4 rows=4 "
                                    f"sel_col={self.sel_col} sel_row={self.sel_row} seq_mode=0\n"
                                )
                            conn.sendall(resp.encode())
                        elif line == "LIST":
                            with self.lock:
                                resp = (
                                    f"CLIP col={self.sel_col} row={self.sel_row} state=2 "
                                    f"notes={len(self.notes)} len={self.clip_len} sel=1\n"
                                    "END count=1\n"
                                )
                            conn.sendall(resp.encode())
                        elif line.startswith("READ "):
                            with self.lock:
                                lines = [
                                    f"NOTE tick={t} note={n} vel={v} len={l} prob={p}"
                                    for (n, t, v, l, p) in self.notes
                                ]
                                lines.append(f"END count={len(self.notes)}")
                            conn.sendall(("\n".join(lines) + "\n").encode())
                        elif line.startswith("REPLACE "):
                            parts = line.split()
                            del_note = int(parts[3])
                            t0 = int(parts[4])
                            t1 = int(parts[5])
                            add_n = int(parts[6])
                            self.replace_headers.append(line)
                            new_notes = []
                            while len(new_notes) < add_n:
                                while b"\n" not in buf:
                                    more = conn.recv(4096)
                                    if not more:
                                        raise ConnectionError("EOF during REPLACE")
                                    buf += more
                                nraw, buf = buf.split(b"\n", 1)
                                np = nraw.decode().strip().split()
                                new_notes.append((int(np[0]), int(np[1]), int(np[2]), int(np[3]), int(np[4])))
                            with self.lock:
                                kept = [
                                    nt for nt in self.notes
                                    if not ((del_note == -1 or nt[0] == del_note) and t0 <= nt[1] < t1)
                                ]
                                removed = len(self.notes) - len(kept)
                                self.notes = kept + new_notes
                                self.rev += 1
                            conn.sendall(f"OK removed={removed} added={len(new_notes)}\n".encode())
                        else:
                            conn.sendall(b"ERR unknown_cmd\n")
            except (OSError, ConnectionError):
                pass
            finally:
                conn.close()


def bind_lib(lib: ctypes.CDLL):
    names = [
        "fire_cb_start", "fire_cb_stop", "fire_cb_is_first_load",
        "fire_cb_midi_clear", "fire_cb_midi_begin", "fire_cb_midi_rx",
        "fire_cb_rx_begin", "fire_cb_rx",
        "fire_cb_t0", "fire_cb_t1", "fire_cb_t2", "fire_cb_t3", "fire_cb_t4",
        "fire_cb_t5", "fire_cb_t6", "fire_cb_t7", "fire_cb_t8", "fire_cb_t9",
        "fire_cb_tc", "fire_cb_ts", "fire_cb_tm",
        "fire_cb_tR", "fire_cb_tS", "fire_cb_tA", "fire_cb_tE",
    ]
    funcs = {}
    for n in names:
        fn = getattr(lib, n)
        fn.argtypes = [ctypes.c_void_p]
        fn.restype = ctypes.c_int
        funcs[n] = fn
    return funcs


def send_cmd(funcs, cmd: str) -> None:
    if cmd.startswith("REPLACE"):
        funcs["fire_cb_tR"](None)
        rest = cmd[7:]
    elif cmd.startswith("SYNC"):
        funcs["fire_cb_tS"](None)
        rest = cmd[4:]
    elif cmd.startswith("ACTIVE"):
        funcs["fire_cb_tA"](None)
        rest = cmd[6:]
    else:
        raise ValueError(f"Unsupported cmd prefix: {cmd!r}")
    ch_map = {str(d): f"fire_cb_t{d}" for d in range(10)}
    ch_map[","] = "fire_cb_tc"
    ch_map[";"] = "fire_cb_ts"
    ch_map["-"] = "fire_cb_tm"
    for ch in rest:
        funcs[ch_map[ch]](None)
    funcs["fire_cb_tE"](None)


def poll_rx(funcs) -> str | None:
    if funcs["fire_cb_rx_begin"](None) != 1:
        return None
    out = []
    while True:
        rc = funcs["fire_cb_rx"](None)
        if rc == 0:
            break
        assert 1 <= rc <= len(RX_ARGS), f"Unexpected rx return code: {rc}"
        out.append(RX_ARGS[len(RX_ARGS) - rc])
    return "".join(out)


def wait_for_rx(funcs, predicate, timeout: float = 3.5) -> str:
    deadline = time.monotonic() + timeout
    last = ""
    while time.monotonic() < deadline:
        snap = poll_rx(funcs)
        if snap is not None:
            last = snap
            if predicate(snap):
                return snap
        time.sleep(0.05)
    raise AssertionError(f"Timed out waiting for rx snapshot condition; last={last!r}")


def main() -> int:
    assert SO_PATH.exists(), f"Missing {SO_PATH}; run ./build.sh host first"
    funcs = bind_lib(ctypes.CDLL(str(SO_PATH)))

    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        sock_path = tmp_path / "mpc-ext.sock"
        snap_path = tmp_path / "akaifire_cb_snap.txt"

        os.environ["MPC_EXT_SOCK"] = str(sock_path)
        os.environ["FIRE_CB_TMPDIR"] = str(tmp_path)

        funcs["fire_cb_start"](None)
        try:
            assert funcs["fire_cb_is_first_load"](None) == 1, "expected first load == 1"
            assert funcs["fire_cb_midi_clear"](None) == 0, "expected midi_clear == 0"
            assert funcs["fire_cb_midi_begin"](None) == 0, "expected idle midi_begin == 0"
            print("[pass] first load detected (is_first_load=1) + idle ALSA MIDI tap OK")
            offline = wait_for_rx(funcs, lambda s: s.startswith("V1,") and ",0,0,0,-1,-1,0,0" in s)
            assert offline == snap_path.read_text(encoding="utf-8"), (offline, snap_path.read_text())
            print("[pass] offline ready=0 rx stream:", offline)

            srv = MockClipBridgeServer(sock_path)
            srv.start()
            try:
                send_cmd(funcs, "ACTIVE,1")
                time.sleep(0.05)
                send_cmd(funcs, "SYNC,1")

                online = wait_for_rx(
                    funcs,
                    lambda s: ",1,1,42," in s and ";36,0,110,200,100;" in s,
                    timeout=4.0,
                )
                assert ";38,480,102,200,100" in online, online
                assert online == snap_path.read_text(encoding="utf-8")
                print("[pass] hydrated rx stream:", online)

                send_cmd(funcs, "REPLACE,2,0,1,36,0,3840,42,2;36,0,127,204,100;36,1920,100,204,75")

                after = wait_for_rx(
                    funcs,
                    lambda s: s.split(";", 1)[0].split(",")[2] == "2" and ";36,1920,100,204,75" in s,
                    timeout=3.0,
                )
                assert "if_epoch=42" in srv.replace_headers[0], srv.replace_headers
                assert ";36,960," not in after, after
                assert ";38,480,102,200,100" in after, after
                print("[pass] replace + refresh rx stream:", after)
                print("[pass] server received header:", srv.replace_headers[0])

                # Reload regression 1: fire_cb_start() called again without fire_cb_stop()
                funcs["fire_cb_start"](None)
                assert funcs["fire_cb_is_first_load"](None) == 0, "expected reload without stop is_first_load == 0"
                reloaded_nostop = wait_for_rx(
                    funcs,
                    lambda s: ",1,42," in s and ";36,1920,100,204,75" in s,
                    timeout=3.0,
                )
                print("[pass] reload without stop (is_first_load=0) rx stream:", reloaded_nostop)

                # Reload regression 2: stop + restart on unchanged server state
                funcs["fire_cb_stop"](None)
                funcs["fire_cb_start"](None)
                assert funcs["fire_cb_is_first_load"](None) == 0, "expected reload after stop is_first_load == 0"
                reloaded_after_stop = wait_for_rx(
                    funcs,
                    lambda s: ",1,42," in s and ";36,1920,100,204,75" in s,
                    timeout=4.0,
                )
                print("[pass] reload after stop (is_first_load=0) rx stream:", reloaded_after_stop)
            finally:
                srv.stop()
        finally:
            funcs["fire_cb_stop"](None)
            assert not snap_path.exists(), "fire_cb_stop should clean snap file"
            print("[pass] clean shutdown & IPC cleanup")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
