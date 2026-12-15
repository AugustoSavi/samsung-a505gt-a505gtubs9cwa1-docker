#!/data/data/com.termux/files/usr/bin/bash
# Des-sela o Vault ao ligar o aparelho.
# Instale em /data/vault/unseal.sh (root, 700) e dispare pelo hook
# termux-boot/62-vault. Chave(s) de unseal: /data/vault/keys.json (600,
# gerado pelo setup-vault.sh na inicialização). Nunca imprime segredos.
#
# O Vault não tem auto-unseal neste lab (single-node no celular, sem um
# segundo KMS confiável na LAN): o boot script lê a chave do arquivo
# root-only no próprio aparelho e chama POST /v1/sys/unseal via
# port-forward temporário. Trade-off documentado em vault/README.md.

set -u
# O shell do `su` no Android tem PATH mínimo (sem o Termux): garante as
# ferramentas (python3, curl) estejam à mão rodando via su ou no boot.
export PATH="/data/data/com.termux/files/usr/bin:${PATH:-/usr/bin:/bin}"

KUBECTL="/data/k3s/bin/k3s kubectl --kubeconfig /data/k3s/kubeconfig.yaml"
VAULT_DIR=/data/vault
KEYS_FILE="$VAULT_DIR/keys.json"
PF_PORT=18200
PF_PID_FILE="$VAULT_DIR/portforward.pid"

log() { echo "[vault-unseal] $*"; }

if [ ! -f "$KEYS_FILE" ]; then
  log "ERRO: $KEYS_FILE ausente — rode o setup-vault.sh primeiro"
  exit 1
fi

# Espera o pod do Vault existir/Running (o k3s pode demorar no boot).
for _ in $(seq 1 60); do
  if $KUBECTL -n vault get pod vault-0 --no-headers 2>/dev/null | grep -qE ' Running '; then
    break
  fi
  sleep 5
done
if ! $KUBECTL -n vault get pod vault-0 --no-headers 2>/dev/null | grep -qE ' Running '; then
  log "ERRO: pod vault-0 não está Running"
  exit 1
fi

# Port-forward reutilizável (o setup-vault.sh usa o mesmo padrão).
if ! curl -s --max-time 3 "http://127.0.0.1:$PF_PORT/v1/sys/health" >/dev/null 2>&1; then
  nohup $KUBECTL -n vault port-forward svc/vault "$PF_PORT:8200" \
    >"$VAULT_DIR/portforward.log" 2>&1 &
  echo $! >"$PF_PID_FILE"
  for _ in $(seq 1 12); do
    curl -s --max-time 3 "http://127.0.0.1:$PF_PORT/v1/sys/health" >/dev/null 2>&1 && break
    sleep 2
  done
fi

sealed_status() {
  curl -s --max-time 5 "http://127.0.0.1:$PF_PORT/v1/sys/seal-status" \
    | python3 -c 'import json,sys; print(json.load(sys.stdin).get("sealed"))'
}

SEALED="$(sealed_status)"
if [ "$SEALED" = "False" ]; then
  log "vault já está des-selado"
  exit 0
fi
if [ "$SEALED" != "True" ]; then
  log "ERRO: não foi possível ler o seal-status (resposta: '$SEALED')"
  exit 1
fi

# Envia cada chave via stdin (nunca via argumento de processo). Com o
# threshold=1 do setup atual, a primeira chave basta; o loop cobre um
# eventual threshold maior sem reescrever o script.
python3 - <<'PYEOF' | while IFS= read -r key; do
import json
for k in json.load(open("/data/vault/keys.json"))["keys"]:
    print(k)
PYEOF
  printf %s "$key" \
    | python3 -c 'import json,sys; print(json.dumps({"key": sys.stdin.read()}), end="")' \
    | curl -s --max-time 5 -X PUT --data-binary @- \
        "http://127.0.0.1:$PF_PORT/v1/sys/unseal" >/dev/null
done

SEALED="$(sealed_status)"
if [ "$SEALED" = "False" ]; then
  # O Vault unsealed gera um novo token root? Não: a chave só destrava o
  # storage. Sucesso silencioso, sem material sensível no log.
  log "vault des-selado com sucesso"
  exit 0
fi
log "ERRO: vault continua selado após as chaves de $KEYS_FILE"
exit 1
