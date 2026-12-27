#!/usr/bin/env python3
"""
D-OBS Controller — Standalone Python 3 Media & Discovery Helper
Zero external dependencies. Run on your OBS PC if you don't want to run Node.js.

Usage:
  python3 obs-media-helper.py [--port 8081] [--media-dir ./obs_media]
"""

import argparse
import concurrent.futures
import hashlib
import json
import mimetypes
import os
import re
import socket
import time
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlparse

ALLOWED_EXT = {
    ".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".svg", ".avif",
    ".mp4", ".webm", ".mov", ".mkv", ".avi", ".m4v",
    ".mp3", ".wav", ".ogg", ".m4a",
}
IMAGE_EXT = {".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".svg", ".avif"}
VIDEO_EXT = {".mp4", ".webm", ".mov", ".mkv", ".avi", ".m4v"}


def get_lan_ip():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.255.255.255", 1))
        ip = s.getsockname()[0]
    except Exception:
        ip = "127.0.0.1"
    finally:
        s.close()
    return ip


def sanitize_name(name: str) -> str:
    base = os.path.basename(name or "upload.bin")
    stem, ext = os.path.splitext(base)
    stem = re.sub(r"[^a-zA-Z0-9._-]+", "_", stem).strip("_")[:64] or "media"
    ext = ext.lower() if ext.lower() in ALLOWED_EXT else ""
    return f"{stem}-{int(time.time())}{ext}"


def tcp_open(ip: str, port: int, timeout: float = 0.25):
    t0 = time.time()
    try:
        with socket.create_connection((ip, port), timeout=timeout):
            return int((time.time() - t0) * 1000)
    except Exception:
        return None


def discover(port: int = 4455, subnet: str | None = None):
    if not subnet:
        ip = get_lan_ip()
        parts = ip.split(".")
        subnet = ".".join(parts[:3]) if len(parts) == 4 else "192.168.1"
    targets = ["127.0.0.1"] + [f"{subnet}.{i}" for i in range(1, 255)]
    found = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=48) as ex:
        futs = {ex.submit(tcp_open, ip, port): ip for ip in targets}
        for f in concurrent.futures.as_completed(futs):
            lat = f.result()
            ip = futs[f]
            if lat is not None:
                found.append({
                    "host": ip,
                    "port": port,
                    "name": socket.gethostname() if ip == "127.0.0.1" else ip,
                    "latencyMs": lat,
                    "obsStudioVersion": "Detected",
                    "obsWebSocketVersion": "5.x",
                    "authRequired": False,
                    "discoveryMethod": "LAN Scan",
                })
    found.sort(key=lambda x: x["latencyMs"])
    return {"servers": found, "scannedSubnets": [f"{subnet}.0/24"], "port": port}


def make_handler(media_dir: Path, port: int):
    index_file = media_dir / ".index.json"

    def load_index():
        if index_file.exists():
            try:
                return json.loads(index_file.read_text("utf-8"))
            except Exception:
                pass
        return []

    def save_index(items):
        index_file.write_text(json.dumps(items, indent=2), "utf-8")

    class Handler(BaseHTTPRequestHandler):
        def _cors(self):
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, DELETE, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type, X-Filename, Range")

        def _json(self, status, payload):
            body = json.dumps(payload).encode("utf-8")
            self.send_response(status)
            self._cors()
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def _base_url(self):
            host = self.headers.get("Host") or f"{get_lan_ip()}:{port}"
            return f"http://{host}"

        def do_OPTIONS(self):
            self.send_response(204)
            self._cors()
            self.end_headers()

        def do_GET(self):
            parsed = urlparse(self.path)
            path = unquote(parsed.path)
            qs = parse_qs(parsed.query)

            if path == "/api/info":
                ip = get_lan_ip()
                return self._json(200, {
                    "ok": True,
                    "service": "d-obs-controller-python-helper",
                    "hostname": socket.gethostname(),
                    "primaryIp": ip,
                    "baseUrl": f"http://{ip}:{port}",
                    "mediaDir": str(media_dir),
                    "defaultObsPort": 4455,
                })

            if path == "/api/discover":
                p = int(qs.get("port", ["4455"])[0])
                sub = qs.get("subnet", [None])[0]
                return self._json(200, discover(p, sub))

            if path == "/api/media":
                base = self._base_url()
                items = []
                meta_map = {m["filename"]: m for m in load_index()}
                for f in sorted(media_dir.iterdir(), key=lambda x: x.stat().st_mtime, reverse=True):
                    if f.name.startswith(".") or not f.is_file():
                        continue
                    ext = f.suffix.lower()
                    meta = meta_map.get(f.name, {})
                    items.append({
                        "id": meta.get("id") or hashlib.sha1(f.name.encode()).hexdigest()[:12],
                        "filename": f.name,
                        "originalName": meta.get("originalName", f.name),
                        "kind": "image" if ext in IMAGE_EXT else "video" if ext in VIDEO_EXT else "audio",
                        "mimeType": mimetypes.guess_type(f.name)[0] or "application/octet-stream",
                        "size": f.stat().st_size,
                        "uploadedAt": meta.get("uploadedAt") or datetime.fromtimestamp(f.stat().st_mtime, timezone.utc).isoformat(),
                        "localPath": str(f.resolve()),
                        "httpUrl": f"{base}/media/{f.name}",
                    })
                return self._json(200, {"mediaDir": str(media_dir), "items": items})

            if path.startswith("/media/"):
                name = os.path.basename(path[len("/media/"):])
                target = (media_dir / name).resolve()
                if not str(target).startswith(str(media_dir.resolve())) or not target.is_file():
                    self.send_response(404)
                    self.end_headers()
                    return
                data = target.read_bytes()
                ctype = mimetypes.guess_type(target.name)[0] or "application/octet-stream"
                self.send_response(200)
                self._cors()
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(data)))
                self.send_header("Accept-Ranges", "bytes")
                self.end_headers()
                self.wfile.write(data)
                return

            self._json(404, {"error": "Not found"})

        def do_POST(self):
            parsed = urlparse(self.path)
            if unquote(parsed.path) != "/api/media/upload":
                return self._json(404, {"error": "Not found"})
            raw_name = unquote(self.headers.get("X-Filename") or "upload.png")
            safe_name = sanitize_name(raw_name)
            ext = os.path.splitext(safe_name)[1].lower()
            if ext not in ALLOWED_EXT:
                return self._json(400, {"error": f"Unsupported file extension: {ext}"})
            length = int(self.headers.get("Content-Length", "0"))
            dest = (media_dir / safe_name).resolve()
            remaining = length
            with open(dest, "wb") as out:
                while remaining > 0:
                    chunk = self.rfile.read(min(65536, remaining))
                    if not chunk:
                        break
                    out.write(chunk)
                    remaining -= len(chunk)
            rec = {
                "id": hashlib.sha1(safe_name.encode()).hexdigest()[:12],
                "filename": safe_name,
                "originalName": raw_name,
                "kind": "image" if ext in IMAGE_EXT else "video" if ext in VIDEO_EXT else "audio",
                "mimeType": mimetypes.guess_type(safe_name)[0] or "application/octet-stream",
                "size": dest.stat().st_size,
                "uploadedAt": datetime.now(timezone.utc).isoformat(),
                "localPath": str(dest),
                "httpUrl": f"{self._base_url()}/media/{safe_name}",
            }
            items = [i for i in load_index() if i.get("filename") != safe_name]
            items.insert(0, rec)
            save_index(items)
            return self._json(201, {"item": rec})

        def do_DELETE(self):
            parsed = urlparse(self.path)
            path = unquote(parsed.path)
            if not path.startswith("/api/media/"):
                return self._json(404, {"error": "Not found"})
            name = os.path.basename(path[len("/api/media/"):])
            target = (media_dir / name).resolve()
            if target.exists():
                target.unlink()
            items = [i for i in load_index() if i.get("filename") != name]
            save_index(items)
            return self._json(200, {"deleted": name})

        def log_message(self, fmt, *args):
            print(f"[obs-helper] {fmt % args}")

    return Handler


def main():
    parser = argparse.ArgumentParser(description="D-OBS Controller Python Media & Discovery Helper")
    parser.add_argument("--port", type=int, default=8081)
    parser.add_argument("--media-dir", default="./obs_media")
    args = parser.parse_args()

    media_dir = Path(args.media_dir).resolve()
    media_dir.mkdir(parents=True, exist_ok=True)
    ip = get_lan_ip()
    print(f"OBS Media Helper running at http://{ip}:{args.port}")
    print(f"Saving uploaded media to: {media_dir}")
    ThreadingHTTPServer(("0.0.0.0", args.port), make_handler(media_dir, args.port)).serve_forever()


if __name__ == "__main__":
    main()
