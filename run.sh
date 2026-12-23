#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV_DIR="${SCRIPT_DIR}/.venv"

usage() {
  local exit_code="${1:-0}"
  echo "Usage: $0 [command] [options...]"
  echo ""
  echo "Commands:"
  echo "  ping                 Test SSH connectivity to all servers"
  echo "  backup               Run backup (rpi-clone) on configured servers"
  echo "  backup-data          Run data and Immich sync from 192.168.4.4 to Pi 5"
  echo "  backup-hermes        Run Hermes agent snapshot and sync (192.168.4.12 -> Pi 5)"
  echo "  upgrade              Run full upgrade pipeline on standard servers"
  echo "  upgrade-ro           Run upgrade on read-only Pi (192.168.4.11 OverlayFS cycle)"
  echo "  upgrade-pikvm        Run upgrade on PiKVM (192.168.4.66 pikvm-update & RO restore)"
  echo "  upgrade-termux       Run upgrade on Pixel 5 Termux (192.168.4.15 pkg & proot workloads)"
  echo "  upgrade-all          Run concurrent upgrades across ALL servers (standard + read-only Pi + PiKVM)"
  echo "  upgrade-mac          Run upgrade on local Mac (Homebrew formulae & casks, npm, gh, MAS, macOS)"
  echo "  cleanup              Reclaim disk space (journal vacuum, apt cache, docker prune)"
  echo "  check-btrfs          Inspect Btrfs filesystem health, device errors, scrub & balance"
  echo "  scrub-btrfs          Start Btrfs background scrub on storage pools (default: 192.168.4.5)"
  echo "  migrate-var          Migrate /var to Btrfs RAID 1 pool on 192.168.4.18"
  echo "  restart-vlc          Restart persistent VLC video stream (192.168.4.18)"
  echo "  homepage             Deploy and update Homepage dashboard on Pi 5 (192.168.4.5)"
  echo "  open-webui           Deploy and update Open-WebUI on Fedora (192.168.4.19)"
  echo "  hermes               Deploy and update Hermes agent stack on Debian (192.168.4.12)"
  echo "  esphome              Deploy and update ESPHome Dashboard on Fedora (192.168.4.19)"
  echo "  whisper-19           Deploy and update Faster-Whisper STT on Fedora (192.168.4.19)"
  echo "  litellm              Deploy and update LiteLLM AI gateway on Pi 5 (192.168.4.5)"
  echo "  caddy                Deploy and validate Caddy reverse proxy on Pi 5 (192.168.4.5)"
  echo "  shutdown-php         Decommission and shut down WordPress & PHP workloads"
  echo "  check-host5          Inspect Host 5 (192.168.4.5) standalone upgrade & health status"
  echo "  deploy-host5         Deploy standalone upgrade script to Host 5 (192.168.4.5)"
  echo "  upgrade-host5        Trigger detached standalone maintenance on Host 5 (192.168.4.5)"
  echo "  deploy-automation    Deploy Cockpit systemd services & timers to Pi 5 (192.168.4.5)"
  echo "  setup-vnc            Install & configure Wayland VNC (wayvnc) & 1500x1000 scaling (192.168.4.19)"
  echo "  setup-tailscale      Configure Tailscale remote access & firewalld trust (192.168.4.19)"
  echo "  setup-ftp            Install & configure native vsftpd FTP server for tinyCam (192.168.4.19)"
  echo "  setup-shell          Install bash-completion & configure ~/.inputrc history search (standard servers)"
  echo "  setup-whisper        Install & configure local Apple Silicon MLX Whisper & LiteLLM"
  echo "  test-hermes          Verify Hermes Gateway, Desktop, TUI grant & LiteLLM connectivity"
  echo "  hermes-shell         Open an interactive terminal inside Hermes container (192.168.4.12)"
  echo "  hermes-pat           Configure GitHub PAT and git credentials for Hermes (192.168.4.12)"
  echo "  change-password      Change login password on all servers and PiKVM admin"
  echo "  playbook <file.yml>  Run a custom playbook"
  echo "  raw <command>        Run an ad-hoc shell command on all servers"
  echo ""
  echo "Examples:"
  echo "  $0 ping"
  echo "  $0 backup -K                       # Run block backup (rpi-clone) only"
  echo "  $0 backup-data -K                  # Run data and Immich backup (192.168.4.4 -> Pi 5)"
  echo "  $0 backup-hermes                   # Run Hermes agent backup (192.168.4.12 -> Pi 5)"
  echo "  $0 cleanup -K                      # Clean disk space across standard servers"
  echo "  $0 cleanup --limit 192.168.4.18 -K # Clean disk space on specific host"
  echo "  $0 check-btrfs                     # Check Btrfs health across all Btrfs servers (.4, .5, .18, .19)"
  echo "  $0 check-btrfs --limit 192.168.4.18 # Check Btrfs health on specific host"
  echo "  $0 check-btrfs -e target_hosts=btrfs_storage_servers # Check storage servers only (.4 & .5)"
  echo "  $0 scrub-btrfs                     # Start Btrfs scrub on Pi 5 (192.168.4.5)"
  echo "  $0 scrub-btrfs -e scrub_target=hdds # Start scrub on specific pool (hdds or ssds)"
  echo "  $0 scrub-btrfs --limit 192.168.4.4  # Start scrub on 192.168.4.4"
  echo "  $0 scrub-btrfs --all               # Start scrub across all Btrfs hosts (.4, .5, .18, .19)"
  echo "  $0 migrate-var -K                  # Migrate /var to Btrfs RAID 1 on 192.168.4.18"
  echo "  $0 restart-vlc                     # Restart VLC stream on 192.168.4.18"
  echo "  $0 caddy                           # Deploy & validate Caddy reverse proxy on Pi 5"
  echo "  $0 upgrade -K                      # Standard servers: backup -> OS/Snap -> Docker -> VLC"
  echo "  $0 upgrade-ro -K                   # Read-only Pi (192.168.4.11) upgrade cycle"
  echo "  $0 upgrade-pikvm                   # PiKVM (192.168.4.66) upgrade cycle"
  echo "  $0 upgrade-termux                  # Pixel 5 Termux upgrade cycle (ESPHome, Hermes, Whisper)"
  echo "  $0 upgrade-all -K                  # All servers simultaneously (strategy: free)"
  echo "  $0 upgrade-mac                     # Local Mac upgrade (brew, npm, apps)"
  echo "  $0 upgrade-mac -n                  # Local Mac upgrade dry-run"
  echo "  $0 upgrade --tags os -K            # OS package upgrades only"
  echo "  $0 upgrade --tags snap -K          # Snap package upgrades only"
  echo "  $0 upgrade --tags vlc              # Restart VLC stream only"
  echo "  $0 upgrade --tags docker           # Docker containers only (minimal downtime)"
  echo "  $0 upgrade --skip-tags backup -K   # Skip backup and run OS + Docker upgrades"
  echo "  $0 upgrade --limit 192.168.4.4 -K  # Run on a single server only"
  echo "  $0 change-password -K              # Change password across all servers and PiKVM"
  echo "  $0 raw 'uptime'"
  exit "${exit_code}"
}

if [ $# -eq 0 ]; then
  usage 1
fi

CMD="$1"
shift || true

# Fast-path commands that do not require Ansible or python virtual environment
case "${CMD}" in
  --help|-h|help)
    usage 0
    ;;
  upgrade-mac|upgrade-local)
    exec "${SCRIPT_DIR}/upgrade_mac.sh" "$@"
    ;;
  test-hermes|verify-hermes)
    exec "${SCRIPT_DIR}/.agents/skills/setup-hermes/scripts/verify_hermes.sh" "$@"
    ;;
  hermes-shell|shell-hermes)
    exec "${SCRIPT_DIR}/scripts/hermes_shell.sh" "$@"
    ;;
  hermes-pat|setup-hermes-pat)
    exec "${SCRIPT_DIR}/scripts/setup_hermes_pat.sh" "$@"
    ;;
esac

# Ensure venv exists and is functional for Ansible execution
if [ ! -d "${VENV_DIR}" ] || ! "${VENV_DIR}/bin/python3" --version >/dev/null 2>&1; then
  echo "Virtual environment missing or invalid at ${VENV_DIR}."
  echo "Creating virtual environment and installing dependencies..."
  rm -rf "${VENV_DIR}"
  python3 -m venv "${VENV_DIR}"
  "${VENV_DIR}/bin/pip" install -r "${SCRIPT_DIR}/requirements.txt"
fi

ANSIBLE_ARGS=()
if [ -f "${SCRIPT_DIR}/.vault_pass" ]; then
  ANSIBLE_ARGS+=(--vault-password-file "${SCRIPT_DIR}/.vault_pass")
fi

ANSIBLE_PLAYBOOK=("${VENV_DIR}/bin/ansible-playbook" "${ANSIBLE_ARGS[@]}")
ANSIBLE=("${VENV_DIR}/bin/ansible" "${ANSIBLE_ARGS[@]}")

case "${CMD}" in
  ping)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/ping.yml" "$@"
    ;;
  backup)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/backup.yml" "$@"
    ;;
  backup-data)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/backup_data.yml" "$@"
    ;;
  backup-hermes|hermes-backup)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/backup_hermes.yml" "$@"
    ;;
  upgrade)
    if [[ " $* " == *" --limit 192.168.4.11"* ]] || [[ " $* " == *" --limit readonly_servers"* ]]; then
      exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/readonly_upgrade.yml" "$@"
    elif [[ " $* " == *" --limit 192.168.4.66"* ]] || [[ " $* " == *" --limit pikvm_servers"* ]]; then
      exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/pikvm_upgrade.yml" "$@"
    else
      exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/upgrade.yml" "$@"
    fi
    ;;
  upgrade-ro)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/readonly_upgrade.yml" "$@"
    ;;
  upgrade-pikvm)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/pikvm_upgrade.yml" "$@"
    ;;
  upgrade-termux)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/termux_upgrade.yml" "$@"
    ;;
  upgrade-all)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/upgrade_all.yml" "$@"
    ;;
  cleanup)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/cleanup.yml" "$@"
    ;;
  check-btrfs|btrfs-check|btrfs)
    if [[ " $* " == *" --limit "* ]]; then
      exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/btrfs_check.yml" -e "target_hosts=servers" "$@"
    else
      exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/btrfs_check.yml" "$@"
    fi
    ;;
  scrub-btrfs|btrfs-scrub|scrub)
    if [[ " $* " == *" --all"* ]]; then
      args=()
      for arg in "$@"; do
        [[ "${arg}" != "--all" ]] && args+=("${arg}")
      done
      exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/btrfs_scrub_all.yml" "${args[@]}"
    elif [[ " $* " == *" --limit "* ]]; then
      exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/btrfs_scrub.yml" -e "target_hosts=servers" "$@"
    else
      exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/btrfs_scrub.yml" "$@"
    fi
    ;;
  migrate-var)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/migrate_var_btrfs.yml" "$@"
    ;;
  restart-vlc)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/upgrade.yml" --tags vlc --limit 192.168.4.18 -e "force_vlc_restart=true" "$@"
    ;;
  homepage)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/deploy_homepage.yml" "$@"
    ;;
  open-webui)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/deploy_openwebui.yml" "$@"
    ;;
  hermes)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/deploy_hermes.yml" "$@"
    ;;
  esphome)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/deploy_esphome.yml" "$@"
    ;;
  whisper-19)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/deploy_whisper_19.yml" "$@"
    ;;
  litellm)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/deploy_litellm.yml" "$@"
    ;;
  caddy|proxy)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/caddy.yml" "$@"
    ;;
  shutdown-php)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/shutdown_php.yml" "$@"
    ;;
  check-host5)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/check_host5.yml" "$@"
    ;;
  deploy-host5)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/deploy_host5_maintenance.yml" "$@"
    ;;
  upgrade-host5)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/trigger_host5_upgrade.yml" "$@"
    ;;
  deploy-automation|cockpit-automation)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/deploy_cockpit_automation.yml" "$@"
    ;;
  setup-vnc|vnc)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/setup_vnc.yml" "$@"
    ;;
  setup-tailscale|tailscale)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/setup_tailscale.yml" "$@"
    ;;
  setup-ftp|ftp)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/setup_ftp.yml" "$@"
    ;;
  setup-shell|shell)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/setup_shell.yml" "$@"
    ;;
  setup-whisper|install-whisper)
    exec "${SCRIPT_DIR}/scripts/setup_mlx_whisper.sh" "$@"
    ;;
  change-password|passwd)
    exec "${ANSIBLE_PLAYBOOK[@]}" "${SCRIPT_DIR}/change_password.yml" "$@"
    ;;
  playbook)
    exec "${ANSIBLE_PLAYBOOK[@]}" "$@"
    ;;
  raw)
    exec "${ANSIBLE[@]}" servers -m command -a "$*"
    ;;
  *)
    # If the user passed a playbook file or arbitrary ansible arguments
    if [ -f "${CMD}" ]; then
      exec "${ANSIBLE_PLAYBOOK[@]}" "${CMD}" "$@"
    else
      echo "Unknown command: ${CMD}"
      usage 1
    fi
    ;;
esac
