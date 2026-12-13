#!/usr/bin/env bash
# Daemon (usuario Termux) do backup diario do MariaDB: dorme ate as 03:00
# e roda mariadb-backup.sh como root via su. Lancado pelo hook de boot
# ~/.termux/boot/70-mariadb-backup; uma unica instancia via pidfile.
#
#   mariadb-backup-daemon.sh          loop diario (padrao)
#   mariadb-backup-daemon.sh --now    roda um backup agora e sai
set -uo pipefail
export PATH="/data/data/com.termux/files/usr/bin:$PATH"

HOME_DIR="${HOME:-/data/data/com.termux/files/home}"
MONITORING_DIR="$HOME_DIR/monitoring"
PID_FILE="$MONITORING_DIR/mariadb-backup-daemon.pid"
RELAY_URL="${RELAY_URL:-http://127.0.0.1:19094/notify}"
BACKUP_HOUR="${BACKUP_HOUR:-03}"

log() { echo "[$(date '+%F %T')] $*"; }

notify_alert() {
  printf '{"alerts":[{"labels":{"alertname":"MariaDBBackupFailed","severity":"critical"},"annotations":{"summary":"Backup diario do MariaDB falhou","description":"%s"},"status":"firing"}]}' "$1" \
    | curl -sS -m 10 -X POST -H 'Content-Type: application/json' --data-binary @- "$RELAY_URL" >/dev/null 2>&1 || true
}

run_backup() {
  log "rodando backup diario do MariaDB..."
  if su -c "export PATH=/data/data/com.termux/files/usr/bin:\$PATH KUBECONFIG=/data/k3s/kubeconfig.yaml; bash $MONITORING_DIR/mariadb-backup.sh"; then
    log "backup diario OK"
    return 0
  fi
  # mariadb-backup.sh ja avisa em falha interna; se o su nem rodou, avisa aqui.
  log "backup diario falhou (ver mariadb-backup.log)"
  notify_alert "O daemon de backup nao conseguiu concluir a execucao como root (su/kubectl). Ver mariadb-backup.log no aparelho."
  return 1
}

if [[ "${1:-}" == "--now" ]]; then
  run_backup
  exit $?
fi

if [[ -f "$PID_FILE" ]]; then
  old_pid="$(cat "$PID_FILE" 2>/dev/null || true)"
  if [[ -n "$old_pid" ]] && kill -0 "$old_pid" 2>/dev/null; then
    log "daemon ja esta no ar (pid $old_pid)"
    exit 0
  fi
fi
echo $$ > "$PID_FILE"
trap 'rm -f "$PID_FILE"' EXIT

log "daemon de backup ativo (proximo disparo as ${BACKUP_HOUR}:00)"
while true; do
  now_ts="$(date +%s)"
  target_ts="$(date -d "today ${BACKUP_HOUR}:00" +%s)"
  if (( target_ts <= now_ts )); then
    target_ts="$(date -d "tomorrow ${BACKUP_HOUR}:00" +%s)"
  fi
  wait_s=$(( target_ts - now_ts ))
  if (( wait_s > 3600 )); then wait_s=3600; fi
  sleep "$wait_s"
  # Recalcula: so roda se realmente chegou a hora (sono fracionado).
  now_ts="$(date +%s)"
  if (( now_ts >= target_ts )); then
    run_backup || true
  fi
done
