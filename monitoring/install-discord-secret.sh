#!/usr/bin/env bash
# Installs the Discord webhook URL on the PHONE (run it there, in Termux,
# from ~/monitoring). The URL is prompted interactively (hidden input) and
# written to secrets/discord-webhook-url.txt with mode 600. It is never
# printed and must never be committed (monitoring/.gitignore covers it).
set -euo pipefail

cd "$(dirname "$0")"
install -d -m 700 secrets

if [[ -n "${DISCORD_WEBHOOK_URL:-}" ]]; then
  url="$DISCORD_WEBHOOK_URL"
else
  printf 'Discord webhook URL: ' >&2
  IFS= read -rs url
  printf '\n' >&2
fi

case "$url" in
  https://discord.com/api/webhooks/*) ;;
  *) echo "URL invalida (esperado https://discord.com/api/webhooks/...)" >&2; exit 1 ;;
esac

printf '%s' "$url" > secrets/discord-webhook-url.txt
chmod 600 secrets/discord-webhook-url.txt
unset url
echo "OK: secrets/discord-webhook-url.txt gravado (600). Reinicie o alertmanager: docker compose up -d alertmanager"
