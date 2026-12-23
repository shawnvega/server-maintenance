---
name: setup-hermes
description: >-
  Use this skill when provisioning, configuring, troubleshooting, or upgrading the Hermes
  desktop agent container on Debian (192.168.4.12), connecting it to LiteLLM on Pi 5,
  or managing custom Docker build stacks in Ansible.
---

# Hermes Desktop Setup & Management

This skill guides the provisioning, lifecycle management, verification, and troubleshooting of the **Hermes Desktop Agent** on `192.168.4.12` connected to **LiteLLM / Ollama** running on Pi 5 (`192.168.4.5`) and the host Mac (`192.168.4.8`).

For in-depth troubleshooting of specific errors or deep architectural background, refer to:
* **[references/gotchas.md](references/gotchas.md)**: 16 battle-tested gotchas, symptoms, root causes, and fixes.
* **[references/ecosystem-research.md](references/ecosystem-research.md)**: Research on LiteLLM packaging, Chromium shared memory, TrueColor, and auth handshakes.

---

## Quick Triage Decision Matrix

When encountering issues, locate your symptom below for the instant verified fix:

| Symptom / Error | Root Cause | Instant Resolution |
|---|---|---|
| Countdown banner `"─ retrying in 30s"` & `unsafe_control_permissions` | `/opt/data` workspace directory is world-writable (`0777`) | `ssh shawn@192.168.4.19 'chmod 755 /home/shawn/docker/hermes/data'` |
| Web UI or TUI status bar displays `opus 4.6` despite `.env` | Hermes reads model config from `/opt/data/config.yaml`, ignoring Docker env vars | `ssh shawn@192.168.4.19 "docker exec hermes-gateway /opt/hermes/.venv/bin/hermes config set model.default coding-26b && docker restart hermes-gateway"` |
| `OCI runtime create failed: not a directory` on `/etc/timezone` | Fedora lacks `/etc/timezone`; Docker created it as a directory | `ssh shawn@192.168.4.19 'sudo rm -rf /etc/timezone'` and mount only `/etc/localtime:ro` |
| `pipx install "litellm[proxy]"` fails on macOS with PyO3 / maturin errors | macOS default Python 3.15 lacks pre-built wheels | `pipx install --python /opt/homebrew/bin/python3.12 "litellm[proxy]"` |
| `curl http://192.168.4.8:4000/health` returns HTTP 500 Internal Server Error | LiteLLM stateless Prisma DB exception bug | **Benign**. Never use `/health`. Probe `GET /v1/models` instead. |
| Build hangs on `/usr/libexec/docker/cli-plugins/docker-buildx bake` | Deadlocked BuildKit session from abnormal termination | `ssh shawn@192.168.4.19 'pkill -f docker-buildx'` then re-run `./run.sh upgrade --tags docker --limit 192.168.4.19` |
| LiteLLM access logs show 404 for `GET /api/tags` and `POST /api/show` | Hermes model name starts with `ollama/`, triggering native route probes | Model aliasing: Use alias `coding-26b` and `provider: custom` to force OpenAI wire routes (`/v1/*`) |
| `curl: (56) Recv failure` immediately after starting container | s6-overlay init stages require 10–15s for migrations and uvicorn | Allow cold-boot grace period (~15s) until `HERMES_DASHBOARD_READY` appears in logs |
| Voice dictation / mic fails or disabled in dashboard | Insecure HTTP origin (`getUserMedia`) or missing STT backend | Run `./run.sh setup-whisper` and enable `chrome://flags/#unsafely-treat-insecure-origin-as-secure` |
| Web UI model switcher only shows `coding-26b` | Bare `custom` provider probes `/models` without auth (HTTP 401) | Define `providers.litellm` in `config.yaml` with Bearer key and restart gateway |

---

## 1. Quick Reference & Architecture

* **Host Machine (`192.168.4.19`)**:
  * OS: Fedora Linux 43 x86_64, Btrfs root.
  * Hardware: Intel Core i5-8200Y (2 cores / 4 threads), 8GB RAM.
  * **Resource Allocation**:
    * `hermes-gateway`: `mem_limit: 5120m`, `mem_reservation: 1024m`, `cpus: 2.5`.
    * `hermes-desktop`: `mem_limit: 1536m`, `mem_reservation: 512m`, `cpus: 1.0`.
    * `open-webui`: `mem_limit: 1536m`, `mem_reservation: 512m`, `cpus: 1.0`.
    * Preserves ~3GB RAM for Fedora system overhead and desktop services.
* **Hermes & WebUI Stack (`compose/192.168.4.19/`)**:
  * **`hermes-gateway`** (Ports **`9119`** WebUI & **`8642`** OpenAI API): Core agent runtime, tool execution engine, session store, authenticated REST/WebSocket dashboard, and native OpenAI-compatible API server (`hermes-gateway:custom`).
  * **`hermes-desktop`** (Port **`6081`**, optional `desktop` profile): Sandboxed virtual desktop (`hermes-desktop:minimal`) running `Xvfb` (display `:1`, 1280x800 24-bit TrueColor), `openbox`, `lxterminal`, `chromium` (`--no-sandbox`), and `noVNC` via `websockify`.
  * **`open-webui`** (Port **`3000`**): Rich ChatGPT-style chat interface (`ghcr.io/open-webui/open-webui:main`) pre-configured with dual backends: Hermes Agent (`http://192.168.4.19:8642/v1`) and LiteLLM (`http://192.168.4.5:4000/v1`).
  * **Shared Workspace**: `/home/shawn/docker/hermes/data` mounted to `/opt/data` (gateway) and `/home/hermes/workspace` (desktop).
* **LLM & Audio STT Provider**:
  * Engine (Host Mac at `192.168.4.8`): Local Ollama serving 3 local coding models (`gemma4:12b-mlx-code`, `gemma4:26b-mlx-code`, `gemma4:31b-mlx-code` on port `11434`) + local MLX Whisper (`:8080`), protected by macOS PF firewall whitelist.
  * Central Proxy (Pi 5 at `192.168.4.5:4000`): Dockerized LiteLLM proxy with Bearer token authentication (`sk-hermes-mac-secret`), managed via `compose/192.168.4.5/litellm` and `./run.sh litellm`.
  * Configuration: `compose/192.168.4.5/litellm/config/litellm_config.yaml` declaring aliases `openrouter-free` (default), `gemma4-26b-free`, `google/gemma-4-26b-a4b-it` (26B paid route), `gemma4-26b-paid`, `google/gemma-4-31b-it` (31B universal backup), `gemma4-31b-paid`, `coding-12b`, `coding-26b` (local primary), and `coding-31b` for LLM, plus `whisper` for `audio_transcription`. See [mlx-whisper/SKILL.md](../mlx-whisper/SKILL.md).

### Coding Models Quick Reference & Usage
| Model Alias | Underlying Backend | Footprint / Notes | Best Used For |
|---|---|---|---|
| `openrouter-free` | OpenRouter `openrouter/free` | **Default**: Cloud auto-router (`$0`), falls back to `coding-26b` -> `google/gemma-4-26b-a4b-it` -> `google/gemma-4-31b-it` | General-purpose agentic & coding tasks with zero local GPU load |
| `gemma4-26b-free` | OpenRouter `google/gemma-4-26b-a4b-it:free` | Cloud free tier (`$0`), falls back to `coding-26b` -> `google/gemma-4-26b-a4b-it` -> `google/gemma-4-31b-it` | Direct Gemma 4 26B free routing (subject to shared pool limits) |
| `google/gemma-4-26b-a4b-it` / `gemma4-26b-paid` | OpenRouter `google/gemma-4-26b-a4b-it` | **Cloud 26B fallback**: High uptime, 256K ctx | Resilient cloud fallback when free tier pool is rate-limited |
| `google/gemma-4-31b-it` / `gemma4-31b-paid` | OpenRouter `google/gemma-4-31b-it` | **Universal Cloud Backup**: Dense 31B, 256K ctx | Universal safety net fallback across all models (local Mac & cloud) |
| `coding-12b` | Mac Ollama `gemma4:12b-mlx-code` | ~7.7 GB, falls back to `google/gemma-4-31b-it` | Fast interactive edits, simple functions, low resource consumption |
| `coding-26b` | Mac Ollama `gemma4:26b-mlx-code` | ~17 GB, falls back to `google/gemma-4-26b-a4b-it` -> `google/gemma-4-31b-it` | **Local baseline**: Balanced general-purpose coding agent workflows |
| `coding-31b` | Mac Ollama `gemma4:31b-mlx-code` | ~19 GB, falls back to `google/gemma-4-31b-it` | Complex multi-file reasoning, deep refactoring, complex logic |

*(OpenRouter API key is stored encrypted as `openrouter_api_key` in `vars/vault.yml` and templated into `~/docker/litellm/.env` via `compose/192.168.4.5/litellm/.env.j2`.)*

#### How to Switch Between Coding Models
1. **In-Chat Hot-Swapping (Mid-Session)**:
   Inside any active Hermes web chat session, TUI, or gateway client, type:
   ```text
   /model coding-12b
   /model coding-26b
   /model coding-31b
   ```
2. **Persistent Default Model Switching**:
   To change the default model loaded across new sessions:
   ```bash
   ssh shawn@192.168.4.19 "docker exec hermes-gateway /opt/hermes/.venv/bin/hermes config set model.default coding-31b && docker restart hermes-gateway"
   ```

### Core Invariants

> [!IMPORTANT]
> 1. **Workspace Permissions (`0755`)**: Host directory `/home/shawn/docker/hermes/data` must strictly be mode `0755` (`go-w`) and owned by UID 1000 (`shawn`). Never use `0777` (world-writable), which trips Hermes internal security gates (`unsafe_control_permissions`) and traps the chat UI in an endless 30s reconnect loop.
> 2. **Fedora Timezone**: Fedora has no `/etc/timezone`. Mount **only** `/etc/localtime:/etc/localtime:ro`.
> 3. **LiteLLM Health Probes**: Never use `/health` to evaluate LiteLLM proxy status (stateless mode returns 500 due to an upstream Prisma check bug). Probe `GET /v1/models` instead.
> 4. **Model Configuration Precedence & Provider Declaration**: Hermes reads model definitions from `/opt/data/config.yaml`. To ensure the Web UI model switcher populates all coding models (`coding-12b`, `coding-26b`, `coding-31b`), LiteLLM must be declared under `providers.litellm` with Bearer auth and `model.provider: litellm` (bare `provider: custom` discovery probes fail with 401). Ansible automatically pre-seeds `config.yaml` on fresh deployments using `compose/192.168.4.19/hermes/config.yaml.j2`.

---

## 2. Operational Runbook

### Step 1: Manage LiteLLM Proxy on Pi 5

LiteLLM runs as a Docker container on Raspberry Pi 5 (`192.168.4.5:4000`), routing requests to OpenRouter (cloud free tier) and local Ollama (`192.168.4.8:11434`) / MLX Whisper (`192.168.4.8:8080`) on the host Mac.

#### Deploy or Restart LiteLLM
```bash
./run.sh litellm
```

Verify models from terminal (never use `/health`; probe `/v1/models`):
```bash
curl -s -H "Authorization: Bearer sk-hermes-mac-secret" http://192.168.4.5:4000/v1/models
```

#### Host Mac Ollama Network Isolation (macOS PF)
If restricting Ollama (`11434`) or Whisper (`8080`) on the host Mac, use macOS Packet Filter anchors (`/etc/pf.anchors/`):
```bash
sudo pfctl -vnf /etc/pf.anchors/<anchor>.rules
sudo pfctl -a <anchor> -f /etc/pf.anchors/<anchor>.rules
sudo pfctl -a <anchor> -sr
```

---

### Step 2: Deploy / Rebuild Hermes & Open-WebUI on `192.168.4.19`

Ansible manages the synchronization of `compose.yml`, `Dockerfile*`, `config/supervisord.conf`, `.env`, and baseline `config.yaml`:
```bash
# Deploy Hermes stack (Gateway + Desktop)
./run.sh hermes

# Bypass the 4.0 loadavg gate when 192.168.4.19 is running a Btrfs rebalance or scrub
./run.sh hermes -e "load_threshold=20"

# Deploy Open-WebUI stack
./run.sh open-webui

# Or update all docker stacks on Fedora simultaneously
./run.sh upgrade --tags docker --limit 192.168.4.19
```

> [!NOTE]
> Ansible automatically:
> 1. Verifies system loadavg is below threshold (`4.0`).
> 2. Pre-creates `/home/shawn/docker/hermes/data` with strict mode `0755`.
> 3. Pre-seeds `/home/shawn/docker/hermes/data/config.yaml` if missing (via `config.yaml.j2`).
> 4. Builds `hermes-desktop:minimal` and restarts containers with `--remove-orphans`.

---

### Step 3: Automated Verification (Recommended)

Verify the entire stack in a single automated pass using the verification runner:
```bash
./run.sh test-hermes
```

This automated suite tests:
1. Local & remote LiteLLM proxy reachability (`HTTP 200` on `/v1/models`).
2. SSH reachability to `192.168.4.19`.
3. Host system load and memory headroom.
4. Workspace directory permissions (`0755`).
5. Container lifecycle (`hermes-gateway` and `hermes-desktop`).
6. Virtual Desktop port `6080` (supervisor `novnc`).
7. TUI gateway bootstrap & WebSocket grant ticket (`gateway_bootstrap.py` as UID 1000).
8. Container-to-Mac cross-host LiteLLM reachability.
9. Active Hermes profile model (`coding-26b`).
10. End-to-end chat completion inference.
11. Local MLX Whisper STT pipeline reachability.
12. GitHub CLI (`gh`) availability and configuration in `hermes-gateway` and `hermes-desktop`.
13. Java 21, Kotlin compiler, and Gradle toolchain availability in `hermes-gateway`.
14. Outbound SSH access from Hermes to cluster nodes (`192.168.4.5`, `192.168.4.18`).

---

### Step 4: Ad-Hoc / Manual Inspection Commands

If debugging a specific component manually:

#### A. Container Status & Startup Logs
```bash
# Check container status
.venv/bin/ansible 192.168.4.19 -m command -a "docker ps --filter name=hermes"

# Check gateway logs (look for HERMES_DASHBOARD_READY)
.venv/bin/ansible 192.168.4.19 -m command -a "docker logs hermes-gateway --tail 30"

# Check desktop sandbox logs
.venv/bin/ansible 192.168.4.19 -m command -a "docker logs hermes-desktop --tail 30"
```

#### B. Internal TUI Gateway Bootstrap & Workspace Permissions
```bash
.venv/bin/ansible 192.168.4.19 -m command -a "docker exec -u hermes hermes-gateway /opt/hermes/.venv/bin/python /opt/hermes/ui-tui/scripts/gateway_bootstrap.py"
```
*Expected Output:* JSON payload containing `url: ws://127.0.0.1:<port>/api/ws` and `hermes-gateway-ticket`.

#### C. LiteLLM Model Catalog & Inference Completion
```bash
# Model catalog check
.venv/bin/ansible 192.168.4.19 -m command -a "docker exec hermes-gateway curl -s -H 'Authorization: Bearer sk-hermes-mac-secret' http://192.168.4.5:4000/v1/models"

# End-to-end inference test
.venv/bin/ansible 192.168.4.19 -m command -a "docker exec hermes-gateway curl -s -X POST http://192.168.4.5:4000/v1/chat/completions -H 'Content-Type: application/json' -H 'Authorization: Bearer sk-hermes-mac-secret' -d '{\"model\": \"coding-26b\", \"messages\": [{\"role\": \"user\", \"content\": \"ping\"}], \"max_tokens\": 100}'"
```

#### D. Profile Management via `hermes` CLI
```bash
# Check resolved model configuration
.venv/bin/ansible 192.168.4.19 -m command -a "docker exec hermes-gateway /opt/hermes/.venv/bin/hermes config get model"

# Update profile manually if needed
.venv/bin/ansible 192.168.4.19 -m command -a "docker exec hermes-gateway /opt/hermes/.venv/bin/hermes config set model.default coding-26b"
.venv/bin/ansible 192.168.4.19 -m command -a "docker exec hermes-gateway /opt/hermes/.venv/bin/hermes config set model.provider custom"
.venv/bin/ansible 192.168.4.19 -m command -a "docker exec hermes-gateway /opt/hermes/.venv/bin/hermes config set model.base_url http://192.168.4.5:4000/v1"
.venv/bin/ansible 192.168.4.19 -m command -a "docker exec hermes-gateway /opt/hermes/.venv/bin/hermes config set model.api_key sk-hermes-mac-secret"
.venv/bin/ansible 192.168.4.19 -m command -a "docker restart hermes-gateway"
```

#### E. Kanban Board & Profile Diagnostics
* **Profile `state.db` Location**: Profile-scoped Kanban workers (`coder`, `reviewer`, `code-project-manager`) record sessions in `/opt/data/profiles/<profile>/state.db`, **not** `/opt/data/state.db`.
* **Safe Task Mutations**: Always use `hermes kanban` CLI (`list`, `show`, `edit`, `reclaim`, `set-model`) as `-u hermes` inside `hermes-gateway`:
  ```bash
  # Inspect task status and runs
  ssh shawn@192.168.4.19 "docker exec -u hermes hermes-gateway /opt/hermes/.venv/bin/hermes kanban show <task_id>"

  # Reclaim a stalled running task and stop lingering worker PIDs
  ssh shawn@192.168.4.19 "docker exec -u hermes hermes-gateway /opt/hermes/.venv/bin/hermes kanban reclaim <task_id> --reason 'manual restart'"
  ```
* **SQLite Inspection Over SSH**: Pipe Python via stdin (`<<'EOF'`) to avoid shell-quoting issues when querying `kanban.db` or `profiles/<profile>/state.db`.
* **Profile `SOUL.md` vs. Repo `AGENTS.md`**: Keep `compose/192.168.4.19/hermes/profiles/*/SOUL.md` language-agnostic and sync live edits to `/home/shawn/docker/hermes/data/profiles/<profile>/SOUL.md` on `192.168.4.19`; put repo/toolchain flags (e.g., quiet Gradle flags) in the target project's `AGENTS.md`.

---

## 3. Client Access Endpoints

| Client / Interface | URL / Endpoint | Credentials | Notes |
|---|---|---|---|
| **Open-WebUI Dashboard** | `http://192.168.4.19:3000/` | Initial admin onboarding | Full-featured ChatGPT-style interface with `hermes-agent` and LiteLLM models |
| **Hermes OpenAI API** | `http://192.168.4.19:8642/v1` | Bearer: `API_SERVER_KEY` | OpenAI-compatible endpoint serving `/v1/models` and `/v1/chat/completions` |
| **macOS Native App** | `/Applications/Hermes.app` | Gateway URL: `http://192.168.4.19:9119`<br>User: `admin` / Pass: `hermesadmin` | Select "Remote gateway" mode |
| **Web Chat Dashboard** | `http://192.168.4.19:9119/` | User: `admin` / Pass: `hermesadmin` | In-browser chat, tool execution trace, workspace inspector |
| **Web Virtual Desktop** | `http://192.168.4.19:6081/` | None (sandboxed, `desktop` profile) | Right-click for Openbox menu: LXTerminal, Chromium (`--no-sandbox`), ObConf |

---

## 4. Computer-Use Desktop Tooling & Execution

The `hermes-desktop` container provides a complete sandboxed virtual graphical environment for automated computer use and web automation:
* **Display Configuration**: `Xvfb` running on `:1` at `1280x800x24` (24-bit TrueColor strictly required for pixel inspection and screenshotting).
* **Network Isolation**: `x11vnc` listens strictly on `127.0.0.1:5900` inside the container; external access is brokered via `websockify` on port `6080`.
* **Testing Browser & Screen Automation**:
  ```bash
  # Test screenshot tool inside desktop container
  .venv/bin/ansible 192.168.4.19 -m command -a "docker exec -u hermes hermes-desktop /home/hermes/venv/bin/python -c 'import pyautogui; print(pyautogui.size())'"

  # Verify Chromium launch without sandboxing errors
  .venv/bin/ansible 192.168.4.19 -m command -a "docker exec -u hermes hermes-desktop chromium --version"
  ```

---

## 5. Backup, Session Hygiene & Workspace Recovery

Because `192.168.4.19` has `backup_method=none` in inventory, persistent workspace state in `/home/shawn/docker/hermes/data` must be maintained carefully:

### A. Snapshotting / Backing Up Data Directory
To back up conversation histories, memories, and skills to Pi 5 (`192.168.4.5`):
```bash
ssh shawn@192.168.4.19 "rsync -avz --delete /home/shawn/docker/hermes/data/ shawn@192.168.4.5:/mnt/storage/backups/hermes/"
```

### B. Cleaning Up Old Logs & Caches
If disk space on Fedora root partition becomes constrained:
```bash
# Truncate TUI crash logs
ssh shawn@192.168.4.19 '> /home/shawn/docker/hermes/data/logs/tui_gateway_crash.log'

# Vacuum docker build and container logs
./run.sh cleanup --limit 192.168.4.19 -K
```

### C. Safe Profile Reset
If session databases corrupt, reset runtime state without losing custom skills:
```bash
ssh shawn@192.168.4.19 '
  cd /home/shawn/docker/hermes/data
  rm -rf logs/* cache/* *.sqlite *.sqlite-wal
  chmod 755 .
'
./run.sh test-hermes
```

---

## 6. Documentation Router

Refer to the specialized reference documents for detailed troubleshooting and design rationale:

| Reference Document | Key Topics Covered |
|---|---|
| **[references/gotchas.md](references/gotchas.md)** | • Fedora `/etc/timezone` vs `/etc/localtime`<br>• Pre-pulling new / custom build-from-source stacks<br>• Custom Docker context and permissions sync in Ansible<br>• Mac Python 3.15 wheel build failures with LiteLLM<br>• Jinja ad-hoc templating conflicts (`{{.Name}}`, Go templates)<br>• Headless container exit on non-TTY stdin (`fd=0`)<br>• Dashboard basic auth requirements<br>• Docker compose service renaming conflicts<br>• Cold-boot readiness timing (10–15s)<br>• Openbox menu alternatives & Chromium container flags<br>• Docker BuildKit session deadlock & recovery<br>• TUI reconnect loop (`unsafe_control_permissions`)<br>• Model config in `config.yaml` vs Docker env vars<br>• Container Python env lacking PyYAML (use `hermes config` CLI)<br>• macOS PF firewall configuration for LiteLLM port 4000<br>• Automatic baseline profile seeding via `config.yaml.j2`<br>• Context window mismatch (128k vs 256k) between Ollama & LiteLLM |
| **[references/ecosystem-research.md](references/ecosystem-research.md)** | • LiteLLM Homebrew status & `litellm[proxy]` extras<br>• Chromium shared memory limits (`shm_size: 1gb`)<br>• Alpine (`musl`) vs Debian (`glibc`) for computer-use agents<br>• Debian noVNC & websockify routing / asset paths<br>• Xvfb color depth (24-bit TrueColor) requirements<br>• Handling reasoning models (`reasoning_content`) in LiteLLM<br>• Official multi-arch Docker distribution internals<br>• macOS Desktop App remote gateway protocol & auth flow<br>• LiteLLM `/health` 500 Prisma bug vs `/v1/models`<br>• Hermes native Ollama 404 route probe handling<br>• TUI reconnect backoff ladder mechanism<br>• Model aliasing in LiteLLM (`coding-26b`)<br>• Gateway in-memory daemon state vs profile reloading<br>• Context window resolution & metadata overrides in LiteLLM / Hermes |
