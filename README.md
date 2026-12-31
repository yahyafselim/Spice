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
| **Deep Thinking** | Get an Apple Silicon [llama.cpp release](https://github.com/ggml-org/llama.cpp/releases) and keep `llama-server` and its companion libraries together in `Local/llama/`. Place a compatible tool-calling, reasoning-capable GGUF in `Local/Models/`. Spice switches between one loaded backend at a time. The previously used Muse filename is still recognized. With Deep Thinking enabled, Auto adapts to the chat task and uses Medium for Research. Choose Low, Medium, High or Maximum (XHigh) to override it for typed and recorded requests. Spice reuses the loaded model when the effective N-gram setting stays the same. |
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
| Everyday | Streams replies and reuses matching prompt prefixes through a RAM-only oMLX cache (512 MB by default). Disk write-through is disabled. Spice requests one concurrent inference and an 8 GB memory guard. With **Show preview** enabled, the request determines the thinking budget on compatible models. |
| Deep Thinking | Requests full GPU offload, Flash Attention, Q8_0 key and value caches, one inference slot and a 32,768-token context by default. Use a compatible llama.cpp build and GGUF. |
| Model switching | Reuses a running backend when the model, context size and N-gram mode match. When switching, Spice waits asynchronously for the old process to exit. **Load now** moves backend startup ahead of the next request. |
| Context | Keeps recent complete turns within a 48,000-byte serialized history budget at Balanced, summarizes older context with excerpts and shortens repetitive tool output. Deep Thinking also limits imported history to the last 24 messages and roughly 2,000 UTF-8 bytes at Balanced per retained message, preserving both ends of long messages. |
| Workspace and Research | Searches files and reads pages of up to 8,000 characters at Balanced. Research starts local search on demand, fetches up to four sources concurrently and selects relevant excerpts for the model. |
| Voice | Loads Whisper and Kokoro on demand and reuses them in a local worker that exits after 25 idle seconds. |
| Studio | Fades the background and voice panel with the orb’s blue-to-amber cycle. The orb targets 30 fps at rest and up to 60 fps during playback. It skips offscreen drawing and uses still frames under Reduce Motion. |

For repeated requests, keep the same model loaded. **New chat** clears chat history. Restart Spice to clear its running inference backend. To compare Everyday caching, quit Spice, launch once normally and once with `SPICE_NO_PROMPT_CACHE=1 build/Spice.app/Contents/MacOS/Spice`, quitting between runs. Repeat the same sequence of prompts in each run. Compare the first request separately from later requests in **Activity → Timings**.

## Inference controls

**Settings → Context window** saves independent choices for Everyday and Deep Thinking. Balanced is the default for both. The size stays fixed through tool calls and automatic continuations. Changing the effective size restarts the backend on the next request. The context meter includes input for the last request. The model also needs room for generated output.

| Preset | Context tokens | Selected notes | Attachment characters | History bytes | File page characters |
| --- | ---: | ---: | ---: | ---: | ---: |
| Efficient | 16,384 | 16 KiB | 8,000 | 24,000 | 4,000 |
| Balanced | 32,768 | 32 KiB | 16,000 | 48,000 | 8,000 |
| Extended | 49,152 | 48 KiB | 24,000 | 72,000 | 12,000 |
| Maximum (Everyday only) | 65,536 | 64 KiB | 32,000 | 96,000 | 16,000 |

Auto chooses once per request using installed memory and the macOS memory pressure level. With normal pressure on a 16 GiB Mac it chooses Extended for Everyday and Balanced for Deep Thinking. At 24 GiB or more it chooses each mode’s highest preset. Warning or critical pressure selects Efficient. If the pressure reading is unavailable, Auto defaults to Balanced or Efficient on smaller machines. These estimates cannot guarantee enough memory for every model. Deep Thinking always caps at 48K. Choose a smaller preset if the Mac becomes sluggish.

The prompt allowance, conversation summary, general recall, Research excerpts and compaction thresholds scale with the window. Each allowance is an upper bound within the combined context. File size limits, note storage pages, generation limits, tool loop safeguards and the oMLX memory guard stay unchanged.

Spice automatically continues after 12 model rounds and records each extension in Activity. A round can request several tools. Each turn allows up to 48 rounds or 96 model-requested tool calls. Spice also pauses after four consecutive tool failures or three identical repetitions of a sequence of one to six tool requests and results. You can stop the turn at any time.

When the context fills during extended work, Spice condenses earlier tool activity. At a safety stop, it saves the request and a short progress report in the current conversation. Review the recent steps and Python checks, then give new guidance or send **continue** for a fresh budget. Reattach any reference files still needed. New chat, switching workspaces or quitting clears this conversation.

- **Auto · Per turn** chooses effort once from the chat request and matched skills before loading Deep Thinking. Simple edits can use Low, implementation Medium, debugging High and architecture work Maximum. The choice stays fixed through tool calls, failed checks and retries to preserve the prompt cache. Research Auto uses Medium. Manual choices stay fixed, and Direct remains an explicit text-only choice.
- **Tool selection** uses smaller tool lists for focused workspace, memory and text tasks. The model can request the full list with `expand_tools`. Mixed or ambiguous requests can start with all tools. Research keeps its separate read-only pipeline.
- **File changes** can replace a repeated whole-file read with a numbered excerpt and line counts. This requires a complete earlier read still in context and matching file contents or tracked edits. Paged reads, unexpected changes, missing originals and explicit full reads fall back to file text. The model can pass `"full": "true"` to `read_file`.
- **Settings → Deep Thinking → N-gram speculative decoding** defaults to Auto. It enables llama.cpp’s `ngram-simple` for High and Maximum, including manual effort selections. Direct, Low and Medium run without it. Choose **Always on** or **Always off** to override Auto across Deep Thinking chat and Research. Everyday is unaffected. No draft model is required.
- Changing the effective N-gram setting restarts the local GGUF backend on the next request. If a tuned or speculative configuration fails to start, Spice retries once with standard settings. Check **Last request context** for the active settings and tools in chat.

### Everyday inference

Spice requests no thinking for greetings and simple tasks such as short rewrites, typo fixes and formatting. With **Show preview** enabled, it requests up to 256 thinking tokens for routine implementation, 512 for debugging or Research, and 1,024 for architecture work. The budget stays fixed across tool calls. Turning off the preview disables Everyday thinking. A model or backend can ignore these hints.

For Qwen3.5 and Qwen3.6, Spice checks the local model configuration and safetensors headers for an embedded multi-token prediction (MTP) head. It requests native MTP only if both are present. A model without draft tensors uses standard decoding. The **Last request context** panel shows the requested mode, cache size and budget. This does not confirm draft acceptance.

To tune the prompt cache, quit Studio and run `build/Spice.app/Contents/MacOS/Spice --tune-everyday` with an optional MLX folder path. The local test warms three synthetic source prefixes, then times two rotations of each at 256, 512 and 1,024 MB. It saves the smallest size within 5% of the fastest in `~/Library/Application Support/Spice/Tuning/everyday-*.json` (or under `$SPICE_LOG_DIR/Tuning/`). Remove the matching profile to restore the default. No chat or vault data is used.

### Optional Metal calibration

Calibration runs only when explicitly requested. Quit Studio first to free memory. Run `build/Spice.app/Contents/MacOS/Spice --tune-metal` for the selected GGUF or append a local GGUF path. It requires `llama-bench` beside `llama-server`. No downloads are needed.

The command compares a small set of batch sizes, microbatch sizes, thread counts, KV cache types and Flash Attention settings. It ranks configurations by estimated time for 512 input and 128 output tokens using three repetitions. Calibration leaves the Studio context settings unchanged. This measures throughput only. Lower precision caches can affect quality, and memory use on longer tasks can vary.

The winner is saved under `~/Library/Application Support/Spice/Tuning/` (or `$SPICE_LOG_DIR/Tuning/`) for the hardware, OS, model and server version. Remove the profile and restart Spice to restore defaults. Normal startup never runs calibration.

## Measuring inference

Open **Activity → Timings** to see backend startup and each model request separately. Times start when Spice submits the request. First output can be reasoning or a tool call. Answer time marks the first answer text. A turn with tools may make several requests.

Spice displays prompt processing, cache use, generated tokens and generation speed when available. A tilde marks an estimate. Muse counts reasoning and answer text separately using the local tokenizer, excluding tool arguments and template markers. The sampled peak is the server process’s resident memory during streaming. It can exclude Metal allocations and should not be used as total model memory.

## Local attachments

Use **Attach files…** to select local files (25 MB each, 8 MB combined extracted text and filenames) for the next successful typed or spoken request. Click a file name to remove it. Spice reads a snapshot when you attach it. Reattach a changed file to refresh it. **New chat** clears pending files.

- Text PDFs use macOS PDFKit. Scanned pages need OCR first. Plain text, Markdown, CSV, JSON and source files use UTF-8.
- DOCX, PPTX, XLSX, EPUB and HTML use a local Python 3 worker with network and file writes disabled. Office extraction reads text and stored cell values. It skips images and does not run macros or recalculate formulas. Expanded archives are limited to 48 MB.
- Spice considers up to 500,000 extracted characters per file and shares a 16,000-character excerpt budget across attachments at Balanced. Mention a heading, page or distinctive term to guide longer document searches. Expand **Local attachment excerpts** in the chat to see the text used.
- Files stay outside Prescience. Research uses the public query field for retrieval and adds local excerpts during answer generation. Answers can quote excerpts and remain in chat history.

## Workspace and memory

Workspace tools can search, read, write, and edit files, and run Python in a sandbox. New projects typically get their own folder inside the selected workspace. The conversation shows per-turn diffs and check output. **Undo this turn** restores eligible files during the current chat and skips files that changed afterward.

Prescience is a local Markdown vault. Spice reads `SOUL.md` and `Safeguards.md`, applies preferences, and retrieves related notes. In **Second brain**, select notes from the graph or list for the next message. The size indicator includes linked sections, counts overlapping notes once and allows 32 KiB combined at Balanced. Remove selections above the message box. Research adds selected notes locally after public retrieval. **Open vault** opens Obsidian if installed or Finder otherwise. Edit the two directive notes in the vault. Running setup again preserves the existing files.

Spice carries requests, replies and brief tool outcomes into later turns. Raw tool results, attachment excerpts and automatic note recalls expire after the turn. Attach a document again if a follow-up needs its original text. Spice filters duplicate automatic recalls and checks previously read file pages for changes before the next model call. Editing a file marks older reads and checks as historical. Spice keeps them in chronological order so the local model can reuse its cached prompt. External changes to an active file page and invalidated memory lookups trigger immediate removal. Asking for exact output keeps Python results available during the turn.

At Balanced, when input exceeds 24,576 tokens for tool-enabled Deep Thinking or 28,672 for Everyday and Direct, Spice releases historical results in a batch. It then condenses older turns and releases older successful lookups as needed, aiming for 4,096 tokens below the trigger at Balanced. Released messages stay out for the rest of the turn. Open **Last request context** to inspect retained tools, released context, earlier excerpts and estimated savings. Deep Thinking and larger Everyday requests use local token counts when supported. A tilde marks estimates. A smaller prompt can still take longer if changing its beginning reduces cache reuse. **New chat** clears the excerpts.

Spice shortens repetitive Python logs and large directory listings before sending them to the model. Edit Review retains Python output up to the workspace runner’s capture limit. Ask for exact output to bypass summarization. Python check results identify failed, passed, and untested files. A failed check can propose a lesson. **Remember** saves the proposed text to a separate linked note in `Prescience/Lessons/`.

### Offline recall and history

Spice indexes eligible Markdown in `Prescience/.search/vault.sqlite` using the system SQLite FTS5 library. It checks file metadata on recall, updates changed notes and falls back to scanning Markdown if indexing fails. Quit Spice and remove only `.search` to rebuild the cache on the next search. Ranking uses keyword rarity, local synonyms, available macOS English word vectors and Wiki links. Automatic recall skips selected sources and preferences. UI requests prioritize workspace design preferences, the Professional UI Design Specification and notes in UI or UI Design. Other explicitly named topic folders can also be matched. Spice ranks branch notes by relevance and fills the remaining context with whole notes or excerpts, then adds up to 8 KiB of general matches at Balanced. The automatic budget accounts for selected notes, attachments, history, tools, skills and reply space. Deep Thinking checks the model’s token count when available. Automatic references can shrink as tool results accumulate. Expand **Prescience used this turn** to review the initial references.

Write simple facts on separate lines, such as “Atlas uses Whisper” and “Whisper depends on Python”. Spice extracts relationships from these sentences and can include a second connection in either direction. A “Related via” excerpt identifies the source of the first link. Verify the connection before relying on it. This works with short English sentences for dependencies, tools, preferences, authors, requests, failures and fixes.

After a chat turn writes files inside a workspace subfolder, Spice updates one latest edits line per top-level folder in Projects.md. It records changed paths and available check results, including partial work on interrupted turns. This does not scan existing folders or track loose files in the workspace root. Handwritten notes stay separate.

Ask “What did the Projects note say on 2026-12-01?” in a tool-enabled chat. The memory tool's `history` action takes a note path and an optional `asOf` date (end of UTC day), timestamp or revision ID. Versions begin when Spice first observes a note. External edits between scans may be missed. Revisions record when Spice saw the text, which can differ from when a fact became true.

**Local retention.** Hidden `.history` contains plain-text snapshots, including superseded text. Deleting a note removes it from current search on the next index refresh. Past snapshots remain on disk. To clear all saved revisions, quit Spice and remove `.history` and `.search` from the vault. Include hidden folders when backing up history. Keep the vault outside shared or synced directories if it must stay on one Mac.

Failed Python checks produce a reviewable lesson at turn end. A passing rerun can include excerpts of intervening changes as a possible fix. Review these for sensitive content before choosing **Remember**. Open a recalled lesson in **Prescience used this turn** to rate it. Local votes in `.feedback` adjust its ranking. Automatic lesson recall uses the workspace folder name.

### Prescience graph

**Second brain** highlights the shortest paths from SOUL to the notes and skills in use during a request. Opening a note or saving a lesson briefly highlights its path. Skill mirrors in `Prescience/Skills/` are generated from the source workflows. Edit the original `SKILL.md` to change a skill.

Spice starts a linked continuation when appending would take a note over 4,000 UTF-8 bytes. Attach the original to include its continuations. Existing long notes can be read with character offsets. For a section index, put `<!-- spice-section-index -->` on a separate line and list each child as `- [[Folder/Section|Section]]`. Attaching the index includes those sections in order. Select a single section to use less model context.

## Native skills

Spice ships local workflows for coding, UI design, research, debugging, writing, and document analysis. Chat ranks whole-word and phrase matches and fits complete skills into the remaining context after accounting for the prompt, attachments, history, tool definitions and reserved space for tools and replies. Smaller guides can fit when a longer one cannot. Automatic note recall uses the remaining room. The selection stays fixed during tool calls. Research mode uses its own workflow. Expand **Last request context** to see which skills were included.

UI skills include offline HTML, CSS and JavaScript examples adapted from the references linked in Prescience’s UI Design notes. Specific requests such as “animated counter”, “modal dialog”, “drag and drop” and “glassmorphism” take priority over broad website prompts. The examples use native browser APIs and require no package downloads. Design workflows cover critique, accessibility, component behavior, motion and local reference patterns. Ask Spice to remember a confirmed design choice for this workspace. The memory action `design` stores it in a Markdown note keyed by the workspace path. Moving a project changes that key. Global preferences still apply across workspaces.

Spice checks static HTML in a temporary WebKit view at 390 and 1280 pixels. The `audit_ui` tool reports possible overflow, clipping, missing labels, small buttons and low contrast on simple backgrounds. The agent receives the findings for correction and retesting. Open **Workspace changes and checks** for reports. Automatic checks are limited to four per turn and look for edited HTML or a sibling index.html after CSS edits. Ask for a specific HTML path to check another entry point. The renderer uses inline styles and up to eight relative CSS files within workspace file limits. Page scripts, images, external resources and live interactions are excluded. A clean report covers only the measured conditions.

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

Run `bash Tests/check-offline.sh` in a macOS desktop session to verify local indexing, revisions, relationship traversal, recall limits, scoped preferences, skill loading, layout findings and inference policy. Pass `--memory-only` to skip WebKit in headless sessions. These checks use temporary fixtures and require no model or network.

Run these directly from the checkout after building. Use fresh temporary folders for tests that write files.

```sh
spice=build/Spice.app/Contents/MacOS/Spice
"$spice" --check-tools "$(mktemp -d)"
"$spice" --check-research https://docs.python.org/3/library/pathlib.html
"$spice" --check-voice
"$spice" --check-switch "$(mktemp -d)"
```

The workspace check needs Python. Research needs the everyday model, Python, and network access. The voice and model-switch checks require their optional setup.
