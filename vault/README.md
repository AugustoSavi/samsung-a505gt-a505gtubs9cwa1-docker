# Vault + External Secrets Operator — cofre de segredos permanente

Cofre de senhas do homelab rodando **sempre** no Galaxy A50 (não é demo
temporária): o HashiCorp Vault guarda e rotaciona as credenciais do banco,
o External Secrets Operator (ESO) sincroniza o Secret do Kubernetes, e o
Stakater Reloader reinicia a aplicação para ela reler a credencial nova.
Nenhuma senha de aplicação vive mais em Secret criado à mão nem é digitada
por humano.

```text
Vault (database engine, static role payment)
  │  gira a senha do usuário payment no MariaDB a cada 168h (e sob demanda)
  ▼  database/static-creds/payment-role
ESO (namespace external-secrets, auth Kubernetes via SA external-secrets)
  │  refreshInterval 1m
  ▼
Secret apps/payment-db  (DB_USER / DB_NAME / DB_PASSWORD — dono: ExternalSecret)
  │  envFrom (payment-api) · secretKeyRef (bootstrap do MariaDB)
  ▼
Reloader detecta a mudança do Secret e reinicia o Deployment
payment-api-spring-app (anotação reloader.stakater.com/auto="true")
```

A senha do **root** do MariaDB é separada e **não** é gerenciada pelo Vault
(guarda de emergência): vive no Secret `apps/payment-db-root`
(chave `MARIADB_ROOT_PASSWORD`), criada pela migração
`separate-root-password.sh`. O usuário de gestão que o Vault usa para
criar/alterar senhas no banco é o dedicado `vault_admin` (senha só dentro
da config do Vault e em `/data/vault/vault-admin.pw`, 600, no aparelho).

## Componentes e versões (validadas em 2026-12-15)

| Peça | Onde | Versão |
| --- | --- | --- |
| Vault | StatefulSet `vault/vault-0`, Raft em PVC local-path 1Gi, sem NodePort | `hashicorp/vault:1.19.0` |
| External Secrets Operator | namespace `external-secrets` (1 pod; webhook/cert-controller desligados) | chart/app `2.15.0` |
| Reloader | namespace `reloader` (1 pod) | chart `2.2.21` / app `v1.4.25` |
| Plugin de banco no Vault | `mysql-database-plugin` (não há plugin MariaDB neste Vault) | embutido |

Footprint no aparelho: pedidos de 128Mi (Vault) + 128Mi (ESO) + 32Mi
(Reloader); medido após a subida, o `free` do aparelho seguiu com folga
operacional e nenhum pod existente foi reiniciado por pressão de memória.

## Autenticação (sem nenhum token de bootstrap guardado no Git)

- **ESO → Vault**: método `kubernetes` do Vault. O ESO apresenta o JWT da
  ServiceAccount `external-secrets/external-secrets`; o Vault valida via
  TokenReview (SA `vault/vault-token-reviewer`) e emite um token filho com
  a policy `eso-payment` (só `database/static-creds/payment-role: read`),
  TTL 1h renovado a cada login.
- **Reviewer**: ClusterRole própria `vault-token-reviewer` (só
  `create tokenreviews` + `create subjectaccessreviews`). O
  `system:auth-delegated` do upstream **não existe** neste k3s — foi a
  causa raiz do primeiro 403 (ver troubleshooting). O JWT do reviewer é um
  Secret de ServiceAccount de longa duração (`vault-token-reviewer-token`):
  um token projetado comum expiraria em ~1h e quebraria os logins do ESO.
  Ele fica apenas dentro da config do Vault (Raft, criptografada).
- **Admin**: token root gerado no init, guardado em `/data/vault/root-token`
  (600). Só o bootstrap (`setup-vault.sh`) o usa.

## Persistência e boot

- Raft no PVC `data-vault-0` (local-path). Reiniciar o pod **sela** o Vault.
- No boot do aparelho, o hook `termux-boot/62-vault` roda
  `/data/vault/unseal.sh`, que espera o pod ficar `Running`, abre um
  port-forward temporário (18200) e des-sela com a chave de
  `/data/vault/keys.json` (1 chave, threshold 1 — escolhido para um único
  operador/um único aparelho; as chaves viajam por stdin, nunca por
  argumento de processo, e nada sensível vai para log).
- **Sem auto-unseal** (não há um segundo KMS confiável na LAN). O preço é
  que a chave mora no próprio aparelho, em arquivo root-only. A perda de
  `/data/vault/keys.json` (ou do PVC) = perda do cofre: **faça uma cópia
  offline das chaves** e guarde fora do celular. Sem ela, só resta
  recriar o Vault do zero (segmento "Rebuild" abaixo).

Arquivos em `/data/vault` (todos 600, do dispositivo — nenhum no Git):
`keys.json`, `root-token`, `vault-admin.pw`, `unseal.sh`, `setup-vault.sh`,
`separate-root-password.sh`, `setup-payment-security-secrets.sh`,
`payment-api-key`, `redis-password`, `portforward.pid/log`. Inclua
`payment-api-key`/`redis-password` na cópia offline do cofre.

## Operação do dia a dia

```sh
# Estado da sincronização (não imprime valores)
ssh -p 8022 u0_a260@galaxy-a50
su -c 'export KUBECONFIG=/data/k3s/kubeconfig.yaml
  /data/k3s/bin/k3s kubectl get clustersecretstore vault
  /data/k3s/bin/k3s kubectl -n apps get externalsecret payment-db
  /data/k3s/bin/k3s kubectl -n vault get pods'

# Forçar rotação AGORA da senha do banco (o ESO sincroniza em <=1m e o
# Reloader reinicia a payment sozinho):
ssh -p 8022 u0_a260@galaxy-a50
su -c 'export PATH=/data/data/com.termux/files/usr/bin:$PATH
  export KUBECONFIG=/data/k3s/kubeconfig.yaml
  /data/k3s/bin/k3s kubectl -n vault port-forward svc/vault 18201:8200 &
  sleep 3
  curl -s -X PUT -H "X-Vault-Token: $(cat /data/vault/root-token)" \
    -d "{}" http://127.0.0.1:18201/v1/database/rotate-role/payment-role
  kill %1'

# Conferir só as CHAVES do Secret (nunca os valores)
kubectl -n apps get secret payment-db -o jsonpath='{.data}' # (evitar em log público)
```

Notas de comportamento:

- **Janela de rotação**: entre o Vault trocar a senha no MariaDB e o
  restart feito pelo Reloader, conexões **novas** do pool podem falhar por
  até ~1-2 min. Conexões já abertas continuam (a troca de senha não derruba
  sessão autenticada). Com a rotação semanal, o custo é desprezível neste
  lab; encurtar o período aumenta a frequência dessa janela.
- O MariaDB lê `payment-db` apenas no **primeiro boot** (PVC vazio). Depois
  disso a senha da aplicação no banco é mandada pelo Vault; o env do pod do
  MariaDB vira registro de bootstrap. Os probes usam a senha do **root**
  (`payment-db-root`), então o rollout do MariaDB não depende da rotação.
- Rotação de emergência do root (manual, rara): `ALTER USER root@...` via
  exec no MariaDB + atualizar `payment-db-root` + rollout do StatefulSet.
  Nunca usar o root como static role do Vault (o Vault perderia o acesso
  de gestão ao girar a própria senha-mestra).

## Segurança da aplicação: API key, Redis AUTH e least-privilege

Além da senha do banco, o Vault guarda no **KV v2** (mount `secret`):

- `secret/payment-api` → campo `api_key_sha256`: SHA-256 da chave que os
  clientes enviam no header `X-API-Key` para `/ledger/**`. A aplicação
  compara o hash apresentado contra esse valor em tempo constante
  (Spring Security stateless); sem hash válido configurado, responde 401.
  A chave crua **nunca** vai para o cluster/Git: fica só em
  `/data/vault/payment-api-key` (600, no aparelho) e com o operador/Karate.
- `secret/redis` → campo `password`: senha do Redis (`--requirepass`).
  A aplicação lê o Secret `redis-auth` via envFrom e autentica no Redis.

O script `setup-payment-security-secrets.sh` (copiar para `/data/vault`,
rodar como root) gera os dois valores uma única vez nos arquivos 600,
grava hash+senha no KV e amplia a policy `eso-payment` — sem imprimir
nenhum valor. Os ExternalSecrets `payment-api`/`redis-auth` do
`eso-payment.yaml` sincronizam os Secrets `apps/payment-api` e
`apps/redis-auth`; o Reloader reinicia payment e Redis quando mudam.
Rotação da chave de API: apagar `/data/vault/payment-api-key` e rodar o
script de novo (hash novo no KV → ESO → restart). Para sobreposição
durante a troca, o campo aceita vários hashes separados por vírgula/espaço.

O usuário `payment` do MariaDB foi reduzido a **`SELECT, INSERT`** em
`payment.*` (`V2__app_least_privilege.sql` do ddl-dml, aplicada como
root): a app é append-only, então `DROP`/`ALTER`/`UPDATE`/`DELETE` saem
do escopo da credencial rotacionada pelo Vault. A rotação da senha não
altera os grants.

## Instalação (ordem — já executada aqui; serve como rebuild)

Pré-requisitos: k3s de pé, MariaDB no ar com a senha antiga (root = app),
`helm` + `kubectl` na estação de trabalho com acesso ao cluster (túnel SSH
para a API, como no pipeline).

1. **ESO e Reloader** (estação, via túnel ao apiserver):

   ```sh
   helm repo add external-secrets https://charts.external-secrets.io
   helm repo add stakater https://stakater.github.io/stakater-charts
   helm install external-secrets external-secrets/external-secrets --version 2.15.0 \
     -n external-secrets --create-namespace -f vault/helm/eso-values.yaml --wait
   helm install reloader stakater/reloader --version 2.2.21 \
     -n reloader --create-namespace -f vault/helm/reloader-values.yaml --wait
   ```

2. **Manifesto do Vault** (no aparelho, root):
   `kubectl apply -f vault/k8s/vault.yaml` e aguardar `vault-0` Ready
   (o `command: ["vault"]` sobrescreve o entrypoint da imagem, que morre
   com rootFS read-only; probes são tcpSocket porque `/sys/health`
   devolve 501 selado). Copiar `unseal.sh`, `setup-vault.sh`,
   `separate-root-password.sh` para `/data/vault` (700) e o hook
   `termux-boot/62-vault` para `~/.termux/boot/`.
3. **Separar o root** (antes do Vault assumir a senha da app):
   `bash /data/vault/separate-root-password.sh` — **com o MariaDB do
   manifesto antigo ainda rodando** (o script precisa de `exec` no pod).
   Depois aplicar `k8s/mariadb.yaml` novo do `ddl-dml-payment-api-lab`
   (lê `payment-db-root`) e conferir o rollout.
4. **Bootstrap**: `bash /data/vault/setup-vault.sh` (init se preciso,
   unseal, auth kubernetes, `vault_admin`, conexão `mariadb`, static role
   com rotação de 168h — a senha da aplicação muda **neste momento** —,
   audit log). Roda idempotente; cada execução reaplica auth/polices/roles.
   Em seguida, `bash /data/vault/setup-payment-security-secrets.sh`
   (KV v2 com hash da chave de API + senha do Redis; valores gerados
   uma vez em arquivos 600, nunca impressos).
5. **ESO**: `kubectl apply -f vault/k8s/eso-payment.yaml`. O ESO adota o
   Secret `payment-db` existente (ownerRef) e passa a mantê-lo, além de
   criar `payment-api` e `redis-auth` a partir do KV.
6. **Reloader na aplicação**: garantir a anotação no Deployment da payment
   (chart 0.2.2+: `deploymentAnnotations` nos values da app) e reiniciar
   uma vez (`rollout restart`) para o pod nascer já com a senha sincronizada.

### Rebuild após perda total do cofre

Refazer os passos 2→6 (o init gera chaves novas). A senha do usuário
`payment` no MariaDB é girada pelo Vault na criação da static role, então
não é preciso conhecer a senha anterior depois do passo 3 — mas o passo 3
precisa do root atual (que está no Secret `payment-db-root` ou, pré-migração,
em `payment-db`).

## Troubleshooting

| Sintoma | Causa provável | Ação |
| --- | --- | --- |
| `vault-0` CrashLoop com `unable to set CAP_SETFCAP` | entrypoint da imagem tombado com rootFS read-only | `command: ["vault"]` no manifesto (já aplicado) |
| ESO: `unable to log in with Kubernetes auth: 403` | TokenReview sem permissão (neste k3s não há `system:auth-delegated`) | ClusterRole `vault-token-reviewer` aplicada; conferir com `kubectl auth can-i create tokenreviews...` |
| ESO: `cannot find secret data for key: "password"` | lendo `static-roles/*` (só definição) ou `creds/*` (dinâmico) | usar `static-creds/payment-role` (já no manifesto) |
| ESO: URL com `/data/` (`database/data/...`) e 403 | provider assumindo KV v2 | `version: "v1"` no provider Vault (já no manifesto) |
| Vault selado após reboot do aparelho | hook 62 não instalado / `/data/vault/unseal.sh` ausente | conferir `~/.termux/boot/62-vault` e `~/vault-boot.log`; rodar o unseal à mão |
| Secret sincronizado, mas pod não reinicia | anotação `reloader.../auto` ausente no Deployment | conferir no chart/values; ver log do Reloader (`Changes detected in 'payment-db'`) |
| ESO `payment-api`/`redis-auth` com 403 | policy `eso-payment` sem os paths KV | rodar `setup-payment-security-secrets.sh` (regrava a policy com `secret/data/...`) |
| Tudo em `/ledger/**` devolve 401 | `PAYMENT_API_KEY_SHA256` ausente/inválido no pod, ou cliente sem `X-API-Key` | conferir as chaves (não os valores) do Secret `payment-api` e o restart após o sync |
| Erros de AUTH no Redis após a troca | app e Redis em senhas diferentes durante o rollout | aguardar os dois restarts do Reloader; conferir `envFrom` dos dois Deployments |
| DDL como `payment` falha após o V2 | least-privilege é só DML (`SELECT, INSERT`) | aplicar schema como root; a app nunca precisa de DDL |
| `Access denied` no log da app por ~1 min após rotação | janela Vault→ESO→restart | esperado; some sozinho. Se persistir, conferir o relogio/refresh do ExternalSecret |

## Validação executada (2026-12-15, resultados reais)

- Vault `1.19.0` Ready no Raft; init 1/1; `setup-vault.sh` concluiu com
  "static-creds emite credenciais para usuário 'payment'".
- ClusterSecretStore `Valid`, ExternalSecret `SecretSynced` (dono do
  Secret `payment-db`); login no MariaDB com a senha **do Secret
  sincronizado** OK.
- **Rotação forçada de verdade**: `rotate-role` → HTTP 204; o hash da
  senha no Secret mudou na 2ª checagem (~20s); o Reloader logou
  `Changes detected in 'payment-db'... updated 'payment-api-spring-app'`;
  pod novo respondeu `/ping` → `pong` e `/whoami` com o nome novo;
  0 ocorrências de `access denied` no log do pod novo.
- **Ciclo seal/unseal**: `sys/seal` → `sealed=true` → `unseal.sh` →
  `sealed=false`; ESO recuperou (`Valid`/`SecretSynced`) sem intervenção.
- Root separado: `root@'%'` e `root@localhost` alterados, Secret
  `payment-db-root` distinto, MariaDB Ready com o manifesto novo,
  payment respondendo antes/depois.
- **API key + Redis AUTH + least-privilege (2026-12-15)**: mount KV v2
  `secret` criado; `setup-payment-security-secrets.sh` gerou
  `/data/vault/payment-api-key` e `/data/vault/redis-password` (600, sem
  imprimir valores — cópias conferidas por hash no backup offline
  `cofre-galaxy-a50/`, fora do Git), gravou só o SHA-256 da chave e a
  senha do Redis no Vault e ampliou a policy `eso-payment`. ESO:
  `payment-api` e `redis-auth` em `SecretSynced`. `V2__app_least_privilege.sql`
  aplicada como root — grants de `payment.*` = só `INSERT`/`SELECT`.
  Imagem `payment-api:local-security-20261215` implantada (Helm rev. 4,
  `helm test` OK, sem log de senha gerada do Boot); Redis novo sem AUTH
  responde `NOAUTH Authentication required`. Ao vivo via túnel ao
  NodePort 30082: `/ping`/`/whoami` 200 públicos; `/ledger/balance` sem
  chave e com chave errada → 401 `invalid_api_key` (header
  `WWW-Authenticate: ApiKey`); com a chave do operador → 200. Karate
  contra o pod vivo: **11/11 cenários verdes** (POSTs INSERT + saldo/
  extrato com Redis AUTH); zero ocorrências da chave crua nos
  logs/relatórios da execução.
