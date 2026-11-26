#!/usr/bin/env bash
# Start the Telegram media gateway next to the API host.
#
# Uploads used to make a second public-internet hop API -> Oracle -> Telegram,
# which was the dominant cause of slow uploads. Running the same gateway on the
# API host makes that hop localhost -> Telegram. Reads still use the Oracle
# gateway and Cloudflare edge cache; both gateways share the same bot accounts,
# so a message written by either one is readable by the other.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
RUNTIME="$ROOT/.runtime/veil-telegram"
ENV_FILE="$RUNTIME/telegram.env"
SESSION_DIR="$RUNTIME/sessions"
VENV="$RUNTIME/venv"
PORT="${TELEGRAM_GATEWAY_PORT:-8789}"

if [[ ! -x "$VENV/bin/uvicorn" ]]; then
  echo "Gateway venv missing at $VENV" >&2
  echo "Run: uv venv $VENV && uv pip install --python $VENV/bin/python telethon==1.46.0 fastapi==0.165.0 uvicorn==0.38.0" >&2
  exit 1
fi

mkdir -p "$SESSION_DIR" "$RUNTIME/logs"
chmod 700 "$RUNTIME" "$SESSION_DIR"

set -a
# shellcheck disable=SC1090
source "$ENV_FILE"
set +a
export TELEGRAM_ENV="$ENV_FILE"
export TELEGRAM_SESSION_DIR="$SESSION_DIR"

exec "$VENV/bin/uvicorn" gateway:app \
  --app-dir "$ROOT/apps/telegram-gateway" \
  --host 127.0.0.1 \
  --port "$PORT"
