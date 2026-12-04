#!/usr/bin/env bash
# Menghentikan llama-server (mode auto: service systemd, mode manual: proses PID).
set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
exec "$ROOT/bin/llama-lokal" stop