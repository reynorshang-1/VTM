"""Integration checks for VTM's public model downloads. No inference requests."""
import hashlib
import json
import urllib.request
from pathlib import PurePosixPath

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
    assert data["sha"] == revision
    for entry in data["siblings"]:
        path = entry["rfilename"]
        if repo == BUZZ and not path.startswith(BUZZ_DIR):
            continue
        if repo == NLLB and path not in ("tokenizer.json", "sentencepiece.bpe.model",
                "onnx/encoder_model_quantized.onnx", "onnx/decoder_model_merged_quantized.onnx"):
            continue
        digest = entry.get("lfs", {}).get("sha256")
        if not digest:
            assert entry["size"] < 30_000_000
            with urllib.request.urlopen(f"https://huggingface.co/{repo}/resolve/{revision}/{path}", timeout=60) as f:
                digest = hashlib.sha256(f.read()).hexdigest()
        print(f"::notice::File {path} {entry['size']} {digest}")
    paths = {s["rfilename"]: s["size"] for s in data["siblings"]}
    print(f"::notice::{repo} {data['sha']} {len(paths)} files")
    return data["sha"], paths


def check_buzz():
    _, files = metadata(BUZZ)
    config = load(f"{BUZZ}/resolve/{BUZZ_REV}/{BUZZ_DIR}config.json")
    generation = load(f"{BUZZ}/resolve/{BUZZ_REV}/{BUZZ_DIR}generation_config.json")
    print(f"::notice::BuzzASR vocab {config.get('vocab_size')} mels {config.get('num_mel_bins')} fa {generation.get('lang_to_id', {}).get('<|fa|>')}")
    roots = sorted({PurePosixPath(f).parts[0] for f in files})
    print(f"::notice::BuzzASR top-level {roots}, {sum(files.values())} bytes")
    for name in ["MelSpectrogram", "AudioEncoder", "TextDecoder"]:
        paths = [p for p in files if name in p and (".mlmodelc/" in p or ".mlpackage/" in p)]
        print(f"::notice::{name} {len(paths)} files, {paths[:2]}")
        assert paths, f"Missing Core ML component: {name}"
    print(f"::notice::Tokenizer resources: {[p for p in files if p.endswith('.json') and '.ml' not in p]}")


def check_nllb():
    revision, files = metadata(NLLB)
    for name in ("tokenizer.json", "sentencepiece.bpe.model", "onnx/encoder_model_quantized.onnx",
                 "onnx/decoder_model_merged_quantized.onnx"):
        assert files[name] > 1024, name
    tokenizer = load(f"{NLLB}/resolve/{revision}/tokenizer.json")
    model = tokenizer["model"]
    tokens = {t["content"]: t["id"] for t in tokenizer["added_tokens"]}
    if isinstance(model["vocab"], dict):
        tokens.update(model["vocab"])
    langs = {k: tokens[k] for k in ("ckb_Arab", "arb_Arab", "zho_Hans")}
    print(f"::notice::NLLB {model['type']}, {len(model['vocab'])} entries, {langs}, "
          f"normalizer={str(tokenizer['normalizer'])[:180]}, pretokenizer={str(tokenizer['pre_tokenizer'])[:240]}")
    assert len(set(langs.values())) == 3


if __name__ == "__main__":
    import unittest

    class ModelContract(unittest.TestCase):
        test_buzz = staticmethod(check_buzz)
        test_nllb = staticmethod(check_nllb)

    unittest.main()
