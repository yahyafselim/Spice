#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd -P)"
runtime="$root/Local/SearXNG"
source "$root/Setup/python.sh"
python_bin="${SPICE_PYTHON:-python3.14}"
require_python "$python_bin" 14 SPICE_PYTHON
revision=34c191342322802232b0769e07c3bf5c48e22a93

umask 077
mkdir -p "$runtime"
if [[ ! -x "$runtime/venv/bin/granian" ]] ||
   ! "$runtime/venv/bin/python" -c 'import searx, granian' >/dev/null 2>&1; then
    source_dir="$(mktemp -d)"
    trap '"$python_bin" -c "import shutil, sys; shutil.rmtree(sys.argv[1], ignore_errors=True)" "$source_dir"' EXIT
    git -C "$source_dir" init -q
    git -C "$source_dir" fetch --depth 1 https://github.com/searxng/searxng.git "$revision"
    git -C "$source_dir" checkout --detach FETCH_HEAD
    "$python_bin" -m venv "$runtime/venv"
    "$runtime/venv/bin/python" -m pip install --no-cache-dir -r "$source_dir/requirements.txt" setuptools wheel 'granian==2.8.10'
    "$runtime/venv/bin/python" -m pip install --no-cache-dir --no-build-isolation --no-deps "$source_dir"
    "$runtime/venv/bin/python" -c 'import searx, granian'
fi

"$python_bin" - "$runtime" <<'PYEOF'
import secrets
import sys
from pathlib import Path

runtime = Path(sys.argv[1])
settings = runtime / "settings.yml"
try:
    with settings.open("x", encoding="utf-8") as file:
        file.write(f"""use_default_settings:
  engines:
    keep_only: [google, bing, duckduckgo, brave]
general:
  instance_name: Spice SearXNG
  enable_metrics: false
search:
  safe_search: 1
  formats: [html]
server:
  secret_key: {secrets.token_hex(32)}
  base_url: http://127.0.0.1:8888/
  limiter: false
  public_instance: false
  image_proxy: false
engines:
  - name: google
    disabled: false
  - name: brave
    disabled: false
""")
except FileExistsError:
    pass
PYEOF

echo "SearXNG is ready. Spice starts it when a general Research search needs it."
