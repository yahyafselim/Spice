"""Local audio worker with lazy model loading and an idle timeout."""
import json
import os
import select
from pathlib import Path
import sys

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["TRANSFORMERS_OFFLINE"] = "1"
sys.path.insert(0, str(Path(__file__).resolve().parent))
from functools import cache


@cache
def whisper():
    from faster_whisper import WhisperModel

    from huggingface_hub import snapshot_download

    override = os.environ.get("SPICE_WHISPER_MODEL")
    model_path = str(Path(override).expanduser()) if override else snapshot_download(
        "Systran/faster-whisper-medium",
        revision="08e178d48790749d25932bbc082711ddcfdfbc4f",
        allow_patterns=["config.json", "model.bin", "tokenizer.json", "vocabulary.txt"],
        local_files_only=True,
    )
    return WhisperModel(model_path, device="cpu", compute_type="int8", local_files_only=True)


def transcribe(input_file, output_file):
    segments, _ = whisper().transcribe(input_file, beam_size=3, vad_filter=True)
    Path(output_file).write_text(" ".join(segment.text.strip() for segment in segments).strip())


@cache
def kokoro():
    from kokoro import KPipeline
    from phonemizer.backend.espeak.wrapper import EspeakWrapper

    pipeline = KPipeline(lang_code="a", device="cpu")
    if prefix := os.environ.get("SPICE_ESPEAK_PREFIX"):
        espeak = Path(prefix).expanduser()
        EspeakWrapper.set_library(str(espeak / "lib/libespeak-ng.dylib"))
        EspeakWrapper.set_data_path(str(espeak / "share/espeak-ng-data"))
    return pipeline


def speak(input_file, output_file, option):
    import numpy as np
    import soundfile
    import re
    from spoken_reply import for_playback

    text = Path(input_file).read_text()
    text = re.sub(r"```.*?```", "", text, flags=re.S)
    text = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", text)
    text = re.sub(r"[`*_#]", "", text)
    text, _ = for_playback(text)
    pipeline = kokoro()
    samples = [audio for _, _, audio in pipeline(text, voice=option, speed=1.05)]
    soundfile.write(output_file, np.concatenate(samples), 24000, format="WAV", subtype="PCM_16")


def run(operation, input_file, output_file, option):
    if operation == "transcribe":
        transcribe(input_file, output_file)
    else:
        speak(input_file, output_file, option)


if sys.argv[1:] == ["--worker"]:
    while select.select([sys.stdin], [], [], 25)[0]:
        line = sys.stdin.readline()
        if not line:
            break
        operation, source, destination, option, marker = json.loads(line)
        try:
            run(operation, source, destination, option)
            Path(marker).touch()
        except Exception:
            Path(marker).write_text("failed")
else:
    run(*sys.argv[1:])
