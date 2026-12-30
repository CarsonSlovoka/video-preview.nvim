#!/usr/bin/env python3
"""Optional MediaMTX integration. Bind only loopback and generate media in RAM."""
import os
import socket
import subprocess
import time
from contextlib import ExitStack


def stop(proc):
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()


def port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def main():
    host = "127.0.0.1"
    rtsp, rtmp = port(), port()
    udp = port() & ~1
    config = f"""logLevel: warn
rtspAddress: {host}:{rtsp}
rtspTransports: [tcp, udp]
rtpAddress: {host}:{udp}
rtcpAddress: {host}:{udp + 1}
rtmpAddress: {host}:{rtmp}
api: false
metrics: false
pprof: false
playback: false
hls: false
webrtc: false
srt: false
moq: false
paths:
  live/test:
"""
    with ExitStack() as cleanup:
        env = {k: v for k, v in os.environ.items() if not k.upper().startswith(("MTX_", "RTSP_"))}
        server = subprocess.Popen(["mediamtx", "/dev/stdin"], stdin=subprocess.PIPE, env=env)
        cleanup.callback(stop, server)
        server.stdin.write(config.encode())
        server.stdin.close()
        time.sleep(0.6)
        assert server.poll() is None, "MediaMTX startup failed"
        source = f"rtsp://{host}:{rtsp}/live/test"
        target = f"rtmp://{host}:{rtmp}/live/test"
        feed = subprocess.Popen(["ffmpeg", "-v", "error", "-nostdin", "-re", "-f", "lavfi", "-i",
                                 "testsrc2=s=320x180:r=15", "-f", "lavfi", "-i", "sine=frequency=440",
                                 "-c:v", "libx264", "-preset", "ultrafast", "-tune", "zerolatency",
                                 "-g", "15", "-c:a", "aac", "-f", "rtsp", "-rtsp_transport", "tcp", source])
        cleanup.callback(stop, feed)
        time.sleep(1.2)
        assert feed.poll() is None, "Publisher startup failed"
        subprocess.run(["nvim", "--clean", "-i", "NONE", "-l", "tests/relay.lua", source, target],
                       check=True, timeout=110)


if __name__ == "__main__":
    main()
