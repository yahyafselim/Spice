#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd -P)"
source "$root/Setup/python.sh"
runtime="$root/Local/voice"

umask 077
mkdir -p "$root/Local"
voice_ready() {
    "$runtime/bin/python" - >/dev/null 2>&1 <<'PYEOF'
import io
import wave

import av
import faster_whisper
import kokoro
import numpy
import soundfile
import spacy

spacy.load("en_core_web_sm")
sample = io.BytesIO()
with wave.open(sample, "wb") as wav:
    wav.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
    wav.writeframes(b"\0\0")
sample.seek(0)
with av.open(sample, mode="r", metadata_errors="ignore") as container:
    next(container.decode(audio=0))
PYEOF
}

if ! voice_ready; then
    python_bin="${SPICE_VOICE_PYTHON:-python3.12}"
    require_python "$python_bin" 12 SPICE_VOICE_PYTHON
    if [[ -e "$runtime/pyvenv.cfg" ]] && ! "$runtime/bin/python" -c 'import sys; sys.exit(sys.version_info[:2] != (3, 12))'; then
        echo "Move the incomplete Local/voice environment aside before creating a Python 3.12 replacement." >&2
        exit 1
    fi
    "$python_bin" -m venv "$runtime"
    "$runtime/bin/python" -m pip install -r "$root/Setup/voice-requirements.txt"
fi
if ! voice_ready; then
    echo "The voice environment could not load its Python packages. Check setup output for dependency errors." >&2
    exit 1
fi

"$runtime/bin/python" - <<'PYEOF'
import os
from pathlib import Path
from huggingface_hub import snapshot_download

if model := os.environ.get("SPICE_WHISPER_MODEL"):
    if not (Path(model).expanduser() / "model.bin").is_file():
        raise SystemExit("SPICE_WHISPER_MODEL must point to a local CTranslate2 model directory containing model.bin.")
else:
    snapshot_download(
        "Systran/faster-whisper-medium",
        revision="08e178d48790749d25932bbc082711ddcfdfbc4f",
        allow_patterns=["config.json", "model.bin", "tokenizer.json", "vocabulary.txt"],
    )
snapshot_download(
    "hexgrad/Kokoro-82M",
    allow_patterns=["config.json", "kokoro-v1_0.pth", "voices/af_bella.pt",
                    "voices/af_heart.pt", "voices/am_michael.pt", "voices/am_adam.pt"],
)
PYEOF

echo "Voice is ready. Run build/Spice.app/Contents/MacOS/Spice --check-voice after building."
