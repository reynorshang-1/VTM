"""Download one pinned BuzzASR snapshot into a local directory."""

import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request
from pathlib import Path, PurePosixPath
from urllib.parse import quote, urlsplit

REPOSITORY = "UIDUser-NSB/BuzzASR-Sorani-CoreML"
REVISION = "36db7870d0b7934369dc7893f932f578af15c3b4"
MODEL_DIRECTORY = "buzzasr-sorani-ckb-4bit/"
HUB = "https://huggingface.co"
# Some curl versions enforce max-filesize on the HTTP redirect response.
# Leave room for that response and verify the exact asset size separately.
MIN_TRANSFER_LIMIT = 64 * 1024


class DownloadError(Exception):
    """Contains only safe diagnostics, with no URLs, headers or HTTP bodies."""


def file_manifest():
    metadata_url = f"{HUB}/api/models/{REPOSITORY}/revision/{REVISION}?blobs=true"
    try:
        with urllib.request.urlopen(metadata_url, timeout=25) as response:
            metadata = json.load(response)
    except urllib.error.HTTPError as error:
        raise DownloadError(f"Model manifest returned HTTP {error.code}.") from None
    except (OSError, ValueError):
        raise DownloadError("Could not read the pinned model manifest.") from None
    if metadata.get("sha") != REVISION:
        raise DownloadError("Model manifest has an unexpected revision.")

    files = {}
    for entry in metadata["siblings"]:
        filename = entry["rfilename"]
        if not filename.startswith(MODEL_DIRECTORY):
            continue
        relative_path = filename.removeprefix(MODEL_DIRECTORY)
        path = PurePosixPath(relative_path)
        if (path.is_absolute() or ".." in path.parts or path.as_posix() != relative_path
                or not re.fullmatch(r"[A-Za-z0-9._/-]+", relative_path)):
            raise DownloadError("Model manifest contains an unexpected file path.")
        size = entry["size"]
        digest = entry.get("lfs", {}).get("sha256") or entry["blobId"]
        if size <= 0 or not re.fullmatch(r"(?:[0-9a-f]{40}|[0-9a-f]{64})", digest):
            raise DownloadError(f"Invalid manifest entry for {relative_path}.")
        files[relative_path] = (size, digest)

    required = {
        "config.json", "generation_config.json", "tokenizer.json", "tokenizer_config.json",
        *(f"{name}.mlmodelc/weights/weight.bin"
          for name in ("MelSpectrogram", "AudioEncoder", "TextDecoder")),
        "AudioEncoder.mlmodelc/metadata.json",
    }
    if len(files) != 19 or not required.issubset(files):
        raise DownloadError("The pinned manifest does not contain all 19 expected model files.")
    return files


def download_file(token, directory, name, size, digest):
    target = directory / name
    target.parent.mkdir(parents=True, exist_ok=True)
    url = f"{HUB}/{REPOSITORY}/resolve/{REVISION}/{quote(MODEL_DIRECTORY + name)}"
    # curl accepts the bearer header on stdin. It forwards authorization only
    # to the original host. Never print raw redirects or error response bodies.
    result = subprocess.run(
        ["curl", "--disable", "--fail", "--silent", "--location", "--retry", "0",
         "--proto", "=https", "--proto-redir", "=https", "--connect-timeout", "20",
         "--max-time", "240", "--max-filesize", str(max(size, MIN_TRANSFER_LIMIT)),
         "--header", "@-", "--output", str(target),
         "--write-out", "%{response_code}\n%{url_effective}\n%header{x-error-code}", url],
        input=f"Authorization: Bearer {token}\n",
        text=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=False,
    )
    status, effective_url, *header = result.stdout.split("\n")
    if result.returncode or status != "200":
        host = urlsplit(effective_url).hostname or "huggingface.co"
        code = header[0] if header and header[0] in {"GatedRepo", "RepoNotFound", "EntryNotFound", "RevisionNotFound"} else ""
        detail = f", {code}" if code else ""
        raise DownloadError(f"{name}: HTTP {status} from {host}, curl exit {result.returncode}{detail}.")

    actual_size = target.stat().st_size
    if actual_size != size:
        raise DownloadError(f"{name}: expected {size} bytes, received {actual_size}.")
    with target.open("rb") as source:
        hash_function = hashlib.sha256() if len(digest) == 64 else hashlib.sha1()
        if len(digest) == 40:
            # Files tracked in Git use Git blob object IDs in the Hub manifest.
            hash_function.update(f"blob {size}\0".encode())
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            hash_function.update(chunk)
    if hash_function.hexdigest() != digest:
        raise DownloadError(f"{name}: checksum mismatch.")


def main():
    token = os.environ.pop("HF_TOKEN", "").strip()
    if not token:
        raise DownloadError("HF_TOKEN is unavailable in the download process.")
    if not token.isascii() or any(character.isspace() for character in token):
        raise DownloadError("HF_TOKEN cannot be used as a Hugging Face bearer token.")

    destination = Path(sys.argv[1]).resolve()
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.exists():
        raise DownloadError("The download destination already exists. Choose a new directory.")
    files = file_manifest()
    # The small file that previously returned HTTP 401 checks gated access
    # before spending bandwidth on the weights.
    first = "AudioEncoder.mlmodelc/metadata.json"
    order = [first] + sorted(name for name in files if name != first)
    with tempfile.TemporaryDirectory(prefix="buzzasr-", dir=destination.parent) as directory:
        staging = Path(directory) / destination.name
        for name in order:
            download_file(token, staging, name, *files[name])
            if name == first:
                print("::notice::HF_TOKEN passed the gated file download check.", flush=True)
        staging.rename(destination)
    print(f"::notice::BuzzASR download verified at {REVISION}: {len(files)} files, "
          f"{sum(size for size, _ in files.values())} bytes.")


if __name__ == "__main__":
    try:
        main()
    except DownloadError as error:
        print(f"::error title=BuzzASR download::{error}", file=sys.stderr)
        sys.exit(1)
    except (OSError, KeyError, TypeError, ValueError) as error:
        print(f"::error title=BuzzASR download::Unexpected {type(error).__name__} "
              "while checking the manifest or writing model files.", file=sys.stderr)
        sys.exit(1)
