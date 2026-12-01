#!/usr/bin/env bash
# Menjalankan llama-server di foreground sesuai config.env.
# Dipakai oleh service systemd (mode otomatis) dan oleh `llama-lokal start` (mode manual).
set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
CONFIG="${LLAMA_LOKAL_CONFIG:-$ROOT/config.env}"

if [[ ! -f $CONFIG ]]; then
  echo "config tidak ditemukan: $CONFIG (jalankan ./install.sh dulu)" >&2
  exit 2
fi
# shellcheck disable=SC1090
source "$CONFIG"

BIN="${LLAMA_DIR:?LLAMA_DIR kosong di config}/build/bin/llama-server"
if [[ ! -x $BIN ]]; then
  echo "llama-server tidak ditemukan: $BIN (jalankan ./install.sh untuk membangun)" >&2
  exit 2
fi
if [[ ! -d ${MODELS_DIR:?MODELS_DIR kosong di config} ]]; then
  echo "folder model tidak ada: $MODELS_DIR" >&2
  exit 2
fi
if ! find "$MODELS_DIR" -maxdepth 2 -name '*.gguf' -print -quit | grep -q .; then
  echo "PERINGATAN: belum ada file .gguf di $MODELS_DIR" >&2
fi

args=(
  --models-dir "$MODELS_DIR"
  --models-max "${MODELS_MAX:-1}"
  --host "${HOST:-127.0.0.1}"
  --port "${PORT:-8080}"
  --jinja
)
if [[ ${MODELS_AUTOLOAD:-1} != 1 ]]; then
  args+=(--no-models-autoload)
fi
if [[ -n ${MODELS_PRESET:-} ]]; then
  if [[ -f $MODELS_PRESET ]]; then
    args+=(--models-preset "$MODELS_PRESET")
  else
    echo "PERINGATAN: file preset tidak ada, dilewati: $MODELS_PRESET" >&2
  fi
fi
if [[ -n ${CTX_SIZE:-} ]]; then
  args+=(-c "$CTX_SIZE")
fi
if [[ -n ${API_KEY:-} ]]; then
  # lewat env, supaya kunci tidak terlihat di daftar proses
  export LLAMA_API_KEY="$API_KEY"
fi
if [[ -n ${EXTRA_ARGS:-} ]]; then
  # shellcheck disable=SC2206
  args+=($EXTRA_ARGS)
fi

echo "[llama-lokal] $BIN ${args[*]}"
exec "$BIN" "${args[@]}"
