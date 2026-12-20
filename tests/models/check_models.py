"""Integration checks for VTM's public model downloads. No inference requests."""
import json
import urllib.request
from pathlib import PurePosixPath

BUZZ = "UIDUser-NSB/BuzzASR-Sorani-CoreML"
NLLB = "Xenova/nllb-200-distilled-600M"


def load(path):
    request = urllib.request.Request("https://huggingface.co/" + path, headers={"User-Agent": "VTM/1.0"})
    with urllib.request.urlopen(request, timeout=60) as response:
        return json.load(response)


def metadata(repo):
    data = load(f"api/models/{repo}?blobs=true")
    paths = {s["rfilename"]: s["size"] for s in data["siblings"]}
    print(f"::notice::{repo} {data['sha']} {len(paths)} files")
    return data["sha"], paths


def check_buzz():
    _, files = metadata(BUZZ)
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
