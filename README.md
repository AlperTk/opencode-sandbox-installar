# opencode-sandbox-installar

Installer and launcher for running the [OpenCode](https://opencode.ai) AI coding assistant inside a Docker sandbox.

## What it does

Provides two sandbox variants:

| Variant | Contents |
|---------|----------|
| **Base** | OpenCode |
| **Coder** | OpenCode + Graphify + Serena + Memory |

Both variants run inside a Docker container. Your project directory is mounted as a volume — your host system stays untouched.

## Requirements

- Docker (installed and running)

## Installation

### Linux / macOS

```bash
cd launcher-installer/linux-macos
bash install-sandbox.sh
```

### Windows

Double-click `launcher-installer/windows/install-sandbox.cmd` or run it from a terminal.

---

Both platforms open an interactive menu:

```
1: Base Variant    (OpenCode)
2: Coder Variant   (OpenCode + Graphify + Serena + Memory)
3: Update API Key
4: Open Global Config Directory
0: Cancel
```

Select a variant. The script pulls the Docker image and installs the launcher to `~/.local/bin/opencode-sandbox`.

## Usage

After installation, run from any project directory:

```bash
# Open in the current directory
opencode-sandbox

# Open in a specific directory
opencode-sandbox --path /path/to/project

# Forward extra arguments to OpenCode
opencode-sandbox --path /path/to/project [opencode args...]
```

## Configuration

Global config directory: `~/.config/opencode-sandbox/`

The installer seeds this directory automatically:

```
~/.config/opencode-sandbox/
├── opencode.jsonc          # OpenCode config (model, provider settings)
├── agents/
│   └── example-agent.md   # Example agent template (disabled)
└── skills/
    └── example-skill/
        └── SKILL.md        # Example skill template (disabled)
```

The default `opencode.jsonc` connects to a local LLM provider (Qwen4-35b) at `http://host.docker.internal:9005/v1`. Edit it to point to your own provider.

### API Key

Set your API key during installation or later via the **"Update API Key"** menu option.  
The key is saved to `~/.config/opencode-sandbox/.env` with `600` permissions.

You can also pass it as an environment variable:

```bash
OPENCODE_API_KEY=your-key opencode-sandbox
```

Any other `KEY=VALUE` lines in the `.env` file are also passed into the container as environment variables. If the same key is set in your host environment, the host environment value takes precedence. Note that the installer's **"Update API Key"** option still overwrites the whole `.env` file.

## Security

Containers run with the following restrictions:

- `--cap-drop=ALL` — all Linux capabilities dropped
- `--security-opt=no-new-privileges` — privilege escalation blocked
- `--user $(id -u):$(id -g)` — runs as your host user
- Config directories are mounted read-only

## License

[LICENSE](LICENSE)
