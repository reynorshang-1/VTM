"""Integration checks for VTM's public model downloads. No inference requests."""
import hashlib
import json
import urllib.request
import os
import subprocess
from pathlib import Path, PurePosixPath

from tokenizers import Tokenizer


def fetch(repo, revision, path):
    local = Path(os.environ["RUNNER_TEMP"]) / repo / path
    if not local.exists():
        local.parent.mkdir(exist_ok=True, parents=True)
        result = subprocess.run(["curl", "-fsSL", "--retry", "3", "--dump-header", str(local)+".headers", "--max-time", "240", "-w", "%{http_code}",
                        f"https://huggingface.co/{repo}/resolve/{revision}/{path}?download=true",
                        "-o", str(local)], text=True, stdout=subprocess.PIPE)
        if result.returncode:
            headers = Path(str(local)+".headers").read_text().splitlines()
            print("::notice::"+str([h[:180] for h in headers if h.lower().startswith(("x-error","ratelimit","http/","retry-after"))]))
            print(f"::error::Download failed: {path} HTTP {result.stdout} curl {result.returncode}")
            result.check_returncode()
    return local

BUZZ = "UIDUser-NSB/BuzzASR-Sorani-CoreML"
NLLB = "Xenova/nllb-200-distilled-600M"


def load(path):
    request = urllib.request.Request("https://huggingface.co/" + path, headers={"User-Agent": "VTM/1.0"})
    with urllib.request.urlopen(request, timeout=60) as response:
        return json.load(response)


BUZZ_REV = "36db7870d0b7934369dc7893f932f578af15c3b4"
NLLB_REV = "261c31d1a5732c67cdd16d80e8d6088507c7ccea"
BUZZ_DIR = "buzzasr-sorani-ckb-4bit/"


def metadata(repo):
    revision = BUZZ_REV if repo == BUZZ else NLLB_REV
    data = load(f"api/models/{repo}/revision/{revision}?blobs=true")
    if repo == BUZZ:
        print(f"::notice::Buzz metadata {data.get('gated')}, {data.get('private')}, {data.get('cardData',{}).get('license')}")
        if data.get("gated"):
            print("::warning::BuzzASR downloads require repository access. Validating file manifest only.")
            return revision, {s["rfilename"]:s["size"] for s in data["siblings"]}
    assert data["sha"] == revision
    if repo == BUZZ:
        print(f"::notice::Access gated={data.get('gated')} private={data.get('private')} license={data.get('cardData',{}).get('license')}")
        inventory = [f"{f['rfilename'].removeprefix(BUZZ_DIR)} {f['size']} {f.get('lfs', {}).get('sha256', f['blobId'])}"
                     for f in data['siblings'] if f['rfilename'].startswith(BUZZ_DIR)]
        assert len(inventory) == 19
    results = []
    for entry in data["siblings"]:
        path = entry["rfilename"]
        if repo == BUZZ and not path.startswith(BUZZ_DIR):
            continue
        if repo == NLLB and path not in ("tokenizer.json", "sentencepiece.bpe.model",
                "onnx/encoder_model_quantized.onnx", "onnx/decoder_model_merged_quantized.onnx"):
            continue
        digest = entry.get("lfs", {}).get("sha256")
        if (repo == BUZZ and not digest) or path == "tokenizer.json":
            try:
                local = fetch(repo, revision, path)
                assert local.stat().st_size == entry["size"]
                with local.open("rb") as fp:
                    actual = hashlib.file_digest(fp, "sha256").hexdigest()
                if digest:
                    assert digest == actual
                digest = actual
            except Exception as e:
                print(f"::error::Invalid {path} {entry['size']} bytes: {type(e).__name__}")
                raise
        assert digest
        results.append(f"{path.removeprefix(BUZZ_DIR)} {entry['size']} {digest}")
    print("::notice::Files " + ";".join(results))
    paths = {s["rfilename"]: s["size"] for s in data["siblings"]}
    print(f"::notice::{repo} {data['sha']} {len(paths)} files")
    return data["sha"], paths


def check_buzz():
    _, files = metadata(BUZZ)
    if not (Path(os.environ["RUNNER_TEMP"]) / BUZZ / BUZZ_DIR / "config.json").is_file():
        assert len(files) == 21
        return
    config = json.loads(fetch(BUZZ, BUZZ_REV, BUZZ_DIR+"config.json").read_bytes())
    generation = json.loads(fetch(BUZZ, BUZZ_REV, BUZZ_DIR+"generation_config.json").read_bytes())
    print(f"::notice::BuzzASR vocab {config.get('vocab_size')} mels {config.get('num_mel_bins')} fa {generation.get('lang_to_id', {}).get('<|fa|>')}")
    roots = sorted({PurePosixPath(f).parts[0] for f in files})
    print(f"::notice::BuzzASR top-level {roots}, {sum(files.values())} bytes")
    for name in ["MelSpectrogram", "AudioEncoder", "TextDecoder"]:
        paths = [p for p in files if name in p and (".mlmodelc/" in p or ".mlpackage/" in p)]
        print(f"{name} {len(paths)} files")
        assert paths, f"Missing Core ML component: {name}"
    print(f"::notice::Tokenizer resources: {[p for p in files if p.endswith('.json') and '.ml' not in p]}")


def check_nllb():
    revision, files = metadata(NLLB)
    for name in ("tokenizer.json", "sentencepiece.bpe.model", "onnx/encoder_model_quantized.onnx",
                 "onnx/decoder_model_merged_quantized.onnx"):
        assert files[name] > 1024, name
    path = fetch(NLLB, revision, "tokenizer.json")
    tokenizer = json.loads(path.read_bytes())
    ref = Tokenizer.from_file(str(path))
    for sample in ["你好世界", "سڵاو جیهان", "مرحبا بالعالم"]:
        print(f"::notice::{sample} {ref.encode(sample, add_special_tokens=False).ids}")
    model = tokenizer["model"]
    tokens = {t["content"]: t["id"] for t in tokenizer["added_tokens"]}
    if isinstance(model["vocab"], dict):
        tokens.update(model["vocab"])
    langs = {k: tokens[k] for k in ("ckb_Arab", "arb_Arab", "zho_Hans")}
    print(f"NLLB {model['type']}, {len(model['vocab'])} entries, {langs}, "
          f"normalizer={str(tokenizer['normalizer'])[:180]}, pretokenizer={str(tokenizer['pre_tokenizer'])[:240]}")
    assert len(set(langs.values())) == 3


if __name__ == "__main__":
    import unittest

    class ModelContract(unittest.TestCase):
        test_buzz = staticmethod(check_buzz)
        test_nllb = staticmethod(check_nllb)

    unittest.main()
