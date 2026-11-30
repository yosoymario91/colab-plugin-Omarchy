# Google Colab Plugin for Omarchy

An Omarchy 4 status bar widget (`yosoymario.colab`) that monitors and controls your Google Colab runtimes directly from the top bar using Google's official [`google-colab-cli`](https://github.com/googlecolab/google-colab-cli).

Built for laptops without local GPU hardware that still want live GPU telemetry, sparklines, and running model metrics when working on Google Colab.

## Features

- **Top-bar status badge:** Dimmed icon when idle; lights up with your active accelerator (`T4`, `L4`, `A100`, `H100`, `CPU`) when a runtime is running.
- **Live GPU telemetry & sparklines:**
  - Side-by-side **GPU Util %** and **VRAM %** sparkline charts (`Canvas`, no idle animation loop).
  - Separate visual progress bars for **VRAM**, **GPU Compute %**, and **System RAM**, plus live temperature (`°C`) and power draw (`W / limit W`).
  - Active GPU compute processes (`nvidia-smi` PIDs and per-process VRAM).
- **Running AI model detection:**
  - Automatically detects local inference servers running on your Colab VM (`ollama`, `vllm`, `sglang`, `llama.cpp`, and OpenAI-compatible servers).
  - Reads Prometheus `/metrics` from `vllm`, `sglang`, and `llama.cpp` to display **tok/s**, **active requests**, **prompt/generated token totals**, **KV cache %**, and a live **throughput sparkline**.
- **Session controls & compute units:**
  - View compute unit (CU) balance and hourly burn rate.
  - One-click **Sign in**, **Start runtime** (`T4`, `L4`, `A100`, `CPU`), **Open in browser**, **Open SSH shell**, and **Stop runtime**.
- **Manual + Auto refresh:**
  - Defaults to **Manual** mode (zero background API polling and zero automatic `colab exec` probes, so it never keeps a paid runtime alive unintentionally).
  - Flip the in-panel **Manual / Auto** toggle (or press `A`) whenever you want live background/open-panel updates.

## Requirements

- [Omarchy](https://omarchy.org/) 4 (Quickshell bar)
- Google's official [`google-colab-cli`](https://github.com/googlecolab/google-colab-cli):
  ```bash
  uv tool install google-colab-cli
  # or: pip install google-colab-cli
  ```
- For `colab ssh`, an SSH key at `~/.ssh/id_ed25519.pub` (or `id_ecdsa.pub`):
  ```bash
  ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519
  ```

## Installation

Review the source before installing — Omarchy shell plugins run inside the user's Quickshell session.

```bash
omarchy plugin add https://github.com/yosoymario91/colab-plugin-Omarchy --enable
```

Then click the **Colab** icon in your top bar and click **Sign in to Colab** (opens a terminal for the one-time Google OAuth flow via `colab usage`).

## Usage & Shortcuts

- **Left-click bar icon:** Open / close the Colab panel
- **Right-click bar icon:** Manual refresh + probe active VM
- **`R`** (inside panel): Refresh & probe VM telemetry
- **`A`** (inside panel): Toggle Manual / Auto refresh
- **`Esc`:** Close panel

### Settings (`~/.config/omarchy/shell.json`)

| Key | Default | Description |
| --- | --- | --- |
| `autoRefresh` | `false` | Background status polling + 15s live VM probing while the panel is open |
| `refreshSeconds` | `60` | Background polling interval in seconds when `autoRefresh` is `true` |
| `showGpuLabel` | `true` | Show active GPU name next to the bar icon |

## Privacy & Safety

- Uses Google's official `google-colab-cli` and its OS keyring credentials — never prompts in the background, never scrapes the web UI, and stores no separate tokens.
- All remote VM output is strictly size-bounded, sanitized, and rendered as `Text.PlainText` in QML.
- No telemetry or external servers — communicates only with Google Colab through `google-colab-cli`.

## Uninstall

```bash
omarchy plugin remove yosoymario.colab --yes
```

## License

MIT — see [LICENSE](LICENSE).
