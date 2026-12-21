"""Exercise the BuzzASR downloader with a local HTTPS redirect."""

import hashlib
import os
import ssl
import subprocess
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest.mock import patch

import download_buzz

ASSET = bytes(range(243))
REDIRECT_BODY = b"Redirect with a longer response than the small model file. " * 24
DIGEST = hashlib.sha256(ASSET).hexdigest()
FILE = "AudioEncoder.mlmodelc/analytics/coremldata.bin"


class Fixture(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    requests = []

    def log_message(self, *_):
        pass

    def do_GET(self):
        Fixture.requests.append(self.path)
        if self.path == "/asset":
            body = ASSET
            self.send_response(200)
        else:
            body = REDIRECT_BODY
            self.send_response(302)
            self.send_header("Location", "/asset")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError, ssl.SSLError):
            pass


def main():
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        cert = root / "test-ca.crt"
        key = root / "test-ca.key"
        subprocess.run(
            ["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
             "-days", "1", "-subj", "/CN=localhost",
             "-addext", "subjectAltName=DNS:localhost",
             "-keyout", str(key), "-out", str(cert)],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=True,
        )
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
            server.socket = context.wrap_socket(server.socket, server_side=True)
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            hub = f"https://localhost:{server.server_port}"
            try:
                with patch.object(download_buzz, "HUB", hub), patch.dict(os.environ, {
                    "CURL_CA_BUNDLE": str(cert),
                    "NO_PROXY": "localhost,127.0.0.1",
                    "no_proxy": "localhost,127.0.0.1",
                }):
                    with patch.object(download_buzz, "MIN_TRANSFER_LIMIT", 0):
                        try:
                            download_buzz.download_file("fixture", root / "original", FILE, len(ASSET), DIGEST)
                        except download_buzz.DownloadError as error:
                            assert len(Fixture.requests) == 1, Fixture.requests
                            print(f"::notice::The old exact size cap aborted the redirect: {error}")
                        else:
                            print("::notice::This curl version followed the redirect with the old cap.")
                    Fixture.requests.clear()
                    download_buzz.download_file("fixture", root / "corrected", FILE, len(ASSET), DIGEST)
                    assert len(Fixture.requests) == 2 and Fixture.requests[-1] == "/asset"
                    assert (root / "corrected" / FILE).read_bytes() == ASSET
                    print("::notice::The corrected cap followed the redirect and verified the exact 243-byte file.")
                    try:
                        download_buzz.download_file("fixture", root / "bad-size", FILE, 242, DIGEST)
                    except download_buzz.DownloadError as error:
                        assert "expected 242 bytes, received 243" in str(error)
                    else:
                        raise AssertionError("Wrong final size was accepted")
                    try:
                        download_buzz.download_file("fixture", root / "bad-digest", FILE, len(ASSET), "0" * 64)
                    except download_buzz.DownloadError as error:
                        assert "checksum mismatch" in str(error)
                    else:
                        raise AssertionError("Wrong final hash was accepted")
                    print("::notice::The corrected downloader still rejected wrong final sizes and hashes.")
            finally:
                server.shutdown()
                worker.join()


if __name__ == "__main__":
    main()
