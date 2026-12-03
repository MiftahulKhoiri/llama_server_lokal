#!/usr/bin/env python3
"""Kontrol jarak jauh llama-server — supaya aplikasi di mesin lain (mis. Coding_server di Pi 3) bisa mengatur
ukuran konteks model di llama-server ini (Pi 5) tanpa SSH.

Yang bisa dilakukan HANYA mengelola file preset router (MODELS_PRESET di config.env):
  GET  /health                 tanpa token: {"ok": true}
  GET  /preset                 isi file preset + diagnosis (router memakai preset? CTX_SIZE mengalahkan preset?)
  PUT  /preset {"content": …}  tulis file preset, lalu router membacanya ulang (GET /models?reload=1, tanpa restart)

Semua selain /health wajib header "Authorization: Bearer <CONTROL_TOKEN>" (lihat: llama-lokal token).
Isi preset dibatasi kunci ukuran konteks (c / ctx-size) agar token ini tidak bisa dipakai menjalankan argumen lain.
Hanya pustaka standar Python 3; dijalankan oleh service user `llama-control` atau `llama-lokal start`.
"""
from __future__ import annotations

import configparser
import hmac
import json
import os
import shlex
import sys
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CONFIG = Path(os.environ.get("LLAMA_LOKAL_CONFIG") or ROOT / "config.env")
MAX_BODY = 256 * 1024
CTX_KEYS = {"c", "ctx-size"}
CTX_MIN, CTX_MAX = 512, 262144


def load_config() -> dict[str, str]:
    """config.env (format KUNCI=nilai, nilai di-quote gaya bash %q)."""
    out: dict[str, str] = {}
    try:
        lines = CONFIG.read_text(encoding="utf-8").splitlines()
    except OSError:
        return out
    for line in lines:
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, val = line.split("=", 1)
        try:
            parts = shlex.split(val)
        except ValueError:
            parts = [val]
        out[key.strip()] = os.path.expandvars(parts[0]) if parts else ""
    return out


def preset_path(cfg: dict) -> Path | None:
    p = cfg.get("MODELS_PRESET") or ""
    return Path(p).expanduser() if p else None


def router_cmdline(port: str) -> list[str] | None:
    """Argumen proses llama-server router di port ini (dari /proc)."""
    for d in Path("/proc").iterdir():
        if not d.name.isdigit():
            continue
        try:
            cmd = (d / "cmdline").read_bytes().split(b"\0")
        except OSError:
            continue
        cmd = [c.decode(errors="replace") for c in cmd if c]
        if not cmd or "llama-server" not in os.path.basename(cmd[0]) or "--models-dir" not in cmd:
            continue
        if "--port" in cmd[:-1] and cmd[cmd.index("--port") + 1] != port:
            continue
        return cmd
    return None


def validate(content: str) -> None:
    """Hanya [section] + kunci ukuran konteks (dan 'version' di atas). Melempar ValueError bila tidak valid."""
    cp = configparser.ConfigParser(inline_comment_prefixes=(";", "#"), strict=True, interpolation=None)
    cp.read_string("[__top__]\n" + content)
    for name in cp.sections():
        if "\n" in name or "]" in name:
            raise ValueError(f"nama section tidak valid: {name!r}")
        for key, val in cp[name].items():
            if name == "__top__":
                if key != "version":
                    raise ValueError(f"kunci di luar section tidak diizinkan: {key}")
                continue
            if key not in CTX_KEYS:
                raise ValueError(f"kunci tidak diizinkan: {key} (hanya ukuran konteks: c / ctx-size)")
            if not val.strip().isdigit() or not CTX_MIN <= int(val) <= CTX_MAX:
                raise ValueError(f"ukuran konteks tidak valid untuk [{name}]: {val}")


def router_reload(cfg: dict) -> tuple[bool, str]:
    url = f"http://127.0.0.1:{cfg.get('PORT') or '8080'}/models?reload=1"
    req = urllib.request.Request(url)
    if cfg.get("API_KEY"):
        req.add_header("Authorization", f"Bearer {cfg['API_KEY']}")
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return True, f"HTTP {r.status}"
    except urllib.error.HTTPError as e:
        return False, f"llama-server menjawab HTTP {e.code}"
    except OSError as e:
        return False, f"llama-server tidak bisa dihubungi: {e}"


def state(cfg: dict) -> dict:
    path = preset_path(cfg)
    port = cfg.get("PORT") or "8080"
    cmd = router_cmdline(port)
    used = cmd[cmd.index("--models-preset") + 1] if cmd and "--models-preset" in cmd[:-1] else None
    cli_ctx = None
    if cmd:
        for flag in ("-c", "--ctx-size"):
            if flag in cmd[:-1]:
                cli_ctx = cmd[cmd.index(flag) + 1]
    problems = []
    if path is None:
        problems.append("MODELS_PRESET kosong di config.env Llama_server_lokal. Jalankan ulang ./install.sh "
                        "(jawab y untuk kontrol jarak jauh) lalu llama-lokal restart.")
    if cmd is None:
        problems.append(f"llama-server router tidak berjalan di port {port}. Jalankan: llama-lokal start")
    elif path is not None and used != str(path):
        problems.append("llama-server belum memakai file preset ini. Jalankan: llama-lokal restart")
    if cli_ctx:
        problems.append(f"llama-server dijalankan dengan -c {cli_ctx} yang MENGALAHKAN preset. Kosongkan CTX_SIZE "
                        "di config.env lalu: llama-lokal restart")
    content = ""
    if path is not None and path.is_file():
        content = path.read_text(encoding="utf-8")
    return {"path": str(path) if path else None, "content": content, "router_running": cmd is not None,
            "preset_active": bool(path) and used == str(path), "cli_ctx": cli_ctx, "problems": problems,
            "hostname": os.uname().nodename}


class Handler(BaseHTTPRequestHandler):
    server_version = "llama-lokal-control/1"

    def log_message(self, fmt, *args):  # ringkas ke stderr (journal)
        sys.stderr.write("[control] %s %s\n" % (self.address_string(), fmt % args))

    def _send(self, code: int, data: dict) -> None:
        body = json.dumps(data).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _authorized(self, cfg: dict) -> bool:
        token = cfg.get("CONTROL_TOKEN") or ""
        if not token:
            self._send(503, {"error": "CONTROL_TOKEN belum diatur di config.env (jalankan ./install.sh)"})
            return False
        got = self.headers.get("Authorization", "")
        if not hmac.compare_digest(got.encode(), f"Bearer {token}".encode()):
            self._send(401, {"error": "token salah atau tidak ada"})
            return False
        return True

    def do_GET(self):
        if self.path == "/health":
            return self._send(200, {"ok": True})
        cfg = load_config()
        if self.path != "/preset":
            return self._send(404, {"error": "tidak ditemukan"})
        if self._authorized(cfg):
            self._send(200, state(cfg))

    def do_PUT(self):
        cfg = load_config()
        if self.path != "/preset":
            return self._send(404, {"error": "tidak ditemukan"})
        if not self._authorized(cfg):
            return
        n = int(self.headers.get("Content-Length") or 0)
        if n <= 0 or n > MAX_BODY:
            return self._send(413, {"error": "isi permintaan kosong atau terlalu besar"})
        try:
            content = json.loads(self.rfile.read(n))["content"]
            if not isinstance(content, str):
                raise ValueError("content harus teks")
            validate(content)
        except (ValueError, KeyError, configparser.Error) as e:
            return self._send(400, {"error": f"preset tidak valid: {e}"})
        path = preset_path(cfg)
        if path is None:
            return self._send(409, {"error": "MODELS_PRESET kosong di config.env Llama_server_lokal"})
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix(".tmp")
        tmp.write_text(content, encoding="utf-8")
        os.replace(tmp, path)
        ok, msg = router_reload(cfg)
        out = state(cfg)
        out.update(reloaded=ok, reload_message=msg)
        self._send(200, out)


def main() -> None:
    cfg = load_config()
    host = cfg.get("CONTROL_HOST") or cfg.get("HOST") or "127.0.0.1"
    port = int(cfg.get("CONTROL_PORT") or int(cfg.get("PORT") or 8080) + 1)
    if not cfg.get("CONTROL_TOKEN"):
        print("PERINGATAN: CONTROL_TOKEN kosong; semua permintaan selain /health ditolak", file=sys.stderr)
    srv = ThreadingHTTPServer((host, port), Handler)
    print(f"[control] mendengar di {host}:{port}, preset: {cfg.get('MODELS_PRESET') or '-'}", file=sys.stderr)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
