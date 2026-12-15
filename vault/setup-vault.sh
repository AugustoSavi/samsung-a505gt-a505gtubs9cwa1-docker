#!/data/data/com.termux/files/usr/bin/bash
# Bootstrap/configuração do Vault do homelab (uso root no telefone).
# Rode com: su -c 'bash /data/vault/setup-vault.sh'
#
# Pré-condições:
# 1. vault/k8s/vault.yaml aplicado (pod vault-0 Running no namespace vault);
# 2. separate-root-password.sh já executado (Secret payment-db-root existe)
#    ou, num setup novo, o root ainda é payment-db/DB_PASSWORD (fallback);
# 3. MariaDB de pé no namespace apps.
#
# O que faz (idempotente, sem imprimir nenhum segredo):
# - inicializa o Vault (1 chave, threshold 1) se ainda não inicializado,
#   guardando keys.json e root-token em /data/vault (600);
# - des-sela via unseal.sh se necessário;
# - habilita auth "kubernetes" (TokenReview) e mount "database";
# - cria a policy/role do ESO (serviceAccount external-secrets);
# - cria o usuário de gestão vault_admin no MariaDB (senha em
#   /data/vault/vault-admin.pw, 600) e configura a conexão do Vault;
# - cria a role ESTÁTICA payment-role (usuário payment, rotação de 168h):
#   ao ser criada, o Vault troca a senha do usuário no MariaDB na hora;
# - habilita audit log em arquivo (/vault/data/audit.log no PVC);
# - verifica a emissão de credenciais imprimindo só o username.
#
# ATENÇÃO no 1º run: criar a static role rotaciona a senha do banco de
# imediato. A aplicação continua com a senha antiga em memória até o ESO
# sincronizar o Secret e o Reloader reiniciar os pods (minutos). Rode
# este script logo antes de aplicar vault/k8s/eso-payment.yaml.

set -euo pipefail
umask 077
# O shell do `su` no Android tem PATH mínimo (sem o Termux): garante as
# ferramentas (python3, curl) estejam à mão rodando via su ou no boot.
export PATH="/data/data/com.termux/files/usr/bin:${PATH:-/usr/bin:/bin}"

KUBECTL="/data/k3s/bin/k3s kubectl --kubeconfig /data/k3s/kubeconfig.yaml"
VAULT_DIR=/data/vault
KEYS_FILE="$VAULT_DIR/keys.json"
TOKEN_FILE="$VAULT_DIR/root-token"
ADMIN_PW_FILE="$VAULT_DIR/vault-admin.pw"
PF_PORT=18200
PF_PID_FILE="$VAULT_DIR/portforward.pid"
PF_STARTED=0
ROTATION_PERIOD="168h"

log() { echo "[setup-vault] $*"; }

cleanup_pf() {
  if [ "$PF_STARTED" = "1" ] && [ -f "$PF_PID_FILE" ]; then
    kill "$(cat "$PF_PID_FILE")" 2>/dev/null || true
  fi
}
trap cleanup_pf EXIT

ensure_pf() {
  if curl -s --max-time 3 "http://127.0.0.1:$PF_PORT/v1/sys/health" >/dev/null 2>&1; then
    return 0
  fi
  nohup $KUBECTL -n vault port-forward svc/vault "$PF_PORT:8200" \
    >"$VAULT_DIR/portforward.log" 2>&1 &
  echo $! >"$PF_PID_FILE"
  PF_STARTED=1
  for _ in $(seq 1 15); do
    curl -s --max-time 3 "http://127.0.0.1:$PF_PORT/v1/sys/health" >/dev/null 2>&1 && return 0
    sleep 2
  done
  log "ERRO: port-forward para o Vault não respondeu"
  exit 1
}

# vault_api METHOD PATH TOKEN(ou "") PAYLOAD(stdin, opcional)
# Imprime o corpo da resposta; em erro HTTP (>=400) imprime o corpo e
# retorna o status — o chamador decide. Corpo de erro do Vault não
# contém valores de segredo.
vault_api() {
  local method="$1" path="$2" token="$3"
  local args=(-s --max-time 15 -X "$method")
  [ -n "$token" ] && args+=(-H "X-Vault-Token: $token")
  curl "${args[@]}" --data-binary @- "http://127.0.0.1:$PF_PORT/v1$path" || true
}

json_get() { # stdin-json "chave.subchave"
  python3 -c 'import json,sys,functools; d=json.load(sys.stdin); print(functools.reduce(lambda o,k: o[k], sys.argv[1].split("."), d))' "$1"
}

decode_secret() { # $1=secret $2=key
  $KUBECTL -n apps get secret "$1" -o jsonpath="{.data.$2}" \
    | python3 -c 'import sys,base64; sys.stdout.write(base64.b64decode(sys.stdin.read()).decode())'
}

# --- 0. Pré-checagens ---------------------------------------------------
$KUBECTL -n vault get pod vault-0 --no-headers >/dev/null 2>&1 \
  || { log "ERRO: pod vault-0 não existe — aplique vault/k8s/vault.yaml antes"; exit 1; }
mkdir -p "$VAULT_DIR"
ensure_pf

# --- 1. Init (se necessário) + unseal -----------------------------------
if [ ! -f "$KEYS_FILE" ]; then
  log "inicializando o Vault (1 chave, threshold 1)..."
  printf '{"secret_shares":1,"secret_threshold":1}' \
    | vault_api PUT /sys/init "" >"$KEYS_FILE.tmp"
  chmod 600 "$KEYS_FILE.tmp"
  mv "$KEYS_FILE.tmp" "$KEYS_FILE"
  log "chaves guardadas em $KEYS_FILE (600) — faça uma CÓPIA OFFLINE agora"
fi

SEALED="$(curl -s --max-time 5 "http://127.0.0.1:$PF_PORT/v1/sys/seal-status" | json_get sealed)"
if [ "$SEALED" = "True" ]; then
  log "vault selado — des-selando via unseal.sh"
  "$VAULT_DIR/unseal.sh" || { log "ERRO: unseal falhou"; exit 1; }
fi

if [ ! -f "$TOKEN_FILE" ]; then
  python3 -c 'import json; print(json.load(open("/data/vault/keys.json"))["root_token"])' \
    >"$TOKEN_FILE.tmp"
  chmod 600 "$TOKEN_FILE.tmp"; mv "$TOKEN_FILE.tmp" "$TOKEN_FILE"
fi
TOKEN="$(cat "$TOKEN_FILE")"

# Token válido? (lookup-self não imprime o token)
LOOKUP="$(vault_api GET /auth/token/lookup-self "$TOKEN" </dev/null)"
echo "$LOOKUP" | python3 -c 'import json,sys; json.load(sys.stdin)["data"]["id"]' >/dev/null \
  || { log "ERRO: root token inválido (veja $TOKEN_FILE)"; exit 1; }
log "token root OK"

# --- 2. Engines: auth kubernetes + database ------------------------------
printf '{"type":"kubernetes"}' | vault_api PUT /sys/auth/kubernetes "$TOKEN" >/dev/null
printf '{"type":"database"}'   | vault_api PUT /sys/mounts/database "$TOKEN" >/dev/null
log "auth/kubernetes e database habilitados"

# --- 3. Auth kubernetes: reviewer JWT + CA do cluster --------------------
# Token de longa duração do Secret da SA (vault.yaml): um `create token`
# comum expiraria em ~1h e quebraria os logins do ESO depois disso.
REVIEWER_JWT="$($KUBECTL -n vault get secret vault-token-reviewer-token -o jsonpath='{.data.token}' \
  | python3 -c 'import sys,base64; sys.stdout.write(base64.b64decode(sys.stdin.read()).decode())')"
if [ -z "$REVIEWER_JWT" ]; then
  log "secret do reviewer sem token (ainda populando?) — fallback: token de 8760h"
  REVIEWER_JWT="$($KUBECTL -n vault create token vault-token-reviewer --duration=8760h)"
fi
CLUSTER_CA="$($KUBECTL -n vault exec vault-0 -- cat /var/run/secrets/kubernetes.io/serviceaccount/ca.crt)"
REVIEWER_JWT="$REVIEWER_JWT" CLUSTER_CA="$CLUSTER_CA" python3 - <<'PY' \
  | vault_api PUT /auth/kubernetes/config "$TOKEN" >/dev/null
import json, os
print(json.dumps({
    "kubernetes_host": "https://kubernetes.default.svc:443",
    "token_reviewer_jwt": os.environ["REVIEWER_JWT"],
    "kubernetes_ca_cert": os.environ["CLUSTER_CA"],
}))
PY
log "auth/kubernetes configurado (TokenReview)"

# --- 4. Policy + role do ESO ----------------------------------------------
# Inclui os paths KV das chaves de API/senha do Redis (eso-payment.yaml):
# setup-payment-security-secrets.sh regrava exatamente esta policy.
printf '%s' '{"policy":"path \"database/static-creds/payment-role\" {\n  capabilities = [\"read\"]\n}\npath \"secret/data/payment-api\" {\n  capabilities = [\"read\"]\n}\npath \"secret/data/redis\" {\n  capabilities = [\"read\"]\n}\n"}' \
  | vault_api PUT /sys/policies/acl/eso-payment "$TOKEN" >/dev/null
printf '%s' '{"bound_service_account_names":["external-secrets"],"bound_service_account_namespaces":["external-secrets"],"token_policies":["eso-payment"],"token_ttl":"1h","token_max_ttl":"24h"}' \
  | vault_api PUT /auth/kubernetes/role/payment-db "$TOKEN" >/dev/null
log "policy eso-payment + role payment-db OK"

# --- 5. Usuário de gestão vault_admin no MariaDB --------------------------
if [ ! -f "$ADMIN_PW_FILE" ]; then
  python3 -c 'import secrets; print(secrets.token_hex(32))' >"$ADMIN_PW_FILE.tmp"
  chmod 600 "$ADMIN_PW_FILE.tmp"; mv "$ADMIN_PW_FILE.tmp" "$ADMIN_PW_FILE"
fi
ADMIN_PW="$(cat "$ADMIN_PW_FILE")"

ROOT_PW="$(decode_secret payment-db-root MARIADB_ROOT_PASSWORD 2>/dev/null || true)"
if [ -z "$ROOT_PW" ]; then
  log "payment-db-root não existe — usando payment-db/DB_PASSWORD como root (pré-migração)"
  ROOT_PW="$(decode_secret payment-db DB_PASSWORD)"
fi

$KUBECTL -n apps exec mariadb-0 -- mariadb -uroot -p"$ROOT_PW" -e "
CREATE USER IF NOT EXISTS 'vault_admin'@'%' IDENTIFIED BY '$ADMIN_PW';
ALTER USER 'vault_admin'@'%' IDENTIFIED BY '$ADMIN_PW';
GRANT ALL PRIVILEGES ON *.* TO 'vault_admin'@'%' WITH GRANT OPTION;
FLUSH PRIVILEGES;" >/dev/null
log "MariaDB: vault_admin criado/atualizado"

# --- 6. Conexão do Vault ao MariaDB + static role -------------------------
# O plugin MariaDB/MySQL varia entre versões do Vault e o endpoint de
# catálogo exige semântica de LIST incômoda via curl: tenta o plugin
# mariadb e, se o Vault rejeitar (corpo de erro não-vazio), o mysql.
PLUGIN=""
CONFIG_RESP=""
for CANDIDATE in mariadb-database-plugin mysql-database-plugin; do
  CONFIG_RESP="$(ADMIN_PW="$ADMIN_PW" PLUGIN="$CANDIDATE" python3 - <<'PY' \
    | vault_api PUT /database/config/mariadb "$TOKEN"
import json, os
# Formato canônico do plugin mysql: usuário/senha nos campos próprios e
# placeholders na URL (com literais o plugin não substitui {{password}}).
print(json.dumps({
    "plugin_name": os.environ["PLUGIN"],
    "allowed_roles": "payment-role",
    "username": "vault_admin",
    "password": os.environ["ADMIN_PW"],
    "connection_url": "{{username}}:{{password}}@tcp(mariadb.apps.svc.cluster.local:3306)/",
}))
PY
)"
  if [ -z "$CONFIG_RESP" ]; then
    PLUGIN="$CANDIDATE"
    break
  fi
  log "plugin $CANDIDATE rejeitado: $CONFIG_RESP"
done
if [ -z "$PLUGIN" ]; then
  log "ERRO: nenhum plugin mysql/mariadb aceitou a configuração"
  exit 1
fi
log "conexão database/config/mariadb OK (plugin $PLUGIN)"

ROLE_CODE="$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 -H "X-Vault-Token: $TOKEN" "http://127.0.0.1:$PF_PORT/v1/database/static-roles/payment-role")"
if [ "$ROLE_CODE" = "404" ]; then
  log "criando static role payment-role (rotação de $ROTATION_PERIOD; a senha do banco muda AGORA)"
  # Variante 1: sem rotation_statements (default do plugin mysql).
  # Variante 2: statement explícito — nas static roles o placeholder é
  # {{username}} ({{name}} é dos usuários dinâmicos).
  ROLE_RESP=""
  for VARIANT in default explicit; do
    ROLE_RESP="$(ROTATION_PERIOD="$ROTATION_PERIOD" VARIANT="$VARIANT" python3 - <<'PY' \
      | vault_api PUT /database/static-roles/payment-role "$TOKEN"
import json, os
payload = {
    "db_name": "mariadb",
    "username": "payment",
    "credential_type": "password",
    "rotation_period": os.environ["ROTATION_PERIOD"],
}
if os.environ["VARIANT"] == "explicit":
    payload["rotation_statements"] = ["ALTER USER '{{username}}'@'%' IDENTIFIED BY '{{password}}';"]
print(json.dumps(payload))
PY
)"
    [ -z "$ROLE_RESP" ] && break
    log "variante $VARIANT rejeitada: $ROLE_RESP"
    # Se a 1ª tentativa criou a role mas falhou na rotação inicial, a
    # próxima PUT atualiza a role existente em vez de criar de novo.
  done
  if [ -n "$ROLE_RESP" ]; then
    log "ERRO: criação da static role falhou nas duas variantes"
    exit 1
  fi
else
  log "static role payment-role já existe (HTTP $ROLE_CODE) — nada a rotacionar"
fi

# --- 7. Audit log ----------------------------------------------------------
AUDITS="$(vault_api GET /sys/audit "$TOKEN" </dev/null)"
if ! echo "$AUDITS" | grep -q '"file/"'; then
  printf '{"type":"file","options":{"file_path":"/vault/data/audit.log"}}' \
    | vault_api PUT /sys/audit/file "$TOKEN" >/dev/null
  log "audit log habilitado (/vault/data/audit.log)"
fi

# --- 8. Verificação (imprime só o username) --------------------------------
# As credenciais atuais da static role vivem em database/static-creds/<role>
# (database/static-roles/<role> devolve só a definição, sem a senha; e
# database/creds/<role> é só para usuários dinâmicos).
CREDS="$(curl -s --max-time 15 -H "X-Vault-Token: $TOKEN" "http://127.0.0.1:$PF_PORT/v1/database/static-creds/payment-role")"
CREDS_USER="$(echo "$CREDS" | python3 -c 'import json,sys; print(json.load(sys.stdin)["data"]["username"])' 2>/dev/null || true)"
if [ -z "$CREDS_USER" ]; then
  log "ERRO: falha ao ler database/static-creds/payment-role (resposta sem username)"
  exit 1
fi
log "database/static-creds/payment-role emite credenciais para usuário '$CREDS_USER' — OK"
log "CONCLUÍDO. Aplique agora vault/k8s/eso-payment.yaml (ESO) para sincronizar o Secret payment-db."
