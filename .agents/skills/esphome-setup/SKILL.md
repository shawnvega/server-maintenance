---
name: esphome-setup
description: >-
  Use this skill when deploying, upgrading, troubleshooting, or pairing the
  ESPHome Dashboard and Remote Build Server on Fedora (192.168.4.19) with
  Home Assistant.
---

# ESPHome Dashboard & Remote Build Server (`192.168.4.19`)

Manages the containerized ESPHome instance (`ghcr.io/esphome/esphome:latest`) on `192.168.4.19` used as a standalone dashboard and **Remote Build Server** for Home Assistant.

## Architecture & Ports
- **Stack path:** `~/docker/esphome` (source: `compose/192.168.4.19/esphome/compose.yml`)
- **Config volume:** `/home/shawn/docker/esphome/config:/config`
- **Network mode:** `host` (required for mDNS discovery of `Known dashboards` and OTA flashing)
- **Ports (must be open in `firewalld` for `192.168.4.0/24`):**
  - `6052/tcp`: ESPHome Web UI Dashboard
  - `6055/tcp`: Remote Build Server WebSocket peer link (`/remote-build/peer-link`)

## Deployment & Upgrades
- Deploy / update stack and `firewalld` rules:
  ```bash
  ./run.sh esphome
  ```
- Included in `192.168.4.19` `docker_stacks` (`inventory.ini`), so `./run.sh upgrade`, `./run.sh upgrade-all`, and `./run.sh cleanup` manage it automatically.

## Pairing with Home Assistant (Remote Build Server)
Do **not** assume ESPHome instances cannot pair with Home Assistant—modern ESPHome supports offloading builds from Home Assistant's ESPHome Device Builder to `.19`:
1. On **`.19`** (`http://192.168.4.19:6052`):
   - **Settings → Build server** → enable **Enable remote build**.
   - Open **Settings → Pairing requests** and keep the tab open during pairing (requests are rejected if the pairing window is not open).
2. On **Home Assistant** (ESPHome Device Builder):
   - **Settings → Send builds** → locate `192.168.4.19` under **Known dashboards** and click **Pair** (or manually pair using `192.168.4.19` port `6055`).
3. Verify the matching security fingerprint / emoji grid on both UIs and accept.

## Verification
```bash
.venv/bin/ansible 192.168.4.19 -m shell -a 'docker ps --filter name=esphome && ss -tlnp | grep -E "6052|6055"'
curl -s -o /dev/null -w "HTTP %{http_code}\n" http://192.168.4.19:6052/
```
