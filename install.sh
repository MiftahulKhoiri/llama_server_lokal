#!/usr/bin/env bash
# Pemasang Llama_server_lokal: membangun/memakai llama-server dari llama.cpp,
# memakai model dari folder model, akses LAN/Tailscale/lokal, mode otomatis atau manual.
#
# Pemakaian:
#   ./install.sh                    interaktif (ditanya satu per satu)
#   ./install.sh --auto -y          otomatis (service systemd), terima semua default
#   ./install.sh --manual -y        manual (jalankan sendiri dengan `llama-lokal start`)
# Opsi lain: --access lan|tailscale|lokal  --models DIR  --port N  --llama-dir DIR  --rebuild
#            --control / --no-control  (kontrol jarak jauh untuk Coding_server di mesin lain)
set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
CONFIG="$ROOT/config.env"
SERVICE=llama-server
UNIT="/etc/systemd/system/$SERVICE.service"
MARKER="Llama_server_lokal"
LLAMA_REPO="https://github.com/ggml-org/llama.cpp"

MODE=""
MODELS_DIR=""
PORT=""
LLAMA_DIR=""
ACCESS=""
REBUILD=0
YES=0
CONTROL=""

c_ok() { printf '\033[32m✔\033[0m %s\n' "$*"; }
c_warn() { printf '\033[33m!\033[0m %s\n' "$*" >&2; }
c_err() { printf '\033[31m✘\033[0m %s\n' "$*" >&2; }
step() { printf '\n\033[1m== %s\033[0m\n' "$*"; }

usage() { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
  case $1 in
    --auto) MODE=auto ;;
    --manual) MODE=manual ;;
    --models) MODELS_DIR=${2:?}; shift ;;
    --port) PORT=${2:?}; shift ;;
    --llama-dir) LLAMA_DIR=${2:?}; shift ;;
    --access) ACCESS=${2:?}; shift ;;
    --no-tailscale) ACCESS=lokal ;;
    --rebuild) REBUILD=1 ;;
    --control) CONTROL=1 ;;
    --no-control) CONTROL=0 ;;
    -y | --yes) YES=1 ;;
    -h | --help) usage; exit 0 ;;
    *) c_err "opsi tidak dikenal: $1"; usage; exit 1 ;;
  esac
  shift
done

# ask "Pertanyaan" default  -> mencetak jawaban (default jika -y / Enter)
ask() {
  local q=$1 def=$2 ans
  if [[ $YES == 1 || ! -t 0 ]]; then
    echo "$def"
    return
  fi
  read -r -p "$q [$def]: " ans
  echo "${ans:-$def}"
}

# confirm "Pertanyaan" y|n
confirm() {
  local ans
  ans=$(ask "$1 (y/n)" "${2:-y}")
  [[ $ans =~ ^[YyIi] ]]
}

# abs_path PATH -> path absolut (~ dibuka; path relatif dianggap dari folder home)
abs_path() {
  local p=${1/#\~/$HOME}
  [[ $p == /* ]] || p="$HOME/$p"
  realpath -m "$p"
}

# ask_dir "Pertanyaan" default -> folder absolut, tidak boleh di dalam folder repo ini
ask_dir() {
  local q=$1 def=$2 p
  while true; do
    p=$(abs_path "$(ask "$q" "$def")")
    if [[ $p == "$ROOT" || $p == "$ROOT"/* ]]; then
      c_warn "jangan di dalam folder repo ($ROOT); pilih folder lain"
      [[ $YES == 1 || ! -t 0 ]] && exit 1
      continue
    fi
    echo "$p"
    return
  done
}

# Nilai lama dari config.env (kalau install ulang) jadi default
if [[ -f $CONFIG ]]; then
  # shellcheck disable=SC1090
  OLD_MODE=$(source "$CONFIG"; echo "${MODE:-}")
  # shellcheck disable=SC1090
  OLD_MODELS=$(source "$CONFIG"; echo "${MODELS_DIR:-}")
  # shellcheck disable=SC1090
  OLD_PORT=$(source "$CONFIG"; echo "${PORT:-}")
  # shellcheck disable=SC1090
  OLD_LLAMA=$(source "$CONFIG"; echo "${LLAMA_DIR:-}")
  # shellcheck disable=SC1090
  OLD_ACCESS=$(source "$CONFIG"
    if [[ -n ${ACCESS:-} ]]; then echo "$ACCESS"
    elif [[ ${HOST:-} == 0.0.0.0 ]]; then echo lan
    elif [[ ${TAILSCALE:-0} == 1 ]]; then echo tailscale
    else echo lokal; fi)
fi

echo "Llama_server_lokal — pemasang llama-server lokal"

# ---------------------------------------------------------------- dependensi
step "1. Memeriksa dependensi"
missing=()
for c in git cmake g++ make curl python3; do
  command -v "$c" >/dev/null || missing+=("$c")
done
if ((${#missing[@]})); then
  c_warn "belum terpasang: ${missing[*]}"
  if confirm "Pasang lewat apt (butuh sudo)?" y; then
    sudo apt-get update
    sudo apt-get install -y git cmake build-essential curl python3
  else
    c_err "dependensi belum lengkap"; exit 1
  fi
fi
c_ok "dependensi lengkap"

# ---------------------------------------------------------------- llama.cpp
step "2. llama.cpp / llama-server"
echo "Folder tempat program llama.cpp (source + hasil build) disimpan."
echo "Ini BUKAN folder model — folder model ditanyakan di langkah 3. Cukup tekan Enter."
if [[ -n $LLAMA_DIR ]]; then
  LLAMA_DIR=$(abs_path "$LLAMA_DIR")
else
  LLAMA_DIR=$(ask_dir "Folder llama.cpp" "${OLD_LLAMA:-$HOME/llama.cpp}")
fi
BIN="$LLAMA_DIR/build/bin/llama-server"

build_llama() {
  if [[ ! -d $LLAMA_DIR/.git ]]; then
    echo "Mengunduh llama.cpp ke $LLAMA_DIR ..."
    git clone --depth 1 "$LLAMA_REPO" "$LLAMA_DIR"
  elif [[ $REBUILD == 1 ]] && confirm "Perbarui llama.cpp (git pull) sebelum build?" y; then
    git -C "$LLAMA_DIR" pull --ff-only
  fi
  echo "Membangun llama-server ($(nproc) core, bisa 10–30 menit di Pi)..."
  cmake -S "$LLAMA_DIR" -B "$LLAMA_DIR/build" -DCMAKE_BUILD_TYPE=Release -DLLAMA_CURL=OFF >/dev/null
  cmake --build "$LLAMA_DIR/build" --config Release --target llama-server -j "$(nproc)"
}

if [[ -x $BIN && $REBUILD == 0 ]]; then
  c_ok "memakai llama-server yang sudah ada: $("$BIN" --version 2>&1 | grep -m1 version || echo "$BIN")"
else
  if [[ ! -d $LLAMA_DIR/.git ]] && ! confirm "llama.cpp belum ada. Unduh & bangun di $LLAMA_DIR?" y; then
    c_err "dibatalkan"; exit 1
  fi
  build_llama
  [[ -x $BIN ]] || { c_err "build gagal: $BIN tidak ada"; exit 1; }
  c_ok "llama-server siap: $BIN"
fi

# ---------------------------------------------------------------- model
step "3. Folder model"
if [[ -n $MODELS_DIR ]]; then
  MODELS_DIR=$(abs_path "$MODELS_DIR")
else
  MODELS_DIR=$(ask_dir "Folder model GGUF" "${OLD_MODELS:-$HOME/models}")
fi
mkdir -p "$MODELS_DIR"
mapfile -t ggufs < <(find "$MODELS_DIR" -maxdepth 2 -name '*.gguf' ! -name '*.part' | sort)
if ((${#ggufs[@]})); then
  c_ok "${#ggufs[@]} model ditemukan di $MODELS_DIR:"
  for f in "${ggufs[@]}"; do
    printf '   - %s (%s)\n' "${f#"$MODELS_DIR"/}" "$(du -h "$f" | cut -f1)"
  done
else
  c_warn "belum ada file .gguf di $MODELS_DIR — taruh model di sana, lalu: llama-lokal restart"
  if ! confirm "Tetap pakai folder model yang masih kosong ini?" n; then
    c_err "dibatalkan; jalankan ulang ./install.sh dan isi folder model yang benar"; exit 1
  fi
fi

PRESET=""
mapfile -t presets < <(find "$MODELS_DIR" -maxdepth 1 -iname '*preset*.ini' | sort)
if ((${#presets[@]})); then
  if confirm "Pakai file preset ${presets[0]##*/}?" y; then
    PRESET=${presets[0]}
  fi
fi

# ---------------------------------------------------------------- mode
step "4. Mode jalan"
if [[ -z $MODE ]]; then
  echo "  1) Otomatis — service systemd, langsung jalan dan nyala sendiri saat Pi boot"
  echo "  2) Manual   — jalankan sendiri dengan: llama-lokal start / stop"
  def=1
  [[ ${OLD_MODE:-} == manual ]] && def=2
  case $(ask "Pilih mode" "$def") in
    2 | manual | m) MODE=manual ;;
    *) MODE=auto ;;
  esac
fi
c_ok "mode: $MODE"

PORT=${PORT:-$(ask "Port" "${OLD_PORT:-8080}")}

step "4b. Akses jaringan"
ts_ok=0
if command -v tailscale >/dev/null && tailscale status >/dev/null 2>&1; then
  ts_ok=1
fi
if [[ -z $ACCESS ]]; then
  echo "  1) LAN + Tailscale + lokal — perangkat di WiFi/LAN yang sama, perangkat di tailnet, dan Pi sendiri"
  echo "  2) Tailscale + lokal       — hanya perangkat di tailnet dan Pi sendiri (tertutup dari WiFi/LAN)"
  echo "  3) Lokal saja              — hanya dari Pi ini"
  case ${OLD_ACCESS:-lan} in tailscale) def=2 ;; lokal) def=3 ;; *) def=1 ;; esac
  case $(ask "Pilih akses" "$def") in
    2 | tailscale | t) ACCESS=tailscale ;;
    3 | lokal | l) ACCESS=lokal ;;
    *) ACCESS=lan ;;
  esac
fi
case $ACCESS in
  lan) HOST=0.0.0.0; TAILSCALE=0 ;;
  tailscale)
    HOST=127.0.0.1; TAILSCALE=1
    if [[ $ts_ok == 0 ]]; then
      c_warn "Tailscale tidak terpasang/aktif — akses dipindah ke: lokal saja"
      ACCESS=lokal; TAILSCALE=0
    fi
    ;;
  lokal) HOST=127.0.0.1; TAILSCALE=0 ;;
  *) c_err "akses tidak dikenal: $ACCESS (pilih lan, tailscale, atau lokal)"; exit 1 ;;
esac
c_ok "akses: $ACCESS (host $HOST)"

step "4c. Kontrol jarak jauh"
echo "Untuk aplikasi di mesin LAIN yang memakai llama-server ini (mis. Coding_server di Pi lain): mengatur"
echo "ukuran konteks model lewat file preset tanpa SSH. Dilindungi token; hanya bisa mengubah ukuran konteks."
OLD_CONTROL="" OLD_CONTROL_TOKEN="" OLD_CONTROL_PORT=""
if [[ -f $CONFIG ]]; then
  # shellcheck disable=SC1090
  eval "$(source "$CONFIG"; printf 'OLD_CONTROL=%q OLD_CONTROL_TOKEN=%q OLD_CONTROL_PORT=%q\n' \
    "${CONTROL_ENABLE:-}" "${CONTROL_TOKEN:-}" "${CONTROL_PORT:-}")"
fi
if [[ -z $CONTROL ]]; then
  def=y
  [[ $OLD_CONTROL == 0 ]] && def=n
  if confirm "Aktifkan kontrol jarak jauh?" "$def"; then CONTROL=1; else CONTROL=0; fi
fi
CONTROL_PORT=${OLD_CONTROL_PORT:-$((PORT + 1))}
CONTROL_TOKEN=$OLD_CONTROL_TOKEN
if [[ $CONTROL == 1 ]]; then
  if [[ -z $CONTROL_TOKEN ]]; then
    CONTROL_TOKEN=$(python3 -c 'import secrets; print(secrets.token_urlsafe(24))')
  fi
  if [[ -z $PRESET ]]; then
    PRESET="$MODELS_DIR/coding_server_presets.ini"
    [[ -f $PRESET ]] || printf 'version = 1\n' >"$PRESET"
    c_ok "file preset dibuat: $PRESET"
  fi
  c_ok "kontrol jarak jauh: port $CONTROL_PORT (alamat & token: llama-lokal token)"
else
  c_ok "kontrol jarak jauh: mati"
fi

# ---------------------------------------------------------------- config.env
step "5. Menulis config.env"
OLD_API_KEY="" OLD_CTX="" OLD_EXTRA="" OLD_MAX="1" OLD_AUTOLOAD="1"
if [[ -f $CONFIG ]]; then
  cp "$CONFIG" "$CONFIG.bak"
  # shellcheck disable=SC1090
  eval "$(source "$CONFIG"; printf 'OLD_API_KEY=%q OLD_CTX=%q OLD_EXTRA=%q OLD_MAX=%q OLD_AUTOLOAD=%q\n' \
    "${API_KEY:-}" "${CTX_SIZE:-}" "${EXTRA_ARGS:-}" "${MODELS_MAX:-1}" "${MODELS_AUTOLOAD:-1}")"
fi
{
  echo "# Dibuat oleh install.sh pada $(date '+%F %T'). Setelah mengubah: llama-lokal restart"
  echo "# Penjelasan tiap nilai: lihat config.env.example"
  printf 'MODE=%q\n' "$MODE"
  printf 'LLAMA_DIR=%q\n' "$LLAMA_DIR"
  printf 'MODELS_DIR=%q\n' "$MODELS_DIR"
  printf 'MODELS_PRESET=%q\n' "$PRESET"
  printf 'MODELS_MAX=%q\n' "$OLD_MAX"
  printf 'MODELS_AUTOLOAD=%q\n' "$OLD_AUTOLOAD"
  printf 'ACCESS=%q\n' "$ACCESS"
  printf 'HOST=%q\n' "$HOST"
  printf 'PORT=%q\n' "$PORT"
  printf 'TAILSCALE=%q\n' "$TAILSCALE"
  printf 'CTX_SIZE=%q\n' "$OLD_CTX"
  printf 'API_KEY=%q\n' "$OLD_API_KEY"
  printf 'EXTRA_ARGS=%q\n' "$OLD_EXTRA"
  printf 'CONTROL_ENABLE=%q\n' "$CONTROL"
  printf 'CONTROL_PORT=%q\n' "$CONTROL_PORT"
  printf 'CONTROL_TOKEN=%q\n' "$CONTROL_TOKEN"
} >"$CONFIG"
chmod 600 "$CONFIG"
c_ok "$CONFIG"

chmod +x "$ROOT/scripts/run-server.sh" "$ROOT/scripts/control-api.py" "$ROOT/bin/llama-lokal" "$ROOT/uninstall.sh"
mkdir -p "$HOME/.local/bin"
ln -sf "$ROOT/bin/llama-lokal" "$HOME/.local/bin/llama-lokal"
c_ok "perintah llama-lokal → ~/.local/bin/llama-lokal"
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) c_warn "$HOME/.local/bin belum ada di PATH; tambahkan ke ~/.bashrc: export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
esac

# ---------------------------------------------------------------- service
step "6. Service ($MODE)"
backup_foreign_unit() {
  if [[ -f $UNIT ]] && ! grep -q "$MARKER" "$UNIT"; then
    mkdir -p "$ROOT/backup"
    local dst
    dst="$ROOT/backup/$SERVICE.service.$(date +%Y%m%d-%H%M%S)"
    cp "$UNIT" "$dst"
    c_ok "unit lama dicadangkan: $dst"
  fi
}

# hentikan server mode manual yang mungkin masih jalan dari instalasi sebelumnya
if [[ -f $ROOT/run/server.pid ]]; then
  old_pid=$(<"$ROOT/run/server.pid")
  if kill "$old_pid" 2>/dev/null; then
    c_ok "server manual lama (PID $old_pid) dihentikan"
    sleep 2
  fi
  rm -f "$ROOT/run/server.pid"
fi

# Penerusan `tailscale serve` di port ini harus dimatikan sebelum server bind ke 0.0.0.0,
# karena keduanya akan berebut port yang sama di alamat Tailscale.
if [[ $TAILSCALE != 1 && $ts_ok == 1 ]] && tailscale serve status 2>/dev/null | grep -q "tcp://.*:$PORT\b"; then
  tailscale serve --tcp "$PORT" off >/dev/null 2>&1 || sudo tailscale serve --tcp "$PORT" off >/dev/null
  c_ok "penerusan tailscale serve port $PORT dimatikan (tidak diperlukan lagi)"
fi

if [[ $MODE == auto ]]; then
  backup_foreign_unit
  tmp=$(mktemp)
  sed -e "s|@ROOT@|$ROOT|g" -e "s|@USER@|$(id -un)|g" "$ROOT/systemd/$SERVICE.service.template" >"$tmp"
  sudo install -m 644 "$tmp" "$UNIT"
  rm -f "$tmp"
  sudo systemctl daemon-reload
  sudo systemctl enable "$SERVICE" >/dev/null 2>&1
  sudo systemctl restart "$SERVICE"
  c_ok "service $SERVICE terpasang, aktif, dan nyala saat boot"
else
  if [[ -f $UNIT ]]; then
    if systemctl is-enabled "$SERVICE" >/dev/null 2>&1 || systemctl is-active "$SERVICE" >/dev/null 2>&1; then
      backup_foreign_unit
      echo "Service $SERVICE masih aktif/otomatis; mode manual butuh port $PORT bebas."
      if confirm "Matikan service $SERVICE (stop + disable)?" y; then
        sudo systemctl disable --now "$SERVICE"
        c_ok "service $SERVICE dimatikan"
      else
        c_warn "service dibiarkan; llama-lokal start akan gagal selama port $PORT dipakai"
      fi
    fi
  fi
fi

# ---------------------------------------------------------------- kontrol jarak jauh
step "6b. Service kontrol jarak jauh"
USER_UNIT_DIR="$HOME/.config/systemd/user"
if [[ $CONTROL == 1 ]]; then
  mkdir -p "$USER_UNIT_DIR"
  sed -e "s|@ROOT@|$ROOT|g" "$ROOT/systemd/llama-control.service.template" >"$USER_UNIT_DIR/llama-control.service"
  systemctl --user daemon-reload
  systemctl --user enable llama-control >/dev/null 2>&1
  systemctl --user restart llama-control
  c_ok "service user llama-control aktif (port $CONTROL_PORT)"
  if [[ $(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null) != yes ]]; then
    c_warn "service user hanya jalan saat kamu login; agar nyala saat boot:"
    if confirm "Jalankan: sudo loginctl enable-linger $(id -un)?" y; then
      sudo loginctl enable-linger "$(id -un)" && c_ok "linger aktif: llama-control nyala saat boot"
    fi
  fi
elif [[ -f $USER_UNIT_DIR/llama-control.service ]]; then
  systemctl --user disable --now llama-control >/dev/null 2>&1 || true
  rm -f "$USER_UNIT_DIR/llama-control.service"
  systemctl --user daemon-reload
  c_ok "service llama-control dimatikan & dihapus"
fi

# ---------------------------------------------------------------- tailscale
step "7. Akses jaringan ($ACCESS)"
if [[ $TAILSCALE == 1 ]]; then
  ts_cmd=(tailscale serve --bg --tcp "$PORT" "tcp://127.0.0.1:$PORT")
  if "${ts_cmd[@]}" >/dev/null 2>&1 || sudo "${ts_cmd[@]}" >/dev/null; then
    c_ok "port $PORT diteruskan ke Tailscale (hanya perangkat di tailnet, tidak lewat Funnel/internet)"
    if [[ $CONTROL == 1 ]]; then
      tc=(tailscale serve --bg --tcp "$CONTROL_PORT" "tcp://127.0.0.1:$CONTROL_PORT")
      "${tc[@]}" >/dev/null 2>&1 || sudo "${tc[@]}" >/dev/null || c_warn "gagal meneruskan port kontrol $CONTROL_PORT"
    fi
  else
    c_warn "gagal menjalankan: ${ts_cmd[*]}"
  fi
elif [[ $ACCESS == lan ]]; then
  c_ok "server mendengar di semua jaringan (0.0.0.0:$PORT): LAN, Tailscale (langsung), dan lokal"
  if [[ -z $OLD_API_KEY ]]; then
    c_warn "semua perangkat di WiFi/LAN yang sama bisa memakai server ini. Untuk membatasi,"
    c_warn "isi API_KEY di $CONFIG lalu: llama-lokal restart"
  fi
else
  echo "hanya lokal (127.0.0.1:$PORT)"
fi

# ---------------------------------------------------------------- selesai
step "8. Uji"
if [[ $MODE == auto ]]; then
  "$ROOT/bin/llama-lokal" status || true
  if curl -fsS -m 30 --retry 15 --retry-delay 2 --retry-connrefused "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then
    c_ok "server menjawab /health"
  else
    c_warn "server belum menjawab; cek: llama-lokal logs"
  fi
else
  if confirm "Jalankan server sekarang?" y; then
    "$ROOT/bin/llama-lokal" start || true
  fi
  "$ROOT/bin/llama-lokal" url
fi

if [[ $CONTROL == 1 ]]; then
  echo
  "$ROOT/bin/llama-lokal" token || true
fi

cat <<EOF

Selesai. Perintah:
  llama-lokal status | start | stop | restart | logs | models | url | token
Ubah setelan di $CONFIG lalu: llama-lokal restart
EOF
