#!/usr/bin/env python3
"""Host integration test for native/clipbridge_lua_host.so against a mock Clip Bridge v2 socket."""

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


def wait_for_snap(snap_path: Path, predicate, timeout: float = 3.0) -> str:
    deadline = time.monotonic() + timeout
    last = ""
    while time.monotonic() < deadline:
        if snap_path.exists():
            txt = snap_path.read_text(encoding="utf-8")
            last = txt
            if predicate(txt):
                return txt
        time.sleep(0.05)
    raise AssertionError(f"Timed out waiting for snapshot condition; last={last!r}")


def main() -> int:
    assert SO_PATH.exists(), f"Missing {SO_PATH}; run ./build.sh host first"
    lib = ctypes.CDLL(str(SO_PATH))
    lib.fire_cb_start.argtypes = [ctypes.c_void_p]
    lib.fire_cb_stop.argtypes = [ctypes.c_void_p]
    lib.fire_cb_poll.argtypes = [ctypes.c_void_p]
    lib.fire_cb_cmd.argtypes = [ctypes.c_void_p]

    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        sock_path = tmp_path / "mpc-ext.sock"
        snap_path = tmp_path / "akaifire_cb_snap.txt"
        cmd_path = tmp_path / "akaifire_cb_cmd.txt"

        os.environ["MPC_EXT_SOCK"] = str(sock_path)
        os.environ["FIRE_CB_TMPDIR"] = str(tmp_path)

        # 1. Offline behavior when socket does not exist
        lib.fire_cb_start(None)
        try:
            offline = wait_for_snap(snap_path, lambda s: s.startswith("V1,") and ",0,0,0,-1,-1,0,0" in s)
            assert not any(c.isspace() for c in offline), f"Whitespace in snapshot: {offline!r}"
            print("[pass] offline ready=0 snapshot:", offline)

            # 2. Bring mock server online and trigger SYNC
            srv = MockClipBridgeServer(sock_path)
            srv.start()
            try:
                cmd_path.write_text("ACTIVE,1", encoding="utf-8")
                lib.fire_cb_cmd(None)
                time.sleep(0.05)
                cmd_path.write_text("SYNC,1", encoding="utf-8")
                lib.fire_cb_cmd(None)

                online = wait_for_snap(
                    snap_path,
                    lambda s: ",1,1,42," in s and ";36,0,110,200,100;" in s,
                    timeout=4.0,
                )
                assert not any(c.isspace() for c in online), f"Whitespace in snapshot: {online!r}"
                assert ";38,480,102,200,100" in online, online
                print("[pass] hydrated snapshot:", online)

                # 3. REPLACE kick lane (note 36) with epoch guard
                cmd_path.write_text(
                    "REPLACE,2,0,1,36,0,3840,42,2;36,0,127,204,100;36,1920,100,204,75",
                    encoding="utf-8",
                )
                lib.fire_cb_cmd(None)

                after = wait_for_snap(
                    snap_path,
                    lambda s: s.split(";", 1)[0].split(",")[2] == "2" and ";36,1920,100,204,75" in s,
                    timeout=3.0,
                )
                assert "if_epoch=42" in srv.replace_headers[0], srv.replace_headers
                assert ";36,960," not in after, after
                assert ";38,480,102,200,100" in after, after
                print("[pass] replace + refresh snapshot:", after)
                print("[pass] server received header:", srv.replace_headers[0])
            finally:
                srv.stop()
        finally:
            lib.fire_cb_stop(None)
            assert not snap_path.exists(), "fire_cb_stop should clean snap file"
            assert not cmd_path.exists(), "fire_cb_stop should clean cmd file"
            print("[pass] clean shutdown & IPC cleanup")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
