#!/usr/bin/env bash
# Restart llama-server (sekaligus service kontrol jarak jauh) dan tunggu sampai /health siap.
# Pakai setelah mengubah config.env.
set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
exec "$ROOT/bin/llama-lokal" restart