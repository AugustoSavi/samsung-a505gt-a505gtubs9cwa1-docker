#!/data/data/com.termux/files/usr/bin/bash
# Migração única (uso root no telefone): separa a senha do root do MariaDB
# da senha da aplicação.
#
# Antes: MARIADB_ROOT_PASSWORD e MARIADB_PASSWORD liam o MESMO valor
# (payment-db/DB_PASSWORD). Depois:
# - root passa a ter senha própria, guardada no Secret payment-db-root;
# - a senha da aplicação (usuário payment) é gerenciada pelo Vault/ESO
#   (ver setup-vault.sh) — este script roda ANTES dele.
#
# Pré-condição: o root ainda usa a senha atual de payment-db/DB_PASSWORD.
# Nunca imprime senhas. Rode com: su -c 'bash /data/vault/separate-root-password.sh'

set -euo pipefail
umask 077
# O shell do `su` no Android tem PATH mínimo (sem o Termux): garante as
# ferramentas (python3, curl) estejam à mão rodando via su ou no boot.
export PATH="/data/data/com.termux/files/usr/bin:${PATH:-/usr/bin:/bin}"

KUBECTL="/data/k3s/bin/k3s kubectl --kubeconfig /data/k3s/kubeconfig.yaml"
log() { echo "[separate-root] $*"; }

decode_secret() { # $1=secret $2=key -> valor decodificado (só em variável)
  $KUBECTL -n apps get secret "$1" -o jsonpath="{.data.$2}" \
    | python3 -c 'import sys,base64; sys.stdout.write(base64.b64decode(sys.stdin.read()).decode())'
}

OLD_ROOT_PW="$(decode_secret payment-db DB_PASSWORD)"
if [ -z "$OLD_ROOT_PW" ]; then
  log "ERRO: não consegui ler payment-db/DB_PASSWORD"
  exit 1
fi

# Hosts existentes do usuário root (só nomes de host, nada sensível).
HOSTS="$($KUBECTL -n apps exec mariadb-0 -- \
  mariadb -uroot -p"$OLD_ROOT_PW" -N -B \
  -e "SELECT Host FROM mysql.user WHERE User='root'")"
if [ -z "$HOSTS" ]; then
  log "ERRO: login root com a senha atual falhou"
  exit 1
fi
log "hosts do root: $(echo "$HOSTS" | tr '\n' ' ')"

NEW_ROOT_PW="$(python3 -c 'import secrets; print(secrets.token_hex(48))')"

for host in $HOSTS; do
  $KUBECTL -n apps exec mariadb-0 -- \
    mariadb -uroot -p"$OLD_ROOT_PW" \
    -e "ALTER USER 'root'@'$host' IDENTIFIED BY '$NEW_ROOT_PW'; FLUSH PRIVILEGES;"
  log "root@'$host' atualizado"
done

# Secret novo (cria ou substitui a chave), sem ecoar o valor.
$KUBECTL -n apps create secret generic payment-db-root \
  --from-literal=MARIADB_ROOT_PASSWORD="$NEW_ROOT_PW" \
  --dry-run=client -o yaml | $KUBECTL apply -f - >/dev/null
log "Secret apps/payment-db-root criado/atualizado"

# Verifica o login com a senha nova (socket local, sem imprimir nada dela).
$KUBECTL -n apps exec mariadb-0 -- \
  mariadb -uroot -p"$NEW_ROOT_PW" -N -B -e "SELECT 1" >/dev/null
log "login root com a senha nova OK"

log "PRÓXIMO PASSO MANUAL: aplicar o mariadb.yaml atualizado do repo"
log "ddl-dml-payment-api-lab (ele lê payment-db-root nos probes/env) e"
log "conferir o rollout do StatefulSet mariadb."
