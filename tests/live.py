#!/usr/bin/env python3
"""Exercise live and VOD sources on loopback. No media or manifests on disk."""
import os
import json
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit


def fake_extractor(page):
    base = os.environ["VP_LIVE_SERVER"]
    assert page.startswith(base + "/")
    item = {"title": "Loopback", "duration": 900, "live_status": "is_live"}
    formats = [{"protocol": "m3u8_native", "vcodec": "h264", "acodec": "aac",
                "height": h, "url": f"{base}/rolling{h}.m3u8?token=secret"} for h in (90, 180)]
    if page.endswith("dash-page"):
        item.update(live_status="not_live", duration=12)
        formats = [{"protocol": "http_dash_segments", "vcodec": "h264", "acodec": "none",
                    "url": base + "/unplayable", "manifest_url": base + "/vod.mpd"}]
    if page.endswith("upcoming"):
        item["live_status"] = "is_upcoming"
    print(json.dumps({"item": item, "formats": formats}))


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_PUT(self):
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            buf = bytearray()
            while True:
                n = int(self.rfile.readline().strip(), 16)
                if not n:
                    self.rfile.readline()
                    break
                buf.extend(self.rfile.read(n))
                self.rfile.read(2)
            body = bytes(buf)
        else:
            body = self.rfile.read(int(self.headers["Content-Length"]))
        assets[self.path] = body
        self.send_response(200)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        path = urlsplit(self.path).path
        body = assets.get(path)
        mime = "video/mp2t"
        if path.startswith("/rolling"):
            height = path[8:-5]
            # Slide forward over timestamped MPEG-TS segments every second.
            end = min(90, 8 + int(time.monotonic() - start))
            first = end - 6
            lines = ["#EXTM3U", "#EXT-X-VERSION:3", "#EXT-X-TARGETDURATION:1",
                     f"#EXT-X-MEDIA-SEQUENCE:{first}"]
            for i in range(first, end):
                lines.extend(("#EXTINF:1.0,", f"{height}-{i:03d}.ts"))
            body = ("\n".join(lines) + "\n").encode()
        if path.endswith(".m3u8"):
            mime = "application/vnd.apple.mpegurl"
        elif path.endswith(".mpd"):
            mime = "application/dash+xml"
        elif path.endswith((".m4s", ".mp4")):
            mime = "video/mp4"
        if body is None:
            return self.send_error(404)
        try:
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Content-Type", mime)
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)
        except (ConnectionResetError, BrokenPipeError):
            pass


def generate(base):
    for height in [90, 180, 0]:
        args = ["ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i",
                f"testsrc2=s={(height or 90)*16//9}x{height or 90}:r=10",
                "-f", "lavfi", "-i", "sine=frequency=330:sample_rate=32000",
                "-c:v", "libx264", "-threads", "1", "-preset", "ultrafast", "-g", "10",
                "-c:a", "aac", "-method", "PUT"]
        if height:
            args += ["-t", "90", "-f", "hls", "-hls_list_size", "0", "-hls_time", "1",
                     "-hls_segment_filename", f"{base}/{height}-%03d.ts", f"{base}/{height}.m3u8"]
        else:
            args += ["-v", "fatal", "-t", "12", "-f", "dash", "-seg_duration", "1", base + "/vod.mpd"]
        subprocess.run(args, check=True, timeout=25)
    for name, prefix in [("master", "rolling"), ("static", "")]:
        assets["/" + name + ".m3u8"] = (
            "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=160000,RESOLUTION=160x90\n"
            + prefix + "90.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=450000,RESOLUTION=320x180\n"
            + prefix + "180.m3u8\n").encode()


def publish_dash(base):
    # Use a running encoder so the dynamic MPD has real UTC timestamps.
    return subprocess.Popen([
        "ffmpeg", "-nostdin", "-v", "fatal", "-re", "-f", "lavfi",
        "-i", "testsrc2=s=160x90:r=10", "-f", "lavfi", "-i", "sine=frequency=500",
        "-c:v", "libx264", "-threads", "1", "-preset", "ultrafast", "-tune", "zerolatency",
        "-g", "10", "-c:a", "aac", "-method", "PUT", "-f", "dash", "-seg_duration", "1",
        "-use_template", "1", "-use_timeline", "1", "-window_size", "8", "-extra_window_size", "100",
        "-init_seg_name", "live-init-$RepresentationID$.mp4",
        "-media_seg_name", "live-$RepresentationID$-$Number%05d$.m4s", base + "/dynamic.mpd",
    ])


if __name__ == "__main__":
    if "--print" in sys.argv:
        fake_extractor(sys.argv[-1])
        sys.exit(0)
    assets = {}
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        base = f"http://127.0.0.1:{server.server_port}"
        os.environ.update(VP_LIVE_SERVER=base, NO_PROXY="127.0.0.1", no_proxy="127.0.0.1")
        threading.Thread(target=server.serve_forever, daemon=True).start()
        publisher = None
        try:
            generate(base)
            publisher = publish_dash(base)
            start = time.monotonic()
            subprocess.run(["nvim", "--clean", "-i", "NONE", "-l", "tests/live.lua",
                            os.path.abspath(__file__)], check=True, timeout=90)
        finally:
            if publisher is not None:
                publisher.terminate()
                publisher.wait(timeout=5)
            server.shutdown()
