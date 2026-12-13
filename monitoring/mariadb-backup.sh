#!/usr/bin/env bash
# Backup diario do MariaDB do ledger (roda no aparelho como root; agendado
# por mariadb-backup-daemon.sh as 03:00).
#
# Faz mariadb-dump do banco payment (pod mariadb-0, via kubectl exec com a
# senha do env do pod), grava gz + sha256 em ~/backups/mariadb (fora do Git),
# confere integridade (gzip -t) e contagem de linhas, e aplica retencao de
# 7 dias. Em QUALQUER falha, posta um alerta no relay local do Discord
# (Alertmanager -> discord-relay :19094) e sai com codigo != 0.
#
# Uso:
#   bash mariadb-backup.sh             backup normal
#   bash mariadb-backup.sh --test-notify   so testa o aviso no Discord
set -uo pipefail
export PATH="/data/data/com.termux/files/usr/bin:$PATH"

K3S_BIN="${K3S_BIN:-/data/k3s/bin/k3s}"
KUBECONFIG="${KUBECONFIG:-/data/k3s/kubeconfig.yaml}"
export KUBECONFIG
NS="${NS:-apps}"
POD="${POD:-mariadb-0}"
APP_DB="${APP_DB:-payment}"
BACKUP_DIR="${BACKUP_DIR:-/data/data/com.termux/files/home/backups/mariadb}"
RETAIN_DAYS="${RETAIN_DAYS:-7}"
# Relay local (segredo do webhook mora so nele; aqui nao ha URL nenhuma).
RELAY_URL="${RELAY_URL:-http://127.0.0.1:19094/notify}"

dump_plain=""

log() { echo "[$(date '+%F %T')] $*"; }

notify_alert() {
  local description="$1"
  # Descricoes internas sao constantes sem aspas/dobras: seguras p/ montar
  # o JSON minimo que o relay espera (mesmo formato do Alertmanager).
  printf '{"alerts":[{"labels":{"alertname":"MariaDBBackupFailed","severity":"critical"},"annotations":{"summary":"Backup diario do MariaDB falhou","description":"%s"},"status":"firing"}]}' "$description" \
    | curl -sS -m 10 -X POST -H 'Content-Type: application/json' --data-binary @- "$RELAY_URL" >/dev/null 2>&1 \
    || log "AVISO: nao consegui avisar o Discord via relay ($RELAY_URL)"
}

fail() {
  log "ERRO: $1"
  notify_alert "$1"
  exit 1
}

cleanup() {
  [[ -n "$dump_plain" && -f "$dump_plain" ]] && rm -f "$dump_plain"
  return 0
}
trap cleanup EXIT

if [[ "${1:-}" == "--test-notify" ]]; then
  notify_alert "Teste do aviso de backup do MariaDB (manual, sem falha real). Pode ignorar/resolver."
  log "teste de notificacao enviado via relay"
  exit 0
fi

kexec() { "$K3S_BIN" kubectl -n "$NS" exec "$POD" -- "$@"; }
pod_sh() { kexec sh -c "$1"; }

mkdir -p "$BACKUP_DIR" || fail "nao consegui criar $BACKUP_DIR"
stamp="$(date +%Y%m%d-%H%M%S)"
backup_file="$BACKUP_DIR/payment-${stamp}.sql.gz"
dump_plain="$BACKUP_DIR/payment-${stamp}.sql"

log "backup: dump de ${APP_DB} (pod ${POD}, ns ${NS})"
pod_sh "mariadb-dump -uroot -p\"\$MARIADB_ROOT_PASSWORD\" --single-transaction --routines --triggers ${APP_DB}" \
  > "$dump_plain" || fail "mariadb-dump falhou"
[[ -s "$dump_plain" ]] || fail "dump vazio"

gzip -c "$dump_plain" > "$backup_file" || fail "gzip falhou"
gzip -t "$backup_file" || fail "backup corrompido (gzip -t)"

hash="$(sha256sum "$backup_file" | awk '{print $1}')"
rows="$(pod_sh "mariadb -uroot -p\"\$MARIADB_ROOT_PASSWORD\" -N -e 'SELECT COUNT(*) FROM ledger_entries' ${APP_DB}")" \
  || fail "nao consegui contar ledger_entries apos o dump"

# Retencao: dumps com mais de RETAIN_DAYS dias sao removidos.
find "$BACKUP_DIR" -name 'payment-*.sql.gz' -mtime "+${RETAIN_DAYS}" -delete 2>/dev/null || true

home_owner="$(stat -c %u /data/data/com.termux/files/home 2>/dev/null || true)"
[[ -n "$home_owner" ]] && chown "$home_owner" "$backup_file" 2>/dev/null || true
chmod 640 "$backup_file" 2>/dev/null || true

log "BACKUP OK: $backup_file ($(stat -c%s "$backup_file") bytes, sha256=$hash, ledger_entries=$rows)"
