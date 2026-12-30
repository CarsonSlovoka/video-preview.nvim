#!/usr/bin/env python3
"""Loopback-only VOD integration test. All media and HTTP responses live in RAM."""
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit


def fake_extractor(page):
    # Deterministic split-stream extractor. The real generic extractor has a
    # separate integration case. Both must use the same CLI and JSON path.
    assert all(opt in sys.argv for opt in (
        "--ignore-config", "--no-cache-dir", "--simulate", "--no-playlist",
        "--no-cookies-from-browser", "--no-plugin-dirs", "--print"))
    base = os.environ["VP_TEST_SERVER"]
    assert page.startswith(base + "/")
    if page.endswith("large-metadata"):
        print(" " * (16 * 1024 * 1024 + 1))
        return
    if page.endswith("denied"):
        print("HTTP Error 403: Forbidden secret", file=sys.stderr)
        sys.exit(1)
    if page.endswith("slow"):
        time.sleep(5)
    item = {
        "title": "Loopback demo", "uploader": "Test", "duration": 10,
        "thumbnail": base + "/cover.png",
        "http_headers": {"Referer": base + "/watch", "Cookie": "not-for-playback"},
        "formats": [
            {"vcodec": "none", "acodec": "aac", "url": base + "/sound.mp4"},
            {"vcodec": "h264", "acodec": "none", "height": 180, "fps": 15,
             "url": base + "/small.mp4?token=secret"},
            {"vcodec": "h264", "acodec": "none", "height": 360, "fps": 15,
             "url": base + "/large.mp4?token=secret"},
        ],
    }
    if page.endswith("long-film"):
        item["duration"] = 1592
        item["formats"] = [{"url": base + "/long.mp4", "height": 90,
                            "vcodec": "h264", "acodec": "none"}]
    if page.endswith("blocked-stream"):
        item["formats"] = [{"url": base + "/denied.mp4?token=secret",
                            "vcodec": "h264", "acodec": "none"}]
    if page.endswith(("same-height", "lower-height", "throttled", "ranges")):
        top = item["formats"][-1]
        if page.endswith("lower-height"):
            item["formats"].pop()
        path = "/denied.mp4"
        if page.endswith("throttled"):
            path = "/throttled.mp4"
        if page.endswith("ranges"):
            path = "/ranges.mp4"
        item["formats"].append(dict(top, url=base + path + "?token=secret",
                                    downloader_options={"http_chunk_size": 65536}))
    if page.endswith(("audio-retry", "audio-429", "audio-blocked", "long-audio", "combined-audio")):
        sound = item["formats"][0]
        path = "/denied.mp4"
        if page.endswith("long-audio"):
            item["duration"] = 1592
            sound["url"] = base + "/long.m4a"
            item["formats"] = [sound, {"url": base + "/long.mp4", "height": 90,
                                      "vcodec": "h264", "acodec": "none"}]
            path = "/audio-ranges.m4a"
        if page.endswith("audio-429"):
            path = "/throttled.mp4"
        if page.endswith(("audio-blocked", "combined-audio")):
            item["formats"].pop(0)
        if page.endswith("combined-audio"):
            item["formats"].insert(0, {"url": base + "/movie.mp4", "height": 360,
                                       "vcodec": "h264", "acodec": "aac"})
        item["formats"].append(dict(sound, url=base + path + "?token=secret", acodec="opus",
                                    downloader_options={"http_chunk_size": 65536}))
    formats = item.pop("formats")
    print(json.dumps({"item": item, "formats": formats}))


def ffmpeg(*args):
    return subprocess.check_output(["ffmpeg", "-nostdin", "-v", "error", *args, "pipe:1"])


def movie(height=0, audio=True):
    args = []
    if height:
        args += ["-f", "lavfi", "-i", f"testsrc2=s={height*16//9}x{height}:r=15"]
    if audio:
        args += ["-f", "lavfi", "-i", "sine=frequency=430"]
    if height:
        args += ["-c:v", "libx264", "-preset", "ultrafast", "-g", "15"]
    if audio:
        args += ["-c:a", "aac"]
    return ffmpeg(*args, "-t", "10", "-movflags", "frag_keyframe+empty_moov", "-f", "mp4")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        path = urlsplit(self.path).path
        if path in ("/small.mp4", "/large.mp4", "/sound.mp4", "/cover.png"):
            if self.headers.get("Cookie") or not self.headers.get("Referer"):
                return self.send_error(403)
        if path == "/throttled.mp4":
            return self.send_error(429)
        if path in ("/ranges.mp4", "/audio-ranges.m4a"):
            r = re.fullmatch(r"bytes=(\d+)-(\d+)", self.headers.get("Range", ""))
            if not r or int(r[2]) - int(r[1]) + 1 > 65536:
                return self.send_error(403)
            path = "/large.mp4" if path == "/ranges.mp4" else "/long.m4a"
        if path == "/denied.mp4":
            return self.send_error(403)
        if path == "/once.mp4":
            if self.server.fail_once:
                self.server.fail_once = False
                return self.send_error(503)
            path = "/movie.mp4"
        if path == "/slow.mp4":
            time.sleep(2)
            path = "/movie.mp4"
        if path not in data:
            return self.send_error(404)
        raw = data[path]
        mime = "image/png" if path.endswith("png") else "video/mp4"
        if path == "/page":
            mime = "text/html"
        m = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        start, end = 0, len(raw) - 1
        if m:
            start = int(m[1])
            end = min(end, int(m[2])) if m[2] else end
            if start > end:
                return self.send_error(416)
        try:
            self.send_response(206 if m else 200)
            self.send_header("Content-Type", mime)
            self.send_header("Accept-Ranges", "bytes")
            if m:
                self.send_header("Content-Range", f"bytes {start}-{end}/{len(raw)}")
            self.send_header("Content-Length", str(end - start + 1))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(raw[start:end+1])
        except (BrokenPipeError, ConnectionResetError):
            pass


if __name__ == "__main__":
    if "--print" in sys.argv:
        fake_extractor(sys.argv[-1])
        sys.exit(0)
    data = {
        "/long.m4a": ffmpeg("-f", "lavfi", "-i", "sine=frequency=440:sample_rate=16000",
                            "-t", "1592", "-c:a", "aac", "-b:a", "32k",
                            "-movflags", "frag_keyframe+empty_moov", "-frag_duration", "2000000", "-f", "mp4"),
        "/long.mp4": ffmpeg("-f", "lavfi", "-i", "testsrc2=size=160x90:rate=2",
                            "-t", "1592", "-c:v", "libx264", "-g", "10", "-preset", "ultrafast",
                            "-movflags", "frag_keyframe+empty_moov", "-f", "mp4"),
        "/movie.mp4": movie(360), "/audio.mp4": movie(), "/sound.mp4": movie(),
        "/small.mp4": movie(180, False), "/large.mp4": movie(360, False),
        "/cover.png": ffmpeg("-f", "lavfi", "-i", "color=c=blue:s=96x64",
                             "-frames:v", "1", "-c:v", "png", "-f", "image2pipe"),
        "/page": b'<html><title>Preview test</title><video src="/movie.mp4"></video></html>',
    }
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        server.fail_once = True
        os.environ["VP_TEST_SERVER"] = f"http://127.0.0.1:{server.server_port}"
        os.environ["NO_PROXY"] = os.environ["no_proxy"] = "127.0.0.1"
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            subprocess.run(["nvim", "--clean", "-i", "NONE", "-l", "tests/network.lua",
                            os.path.abspath(__file__), shutil.which("yt-dlp") or ""],
                           check=True, timeout=150)
        finally:
            server.shutdown()
