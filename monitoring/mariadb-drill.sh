#!/usr/bin/env bash
# MariaDB backup + restore drill for the payment ledger (run ON the phone
# as root, e.g.:
#   su -c 'export KUBECONFIG=/data/k3s/kubeconfig.yaml; bash /data/data/com.termux/files/home/monitoring/mariadb-drill.sh'
# ).
#
# What it does (non-destructive to the real "payment" database):
#   1. mariadb-dump of the payment DB from the mariadb-0 pod -> gzipped
#      backup file (outside Git) + sha256 checksum.
#   2. Creates a throwaway database (payment_drill_restore) in the same
#      instance, restores the dump into it (timed = the drill's RTO).
#   3. Compares ledger_entries row counts origin vs restored.
#   4. Drops the throwaway database.
# Exit 0 + "DRILL PASS" only if counts match.
set -euo pipefail

K3S_BIN="${K3S_BIN:-/data/k3s/bin/k3s}"
KUBECONFIG="${KUBECONFIG:-/data/k3s/kubeconfig.yaml}"
export KUBECONFIG
NS="${NS:-apps}"
POD="${POD:-mariadb-0}"
APP_DB="${APP_DB:-payment}"
RESTORE_DB="${RESTORE_DB:-payment_drill_restore}"
BACKUP_DIR="${BACKUP_DIR:-/data/data/com.termux/files/home/backups/mariadb}"

kexec() { "$K3S_BIN" kubectl -n "$NS" exec "$POD" -- "$@"; }
# exec with stdin forwarded (restore import reads the dump from stdin).
kexec_i() { "$K3S_BIN" kubectl -n "$NS" exec -i "$POD" -- "$@"; }
# Runs a command inside the pod; the root password comes from the pod env
# (MARIADB_ROOT_PASSWORD, from Secret payment-db) and never leaves the pod.
pod_sh() { kexec sh -c "$1"; }
sql_db() { pod_sh "mariadb -uroot -p\"\$MARIADB_ROOT_PASSWORD\" -N -e \"$2\" $1"; }

cleanup() {
  if [[ "${KEEP_RESTORE_DB:-0}" != "1" ]]; then
    pod_sh "mariadb -uroot -p\"\$MARIADB_ROOT_PASSWORD\" -e 'DROP DATABASE IF EXISTS ${RESTORE_DB}'" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

mkdir -p "$BACKUP_DIR"
stamp="$(date +%Y%m%d-%H%M%S)"
backup_file="$BACKUP_DIR/payment-${stamp}.sql.gz"
dump_plain="$BACKUP_DIR/payment-${stamp}.sql"

echo "== backup: dump de ${APP_DB} (pod ${POD}, ns ${NS})"
pod_sh "mariadb-dump -uroot -p\"\$MARIADB_ROOT_PASSWORD\" --single-transaction --routines --triggers ${APP_DB}" \
  > "$dump_plain"
[[ -s "$dump_plain" ]] || { echo "ERRO: dump vazio" >&2; exit 1; }
gzip -c "$dump_plain" > "$backup_file"
hash="$(sha256sum "$backup_file" | awk '{print $1}')"
gzip -t "$backup_file"
echo "backup: $backup_file ($(stat -c%s "$backup_file") bytes, sha256=$hash)"

origin_count="$(sql_db "$APP_DB" 'SELECT COUNT(*) FROM ledger_entries')"
echo "linhas em ${APP_DB}.ledger_entries: $origin_count"

echo "== restore: restaurando em ${RESTORE_DB} (cronometrado)"
pod_sh "mariadb -uroot -p\"\$MARIADB_ROOT_PASSWORD\" -e 'DROP DATABASE IF EXISTS ${RESTORE_DB}; CREATE DATABASE ${RESTORE_DB}'"
restore_start="$(date +%s)"
kexec_i sh -c "mariadb -uroot -p\"\$MARIADB_ROOT_PASSWORD\" ${RESTORE_DB}" < "$dump_plain"
restore_seconds=$(( $(date +%s) - restore_start ))
rm -f "$dump_plain"

restored_count="$(sql_db "$RESTORE_DB" 'SELECT COUNT(*) FROM ledger_entries')"
echo "linhas restauradas: $restored_count (restore em ${restore_seconds}s)"

# Backup belongs to the Termux user (readable without root afterwards).
home_owner="$(stat -c %u /data/data/com.termux/files/home)"
chown "$home_owner" "$backup_file" 2>/dev/null || true
chmod 640 "$backup_file" 2>/dev/null || true

if [[ "$origin_count" != "$restored_count" ]]; then
  echo "DRILL FAIL: contagens divergem (origem=$origin_count restaurado=$restored_count)" >&2
  exit 1
fi
echo "DRILL PASS: backup=$backup_file sha256=$hash linhas=$origin_count rto_restore=${restore_seconds}s"
