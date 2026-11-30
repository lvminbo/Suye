#!/usr/bin/env python3
"""Play, decode and seek a synthetic H.264 High + AAC file in a signed Suye bundle."""

import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import queue
import re
import subprocess
import sys
import tempfile
import threading

from cef_dependency import FRAMEWORK, verify_framework


ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / 'Tests/Fixtures'


class PlaybackHandler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.path == '/':
            content = (FIXTURES / 'media-playback.html').read_bytes()
            self.send_response(200)
            self.send_header('Content-Type', 'text/html; charset=utf-8')
        elif self.path == '/fixture.mp4':
            content = (FIXTURES / 'h264-high-aac.mp4').read_bytes()
            size = len(content)
            requested = self.headers.get('Range')
            byte_range = re.fullmatch(r'bytes=(\d+)-(\d*)', requested) if requested else None
            if requested and (not byte_range or int(byte_range[1]) >= size
                              or (byte_range[2] and int(byte_range[2]) < int(byte_range[1]))):
                self.send_error(416)
                return
            if byte_range:
                start = int(byte_range[1])
                end = min(int(byte_range[2] or size - 1), size - 1)
                content = content[start:end + 1]
                self.send_response(206)
                self.send_header('Content-Range', f'bytes {start}-{end}/{size}')
            else:
                self.send_response(200)
            self.send_header('Accept-Ranges', 'bytes')
            self.send_header('Content-Type', 'video/mp4')
        else:
            self.send_error(404)
            return
        self.send_header('Content-Length', str(len(content)))
        self.end_headers()
        self.wfile.write(content)

    def do_POST(self):
        length = self.headers.get('Content-Length', '')
        if self.path != '/result' or not length.isdecimal() or int(length) > 4096:
            self.send_error(400)
            return
        result = json.loads(self.rfile.read(int(length)))
        self.send_response(204)
        self.end_headers()
        self.server.results.put(result)


def close_app(process):
    if process.poll() is not None:
        return
    subprocess.run(['osascript', '-l', 'JavaScript', '-e',
                    'ObjC.import("AppKit"); function run(args) {'
                    '$.NSRunningApplication.runningApplicationWithProcessIdentifier(Number(args[0])).terminate;'
                    '}', str(process.pid)], timeout=10, check=False)
    try:
        process.wait(timeout=10)
    except subprocess.TimeoutExpired:
        process.terminate()
        process.wait(timeout=10)
        raise ValueError('Suye did not exit normally after media verification.')


def verify_playback(app, lock):
    subprocess.run(['codesign', '--verify', '--deep', '--strict', app], check=True)
    framework = app / 'Contents/Frameworks' / FRAMEWORK
    verify_framework(framework, lock)
    server = ThreadingHTTPServer(('127.0.0.1', 0), PlaybackHandler)
    with tempfile.TemporaryDirectory(prefix='suye-media-') as tmp, server:
        profile = Path(tmp)
        (profile / 'Session.json').write_text(json.dumps({
            'version': 1, 'tabs': [], 'windows': [], 'shortcuts': [], 'history': [], 'bookmarks': []
        }))
        server.results = queue.Queue()
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            with (profile / 'application.log').open('w+') as log:
                process = subprocess.Popen([app / 'Contents/MacOS/SUYE', f'--profile={profile}',
                                            '--autoplay-policy=no-user-gesture-required', '--use-mock-keychain',
                                            f'--url=http://127.0.0.1:{server.server_port}/'],
                                           stdout=log, stderr=subprocess.STDOUT)
                try:
                    result = server.results.get(timeout=45)
                    if result.get('passed') is not True or result.get('mediaError') is not None:
                        raise ValueError(json.dumps(result, ensure_ascii=False))
                    loaded = subprocess.check_output(['lsof', '-a', '-p', str(process.pid), '-d', 'txt'], text=True)
                    if str(framework.resolve()) not in loaded:
                        raise ValueError(f'Running Suye did not load its bundled CEF framework: {framework}')
                    print(f'Verified H.264 High + AAC playback, decoded audio and seek: {result}', flush=True)
                except queue.Empty:
                    log.seek(0)
                    raise ValueError(f'No playback result within 45 seconds. Suye output:\n{log.read()}') from None
                finally:
                    close_app(process)
        finally:
            server.shutdown()
            worker.join()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    parser.add_argument('--lock', type=Path, default=ROOT / 'Resources/CEF.lock.json')
    options = parser.parse_args()
    try:
        verify_playback(options.app.resolve(), json.loads(options.lock.read_bytes()))
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        sys.exit(f'Media verification failed: {error}')
