# Spice Studio

Spice is a local-first macOS assistant for coding, read-only web research, and working with a Markdown memory vault. It runs local models through oMLX and can optionally use llama.cpp for Deep Thinking.

## Quick start

1. Use an **Apple Silicon Mac** with Xcode or the Xcode Command Line Tools (`xcode-select --install`). Spice targets macOS 14, and the tested oMLX desktop app requires macOS 26.
2. Install [oMLX 0.8.9](https://github.com/jundot/omlx/releases/tag/v0.8.9) or a compatible version in `/Applications` or `~/Applications`. Spice uses the `omlx-cli` executable inside the app bundle.
3. From the checkout, run:

   ```sh
   ./setup.sh
   open build/Spice.app
   ```

   Setup creates private local folders, copies starter notes that are missing, and builds an ad-hoc-signed app for local use. Keep the app in `build/` so it can find the checkout’s local files.

4. Download a compatible MLX model, such as [Qwen3.5-4B-4bit](https://huggingface.co/mlx-community/Qwen3.5-4B-4bit). If you use the Hugging Face CLI, the command below puts the model at Spice’s default location. You can also use **Choose Model** to select an existing MLX model folder containing `config.json` and its weights.

   ```sh
   hf download mlx-community/Qwen3.5-4B-4bit --local-dir Local/Qwen3.5-4B-4bit
   ```

5. Select a workspace or start with the private `workspace/` folder. Use **Show preview** to stream the everyday model’s reasoning when you want it.

After source changes, run `./build.sh` and relaunch the app. The initial setup and build require no model download or API credentials.

## Optional features

| Feature | Setup |
| --- | --- |
| **Deep Thinking** | Get an Apple Silicon [llama.cpp release](https://github.com/ggml-org/llama.cpp/releases) and keep `llama-server` and its companion libraries together in `Local/llama/`. Place a compatible tool-calling, reasoning-capable GGUF at `Local/Muse.gguf`. Spice switches between one loaded backend at a time. The previously used Muse filename is still recognized. |
| **Approved Research links** | Install Python 3. Spice can read approved URLs directly, including with Python from an optional runtime. Citation titles expand to show the excerpts used in the answer. |
| **General web search** | Install native Python 3.14 (`brew install python@3.14`), then run `./setup-research.sh`. This installs a pinned SearXNG revision in `Local/SearXNG/` and creates a local secret. Spice starts it on `127.0.0.1:8888` when needed. |
| **Wikipedia** | In Research settings, enter a Wikimedia username. Use `wikipedia: Apollo 11` or paste an English Wikipedia article link. Spice retrieves article introductions via the read-only API and cites the article URLs. |
| **Push-to-talk and spoken replies** | Install native Python 3.12 (`brew install python@3.12`), then run `./setup-voice.sh`. It installs the voice runtime under `Local/voice/` and caches [Whisper](https://huggingface.co/Systran/faster-whisper-medium) and [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) weights. Allow microphone access when macOS asks. |
| **Hands-free input** | Enable **Hey Spice** and allow Speech Recognition. Say “Hey Spice” followed by your request. This requires an available on-device English recognizer. Optional background listening keeps Spice running after the window closes. |

General Research search phrases go to the configured SearXNG instance and its search providers. Direct lookups contact the chosen source. The question and local workspace context stay on the Mac. Research has a separate model context and no workspace or memory tools.

## Workspace and memory

Workspace tools can search, read, write, and edit files, and run Python in a sandbox. New projects typically get their own folder inside the selected workspace. The conversation shows per-turn diffs and check output. **Undo this turn** restores eligible files during the current chat and skips files that changed afterward.

Prescience is a local Markdown vault. Spice reads `SOUL.md` and `Safeguards.md`, applies preferences, and retrieves related notes. You can review what it recalled or saved, exclude a note from the next turn’s automatic recall, and open notes from the graph or note list. With Obsidian installed, note clicks and **Open vault** open in Obsidian. Without it, notes open in macOS’s default app for Markdown files and **Open vault** opens the folder in Finder. Edit the two directive notes in the vault. Running setup again preserves the existing files.

## Configuration

These are optional environment variables for terminal launches. Path overrides use local paths; use absolute paths for portability. Launch from the shell that has the settings with `build/Spice.app/Contents/MacOS/Spice`.

| Variable | Purpose |
| --- | --- |
| `SPICE_OMLX_CLI` | Path to an alternate `omlx-cli` executable. |
| `SPICE_MLX_MODEL` | Default MLX model folder. A model selected in the app takes precedence. |
| `SPICE_LLAMA_SERVER` and `SPICE_MUSE_MODEL` | Paths to the optional llama.cpp server and GGUF. |
| `SPICE_PYTHON` | Python executable for SearXNG setup, workspace tools, and direct Research. SearXNG setup requires native Python 3.14. |
| `SPICE_VOICE_PYTHON` | Native Python 3.12 executable used when creating the voice environment. |
| `SPICE_WHISPER_MODEL` | Local CTranslate2 Whisper model directory. Use the same override when running voice setup and launching Spice. |
| `SPICE_ESPEAK_PREFIX` | Optional eSpeak NG installation prefix for a custom voice setup. |
| `SPICE_LOG_DIR` | Model log directory. Defaults to `~/Library/Application Support/Spice`. |
| `SPICE_NO_PROMPT_CACHE=1` | Disable the everyday model’s RAM prompt cache for comparisons. |

## Repository layout

| Path | Contents |
| --- | --- |
| `Sources/` | Native Swift app, model orchestration, workspace tools, and edit review. |
| `Studio/` | WebKit interface and Python workers. `Studio/research.py` defines the public Research allowlist. |
| `Setup/` | Generic Prescience templates and optional runtime dependencies. |
| `Local/`, `Prescience/`, `workspace/`, `build/` | Ignored local models, runtimes, settings, personal notes, project files, and build output. |

## Smoke checks

Run these directly from the checkout after building. Use fresh temporary folders for tests that write files.

```sh
spice=build/Spice.app/Contents/MacOS/Spice
"$spice" --check-tools "$(mktemp -d)"
"$spice" --check-research https://docs.python.org/3/library/pathlib.html
"$spice" --check-voice
"$spice" --check-switch "$(mktemp -d)"
```

The workspace check needs Python. Research needs the everyday model, Python, and network access. The voice and model-switch checks require their optional setup.
