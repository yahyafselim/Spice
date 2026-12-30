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

4. Download a compatible MLX model, such as [Qwen3.5-4B-4bit](https://huggingface.co/mlx-community/Qwen3.5-4B-4bit). If you use the Hugging Face CLI, the command below puts the model in Spice’s model library. You can also use **Workspace and models** to select an existing MLX model folder containing `config.json` and its weights.

   ```sh
   hf download mlx-community/Qwen3.5-4B-4bit --local-dir Local/Models/Qwen3.5-4B-4bit
   ```

5. Select a workspace or start with the private `workspace/` folder. Use **Show preview** to stream the everyday model’s reasoning when you want it.

After source changes, run `./build.sh` and relaunch the app. The initial setup and build require no model download or API credentials.

On Overview, the reasoning preview sits beside the voice orb. Expand **Live activity** inside Conversation for recent events. Use **Settings** for Hey Spice, background listening, spoken replies and voice selection.

## Choosing local models

Drop MLX model folders or GGUF files into `Local/Models/`. Open **Workspace and models** and click the Everyday or Deep Thinking model name to rescan. **Use on next request** selects a model without starting it. **Load now** starts its backend immediately. **Browse…** selects an external folder or file for the next request. Spice remembers each selection and keeps Deep Thinking enabled until you change modes.

- Everyday uses oMLX. Each folder needs `config.json` and compatible weights.
- Deep Thinking uses llama.cpp. Keep split GGUF shards together and select the first. Direct answers require a Muse-compatible template. Tool calling and reasoning support depend on the model.
- Models directly under `Local/` are also discovered. Spice prefers a valid saved selection, then the configured environment path, then the first discovered model sorted by path. Only one backend runs at a time.

## Optional features

| Feature | Setup |
| --- | --- |
| **Deep Thinking** | Get an Apple Silicon [llama.cpp release](https://github.com/ggml-org/llama.cpp/releases) and keep `llama-server` and its companion libraries together in `Local/llama/`. Place a compatible tool-calling, reasoning-capable GGUF in `Local/Models/`. Spice switches between one loaded backend at a time. The previously used Muse filename is still recognized. With Deep Thinking enabled, Auto uses High for chat and Medium for Research. Choose Low, Medium, High or Maximum (XHigh) to override it for typed and recorded requests. Changing effort does not reload the model. |
| **Approved Research links** | Install Python 3. Spice can read approved URLs directly, including with Python from an optional runtime. Citation titles expand to show the excerpts used in the answer. |
| **General web search** | Install native Python 3.14 (`brew install python@3.14`), then run `./setup-research.sh`. This installs a pinned SearXNG revision in `Local/SearXNG/` and creates a local secret. Spice starts it on `127.0.0.1:8888` when needed. |
| **Wikipedia** | In Research settings, enter a Wikimedia username. Use `wikipedia: Apollo 11` or paste an English Wikipedia article link. Spice retrieves article introductions via the read-only API and cites the article URLs. |
| **Push-to-talk and spoken replies** | Install native Python 3.12 (`brew install python@3.12`), then run `./setup-voice.sh`. It installs the voice runtime under `Local/voice/` and caches [Whisper](https://huggingface.co/Systran/faster-whisper-medium) and [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) weights. Allow microphone access when macOS asks. |
| **Hands-free input** | Enable **Hey Spice** and allow Speech Recognition. Say “Hey Spice” followed by your request. This requires an available on-device English recognizer. Optional background listening keeps Spice running after the window closes. |

General Research search phrases go to the configured SearXNG instance and its search providers. Direct lookups contact the chosen source. The question and local workspace context stay on the Mac. Research has a separate model context and no workspace or memory tools.

## Direct answers with Muse

Select **Deep Thinking → Effort → Direct · text only** for rewriting, summarization, and short answers. Spice starts generation in Muse Glimmer’s answer channel. This skips private reasoning and workspace tools. Research can still retrieve sources before the answer. Use Auto for calculations, code, and multi-step tasks. Direct requires llama.cpp with the Muse Glimmer template and the local apply-template endpoint.

## Performance defaults

`./setup.sh` runs the optimized Swift build (`swiftc -O`) and bundles the Studio interface, local skills and Python workers. These settings apply automatically when you use the corresponding feature.

| Area | What Spice does |
| --- | --- |
| Everyday | Streams replies and reuses matching prompt prefixes through a 512 MB RAM-only oMLX cache. Disk write-through is disabled. Spice requests one concurrent inference and an 8 GB memory guard. Enabling **Show preview** requests reasoning with a 512-token budget on compatible models. |
| Deep Thinking | Requests full GPU offload, Flash Attention, Q8_0 key and value caches, one inference slot and a 16,384-token context. Use a compatible llama.cpp build and GGUF. |
| Model switching | Reuses the running backend for the same model. When switching, Spice waits asynchronously for the old process to exit. **Load now** moves backend startup ahead of the next request. |
| Context | Keeps recent complete turns within a 24,000-byte serialized history budget, summarizes older context with excerpts and shortens repetitive tool output. Deep Thinking also limits imported history to the last 12 messages and up to 1,000 characters per retained message. |
| Workspace and Research | Searches files and reads pages of up to 4,000 characters. Research starts local search on demand, fetches up to four sources concurrently and selects relevant excerpts for the model. |
| Voice | Loads Whisper and Kokoro on demand and reuses them in a local worker that exits after 25 idle seconds. |
| Studio | Keeps continuous color changes inside the voice orb, skips drawing it offscreen and uses still frames under Reduce Motion. |

For repeated requests, keep the same model loaded. **New chat** clears chat history. Restart Spice to clear its running inference backend. To compare Everyday caching, quit Spice, launch once normally and once with `SPICE_NO_PROMPT_CACHE=1 build/Spice.app/Contents/MacOS/Spice`, quitting between runs. Repeat the same sequence of prompts in each run. Compare the first request separately from later requests in **Activity → Timings**.

## Measuring inference

Open **Activity → Timings** to see backend startup and each model request separately. Times start when Spice submits the request. First output can be reasoning or a tool call. Answer time marks the first answer text. A turn with tools may make several requests.

Spice displays prompt processing, cache use, generated tokens and generation speed when available. A tilde marks an estimate. Muse counts reasoning and answer text separately using the local tokenizer, excluding tool arguments and template markers. The sampled peak is the server process’s resident memory during streaming. It can exclude Metal allocations and should not be used as total model memory.

## Local attachments

Use **Attach files…** to select up to four local files (25 MB each) for the next successful typed or spoken request. Click a file name to remove it. Spice reads a snapshot when you attach it. Reattach a changed file to refresh it. **New chat** clears pending files.

- Text PDFs use macOS PDFKit. Scanned pages need OCR first. Plain text, Markdown, CSV, JSON and source files use UTF-8.
- DOCX, PPTX, XLSX, EPUB and HTML use a local Python 3 worker with network and file writes disabled. Office extraction reads text and stored cell values. It skips images and does not run macros or recalculate formulas. Expanded archives are limited to 48 MB.
- Spice considers up to 500,000 extracted characters per file and shares an 8,000-character context budget across attachments. Mention a heading, page or distinctive term to guide longer document searches. Expand **Local attachment excerpts** in the chat to see the text used.
- Files stay outside Prescience. Research uses the public query field for retrieval and adds local excerpts during answer generation. Answers can quote excerpts and remain in chat history.

## Workspace and memory

Workspace tools can search, read, write, and edit files, and run Python in a sandbox. New projects typically get their own folder inside the selected workspace. The conversation shows per-turn diffs and check output. **Undo this turn** restores eligible files during the current chat and skips files that changed afterward.

Prescience is a local Markdown vault. Spice reads `SOUL.md` and `Safeguards.md`, applies preferences, and retrieves related notes. In **Second brain**, select up to four nodes from the graph or list for the next message (16 KB combined, including linked sections). Remove selections above the message box. Research adds selected notes locally after public retrieval. **Open vault** opens Obsidian if installed or Finder otherwise. Edit the two directive notes in the vault. Running setup again preserves the existing files.

Spice carries requests, replies and brief tool outcomes into later turns. Raw tool results, attachment excerpts and automatic note recalls expire after the turn. Attach a document again if a follow-up needs its original text. Spice filters duplicate automatic recalls and checks previously read file pages for changes before the next model call. Editing a file marks older reads and checks as historical. Spice keeps them in chronological order so the local model can reuse its cached prompt. External changes to an active file page and invalidated memory lookups trigger immediate removal. Asking for exact output keeps Python results available during the turn.

When input exceeds 12,288 tokens for tool-enabled Deep Thinking or 14,336 for Everyday and Direct, Spice releases historical results in a batch. It then condenses older turns and releases older successful lookups as needed, aiming for 2,048 tokens below the trigger. Released messages stay out for the rest of the turn. Open **Last request context** to inspect retained tools, released context, earlier excerpts and estimated savings. Deep Thinking counts the rendered prompt when the local server supports it. A tilde marks estimates. A smaller prompt can still take longer if changing its beginning reduces cache reuse. **New chat** clears the excerpts.

Spice shortens repetitive Python logs and large directory listings before sending them to the model. Edit Review retains Python output up to the workspace runner’s capture limit. Ask for exact output to bypass summarization. Python check results identify failed, passed, and untested files. A failed check can propose a lesson. **Remember** saves the proposed text to a separate linked note in `Prescience/Lessons/`.

Prescience ranks notes using local keyword rarity, a small set of related terms, and Wiki links. It caps excerpts from each note so other relevant notes have room.

### Prescience graph

**Second brain** highlights the shortest paths from SOUL to the notes and skills in use during a request. Opening a note or saving a lesson briefly highlights its path. Skill mirrors in `Prescience/Skills/` are generated from the source workflows. Edit the original `SKILL.md` to change a skill.

Spice starts a linked continuation when appending would take a note over 4,000 UTF-8 bytes. Attach the original to include its continuations. Existing long notes can be read with character offsets. For a section index, put `<!-- spice-section-index -->` on a separate line and list each child as `- [[Folder/Section|Section]]`. Attaching the index includes those sections in order. Select a single section to use less model context.

## Native skills

Spice ships local workflows for coding, UI design, research, debugging, writing, and document analysis. In chat it selects up to two by matching whole words and phrases in the request. Research mode uses its own workflow. Expand **Last request context** to see which skills were included.

To add a skill, create `Skills/<id>/SKILL.md` with a `---` header containing `name:` and comma-separated `triggers:`, then write the workflow below the closing `---`. Keep each file under 2.4 KB. Choose **Second brain → Refresh** to sync the graph. Spice checks the local skills folder at request time and falls back to bundled skills when the folder is absent. Skill bodies provide instructions to the model using the tools and permissions that Spice already enforces.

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
| `Skills/` | Declarative Markdown workflows bundled with Studio. |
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
