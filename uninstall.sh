#!/usr/bin/env bash
# Melepas Llama_server_lokal: hentikan server, hapus service & penerusan Tailscale,
# hapus perintah llama-lokal. Model, llama.cpp, dan config.env TIDAK dihapus.
set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
CONFIG="$ROOT/config.env"
SERVICE=llama-server
UNIT="/etc/systemd/system/$SERVICE.service"
MARKER="Llama_server_lokal"

PORT=8080
TAILSCALE=0
if [[ -f $CONFIG ]]; then
  # shellcheck disable=SC1090
  source "$CONFIG"
fi

# server mode manual
if [[ -f $ROOT/run/server.pid ]]; then
  kill "$(<"$ROOT/run/server.pid")" 2>/dev/null || true
  rm -f "$ROOT/run/server.pid"
  echo "✔ server manual dihentikan"
fi

# service systemd (hanya yang dibuat repo ini)
if [[ -f $UNIT ]] && grep -q "$MARKER" "$UNIT"; then
  sudo systemctl disable --now "$SERVICE" || true
  sudo rm -f "$UNIT"
  sudo systemctl daemon-reload
  echo "✔ service $SERVICE dihapus"
  latest=$(find "$ROOT/backup" -name "$SERVICE.service.*" 2>/dev/null | sort | tail -1 || true)
  if [[ -n $latest && -t 0 ]]; then
    read -r -p "Pulihkan unit lama dari cadangan ${latest##*/}? (y/n) [n]: " ans
    if [[ $ans =~ ^[YyIi] ]]; then
      sudo install -m 644 "$latest" "$UNIT"
      sudo systemctl daemon-reload
      echo "✔ unit lama dipulihkan (belum dinyalakan; jalankan: sudo systemctl enable --now $SERVICE)"
    fi
  fi
fi

# service user kontrol jarak jauh
if [[ -f $HOME/.config/systemd/user/llama-control.service ]]; then
  systemctl --user disable --now llama-control >/dev/null 2>&1 || true
  rm -f "$HOME/.config/systemd/user/llama-control.service"
  systemctl --user daemon-reload || true
  echo "✔ service llama-control dihapus"
fi

# penerusan Tailscale
if [[ $TAILSCALE == 1 ]] && command -v tailscale >/dev/null; then
  tailscale serve --tcp "$PORT" off >/dev/null 2>&1 || sudo tailscale serve --tcp "$PORT" off >/dev/null 2>&1 || true
  tailscale serve --tcp "${CONTROL_PORT:-$((PORT + 1))}" off >/dev/null 2>&1 || true
  echo "✔ penerusan Tailscale port $PORT dimatikan"
fi

if [[ -L $HOME/.local/bin/llama-lokal ]]; then
  rm -f "$HOME/.local/bin/llama-lokal"
  echo "✔ perintah llama-lokal dihapus"
fi

echo "Selesai. Model, llama.cpp, dan $CONFIG tidak disentuh."
