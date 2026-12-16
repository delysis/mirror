#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["pocket-tts[audio]==4.0.1", "torch==2.7.1", "huggingface-hub==0.36.2", "tokenizers==0.22.2"]
# ///
"""Bake Mirror narration from exported cues. Requires ffmpeg and the PEP 723 dependencies."""
import argparse
import hashlib
import os
import subprocess
from pathlib import Path
from tempfile import NamedTemporaryFile


def stock_voice() -> Path:
    # This is FluidAudio's built-in Alba state for the April English checkpoint.
    # Only the small conditioning file is needed from the Core ML distribution.
    from huggingface_hub import hf_hub_download

    path = Path(hf_hub_download(
        repo_id="FluidInference/pocket-tts-coreml",
        filename="v2.1/english/constants_bin/alba.safetensors",
        revision="91748676fe3c8b2eb3007b3125253bcd898202c3",
    ))
    if hashlib.sha256(path.read_bytes()).hexdigest() != (
        "69c32db63ca56843d994f81f343f62e0bf2d73f7e4c9bc73e44bb1110b1d8845"
    ):
        raise ValueError("Alba prompt failed its SHA-256 check")
    return path


def master(samples, rate):
    import numpy as np

    # Leave the pitch intact and give each phrase more space. Pad the edges
    # before stretching so we keep plosives and the ends of quiet words.
    audio = np.pad(samples, (int(0.065 * rate), int(0.12 * rate)))
    result = subprocess.run(
        ["ffmpeg", "-loglevel", "error", "-f", "f32le", "-ar", str(rate), "-ac", "1",
         "-i", "pipe:0", "-af", "atempo=0.92", "-f", "f32le", "pipe:1"],
        input=audio.astype("<f4").tobytes(), capture_output=True, check=True,
    )
    audio = np.frombuffer(result.stdout, dtype="<f4")
    # Level over voiced 20 ms windows so a natural pause does not cause a
    # volume jump on the next line. Preserve dynamics within each utterance.
    n = rate // 50
    frames = audio[:len(audio) // n * n].reshape(-1, n)
    powers = (frames ** 2).mean(axis=1)
    active = powers[powers > 0.0001]
    if not len(active) or not np.isfinite(audio).all():
        raise ValueError("empty or invalid speech")
    return audio * min(0.093 / np.sqrt(active.mean()), 0.84 / np.abs(audio).max())


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("lines", type=Path, help="UTF-8 cue list, one line per cue")
    parser.add_argument("output", type=Path, help="destination for the finished voice pack")
    parser.add_argument("--voice", type=Path, help="local reference WAV or .safetensors prompt")
    parser.add_argument("--offline", action="store_true", help="use cached models only")
    parser.add_argument("--only", type=int, nargs="+", help="one-based cue numbers to render")
    parser.add_argument("--seed", type=int, default=12000, help="base seed for retakes")
    args = parser.parse_args()
    texts = args.lines.read_text(encoding="utf-8").splitlines()
    if not texts or any(not s.strip() for s in texts):
        parser.error("the cue list must contain text on every line")
    if args.only and any(i < 1 or i > len(texts) for i in args.only):
        parser.error(f"cue numbers must be between 1 and {len(texts)}")
    if args.voice and not args.voice.is_file():
        parser.error("voice prompt file is missing")
    if args.voice and args.output.resolve().is_relative_to(Path(__file__).resolve().parents[1] / "Resources"):
        parser.error("use build/my-voice for local voices, outside the published resources")
    if args.offline:
        os.environ["HF_HUB_OFFLINE"] = "1"
    os.environ["HF_HUB_DISABLE_TELEMETRY"] = "1"

    import soundfile as sf
    import torch
    from pocket_tts import TTSModel

    torch.set_num_threads(2)
    torch.set_num_interop_threads(1)
    model = TTSModel.load_model(language="english_2026-04", temp=0.45, sampler_decode_steps=8)
    voice = model.get_state_for_audio_prompt(args.voice or stock_voice())
    args.output.mkdir(parents=True, exist_ok=True)
    for i, line in enumerate(texts, 1):
        if args.only and i not in args.only:
            continue
        # Keep the selected retake of the downward turn in the stock score.
        seed = 21000 if (args.seed == 12000 and not args.voice and
                         line.startswith("Turn it straight down.")) else args.seed
        torch.manual_seed(seed + i)
        # A line of verse must resolve even if its caption ends in a comma.
        text = line.rstrip(",") + "." if line.endswith(",") else line
        samples = model.generate_audio(voice, text, frames_after_eos=5).flatten()
        if not samples.numel() or not samples.isfinite().all() or samples.abs().max() < 0.01:
            raise ValueError(f"invalid audio for cue {i}")
        audio = master(samples.numpy(), model.sample_rate)
        output = args.output / (hashlib.sha256(line.encode("utf-8")).hexdigest()[:32] + ".wav")
        with NamedTemporaryFile(dir=args.output, delete=False) as f:
            temp = Path(f.name)
        try:
            sf.write(temp, audio, model.sample_rate, format="WAV", subtype="PCM_16")
            temp.replace(output)
        finally:
            temp.unlink(missing_ok=True)
        print(f"{i:02d}  {output.name}  {len(audio) / model.sample_rate:.2f} s", flush=True)


if __name__ == "__main__":
    main()
