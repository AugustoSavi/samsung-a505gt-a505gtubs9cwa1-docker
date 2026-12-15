#!/data/data/com.termux/files/usr/bin/bash
# Grava no Vault KV v2 as credenciais de segurança da Payment API:
# - o SHA-256 da chave de API aceita pelos endpoints /ledger/**
#   (a chave crua fica só em /data/vault/payment-api-key, 600 — o banco
#   guarda apenas o hash);
# - a senha do Redis (arquivo de recuperação em /data/vault/redis-password,
#   600; o valor em si vive no KV, criptografado pelo Vault).
#
# Idempotente e sem imprimir nenhum valor: reaplicar regrava os mesmos
# valores dos arquivos. Para ROTACIONAR a chave de API: apague
# /data/vault/payment-api-key e rode de novo (gera chave nova; ESO
# sincroniza o Secret payment-api e o Reloader reinicia a aplicação).
# Rode no aparelho, como root: su -c 'bash /data/vault/setup-payment-security-secrets.sh'
# Depois: aplique vault/k8s/eso-payment.yaml (ExternalSecrets payment-api
# e redis-auth) se ainda não aplicados.

set -euo pipefail
umask 077
export PATH="/data/data/com.termux/files/usr/bin:${PATH:-/usr/bin:/bin}"

KUBECTL="/data/k3s/bin/k3s kubectl --kubeconfig /data/k3s/kubeconfig.yaml"
VAULT_DIR=/data/vault
TOKEN_FILE="$VAULT_DIR/root-token"
API_KEY_FILE="$VAULT_DIR/payment-api-key"
REDIS_PW_FILE="$VAULT_DIR/redis-password"
PF_PORT=18202
PF_PID_FILE="$VAULT_DIR/payment-security-portforward.pid"
PF_STARTED=0

log() { echo "[setup-payment-security] $*"; }

cleanup_pf() {
  rm -f "$VAULT_DIR/payment-security-payload.json"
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
    >"$VAULT_DIR/payment-security-portforward.log" 2>&1 &
  echo $! >"$PF_PID_FILE"
  PF_STARTED=1
  for _ in $(seq 1 15); do
    curl -s --max-time 3 "http://127.0.0.1:$PF_PORT/v1/sys/health" >/dev/null 2>&1 && return 0
    sleep 2
  done
  log "ERRO: port-forward para o Vault não respondeu"
  exit 1
}

# vault_put CAMINHO TOKEN PAYLOAD_FILE — corpo da resposta é descartado
# (nunca impresso); em erro imprime só o status HTTP.
vault_put() {
  local path="$1" token="$2" payload="$3" status
  status="$(curl -s --max-time 15 -o /dev/null -w '%{http_code}' -X PUT \
    -H "X-Vault-Token: $token" --data-binary "@$payload" \
    "http://127.0.0.1:$PF_PORT/v1$path" || true)"
  case "$status" in
    200|204) return 0 ;;
    *) log "ERRO: PUT $path -> HTTP $status"; return 1 ;;
  esac
}

$KUBECTL -n vault get pod vault-0 --no-headers >/dev/null 2>&1 \
  || { log "ERRO: pod vault-0 não existe — Vault fora do ar"; exit 1; }
[ -f "$TOKEN_FILE" ] || { log "ERRO: $TOKEN_FILE ausente"; exit 1; }
mkdir -p "$VAULT_DIR"
ensure_pf

SEALED="$(curl -s --max-time 5 "http://127.0.0.1:$PF_PORT/v1/sys/seal-status" \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["sealed"])' 2>/dev/null || echo "True")"
if [ "$SEALED" = "True" ]; then
  log "vault selado — des-selando via unseal.sh"
  "$VAULT_DIR/unseal.sh" || { log "ERRO: unseal falhou"; exit 1; }
fi

TOKEN="$(cat "$TOKEN_FILE")"
LOOKUP_CODE="$(curl -s --max-time 15 -o /dev/null -w '%{http_code}' \
  -H "X-Vault-Token: $TOKEN" "http://127.0.0.1:$PF_PORT/v1/auth/token/lookup-self" || true)"
case "$LOOKUP_CODE" in
  200) ;;
  *) log "ERRO: root token inválido (HTTP $LOOKUP_CODE)"; exit 1 ;;
esac
log "token root OK"

# --- 1. Gera (uma vez) chave de API + senha do Redis nos arquivos 600 -----
for pair in "API_KEY_FILE" "REDIS_PW_FILE"; do
  # indireção bash: nome do arquivo passa pelo valor da variável homônima
  eval "file=\${$pair}"
  if [ ! -s "$file" ]; then
    python3 -c 'import secrets; print(secrets.token_hex(32))' >"$file.tmp"
    chmod 600 "$file.tmp"; mv "$file.tmp" "$file"
    log "gerado $file (600) — valor não exibido; guarde cópia offline se necessário"
  fi
done
API_KEY_SHA256="$(python3 - "$API_KEY_FILE" <<'PY'
import hashlib, sys
raw = open(sys.argv[1]).read().strip()
print(hashlib.sha256(raw.encode()).hexdigest())
PY
)"

# --- 2. Mount KV v2 "secret" (se ainda não existir) ------------------------
# GET /sys/mounts/secret devolve HTTP 400 ("No secret engine mount")
# quando ausente — por isso a checagem é pela listagem de mounts.
MOUNTS_JSON="$(curl -s --max-time 15 -H "X-Vault-Token: $TOKEN" \
  "http://127.0.0.1:$PF_PORT/v1/sys/mounts" || true)"
if ! printf '%s' "$MOUNTS_JSON" | python3 -c \
  'import json,sys; sys.exit(0 if "secret/" in json.load(sys.stdin).get("data", {}) else 1)' 2>/dev/null; then
  printf '{"type":"kv","options":{"version":"2"}}' >"$VAULT_DIR/payment-security-payload.json"
  vault_put /sys/mounts/secret "$TOKEN" "$VAULT_DIR/payment-security-payload.json"
  log "mount KV v2 'secret' habilitado"
fi

# --- 3. Policy do ESO: banco + KV das chaves de API/Redis -------------------
printf '%s' '{"policy":"path \"database/static-creds/payment-role\" {\n  capabilities = [\"read\"]\n}\npath \"secret/data/payment-api\" {\n  capabilities = [\"read\"]\n}\npath \"secret/data/redis\" {\n  capabilities = [\"read\"]\n}\n"}' \
  >"$VAULT_DIR/payment-security-payload.json"
vault_put /sys/policies/acl/eso-payment "$TOKEN" "$VAULT_DIR/payment-security-payload.json"
log "policy eso-payment atualizada (database + secret)"

# --- 4. KV: hash da API key e senha do Redis --------------------------------
API_KEY_SHA256="$API_KEY_SHA256" python3 - >"$VAULT_DIR/payment-security-payload.json" <<'PY'
import json, os
print(json.dumps({"data": {"api_key_sha256": os.environ["API_KEY_SHA256"]}}))
PY
vault_put /secret/data/payment-api "$TOKEN" "$VAULT_DIR/payment-security-payload.json"
log "secret/payment-api gravado no Vault (somente o SHA-256 da chave)"

REDIS_PASSWORD="$(cat "$REDIS_PW_FILE")" python3 - >"$VAULT_DIR/payment-security-payload.json" <<'PY'
import json, os
print(json.dumps({"data": {"password": os.environ["REDIS_PASSWORD"]}}))
PY
vault_put /secret/data/redis "$TOKEN" "$VAULT_DIR/payment-security-payload.json"
log "secret/redis gravado no Vault"

rm -f "$VAULT_DIR/payment-security-payload.json"
log "CONCLUÍDO. Aplique vault/k8s/eso-payment.yaml; o ESO sincroniza"
log "payment-api e redis-auth em <=1m e o Reloader reinicia a aplicação."
log "Chave crua do cliente: /data/vault/payment-api-key (root, 600) — nunca versionar nem imprimir em log."
