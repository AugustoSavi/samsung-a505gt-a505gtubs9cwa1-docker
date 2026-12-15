# AGENTS.md — Homelab Galaxy A50 (k3s + CI/CD Spring)

> Manual operacional para agentes (e humanos) continuarem evoluindo este ambiente.
> Este arquivo fica na raiz do repo `home-server` de propósito: ele deve
> **sobreviver** à extração de `blue-green-deployment-simulation/` em
> repositórios independentes. Trate-o como a fonte da verdade operacional;
> os READMEs de cada repo detalham o uso local, este arquivo registra o
> contexto, os contratos entre repos e as restrições do Android.

Última validação completa: 2026-12-11 (pipeline + deploy blue/green + HPA + acesso via Tailscale).

---

## 1. Contexto

- **Hardware:** Samsung Galaxy A50 (SM-A505GT), Android 11, ARM64, kernel 4.14,
  ~3,5 GB de RAM (~850 MB livres com 2 pods Spring rodando).
- **Infra já existente e funcionando — NÃO remover/reinstalar sem instrução explícita:**
  Docker Engine (Termux), Pi-hole, Tailscale, **k3s nativo v1.37.3+k3s1** rodando
  como root (binário manual, containerd próprio do k3s, SQLite, sem systemd),
  **Zot** como registry privado em `localhost:5000` no celular.
- **Acesso:** `ssh -p 8022 u0_a260@galaxy-a50` (MagicDNS da tailnet; IP atual
  `100.94.196.72`, confirme com `tailscale status`). Root via `su -c`.
  O usuário Termux **não** lê `/data/k3s` — comandos de cluster sempre com `su`.
- **k3s:** kubeconfig em `/data/k3s/kubeconfig.yaml` (server `https://127.0.0.1:6443`),
  binário em `/data/k3s/bin/k3s`, boot via `/data/k3s/run-k3s.sh`
  (cópia versionada em `k3s/` deste repo) + hook `~/.termux/boot/60-k3s`.
  Detalhes e workarounds de rede/cgroups: ver `k3s/README.md` (seção "Workarounds").
- **Zot:** HTTP sem TLS/auth, só LAN/tailnet, **nunca** expor na internet.
  Operação em `zot/README.md` deste repo.
- **Vault + ESO + Reloader (permanente, desde 2026-12-15):** cofre do cluster
  no namespace `vault` (Raft em PVC local-path, sem NodePort) com rotação
  automática das senhas de banco; ESO (`external-secrets`) sincroniza o
  Secret e o Reloader reinicia a app. Operação em `vault/README.md`.

## 2. Mapa pós-extração (três repositórios independentes)

A pasta `blue-green-deployment-simulation/` é temporária. O destino são três
repos autocontidos — cada um deve funcionar sozinho, sem depender de caminho
irmão (a integração entre eles acontece **só** pelo workflow, via variáveis):

| Repo | Conteúdo | Exemplo de nome |
| --- | --- | --- |
| **app** | Spring Boot + `Dockerfile` + `deploy/values*.yaml` + `.github/workflows/pipeline.yml` | `AugustoSavi/spring-app-ping-lab` |
| **charts** | `spring-app` (genérico) + `spring-router` (Service estável blue/green) | `AugustoSavi/spring-charts-lab` |
| **pipeline** | `scripts/` (`00`–`05` + `pipeline.sh` + `lib.sh`), `examples/` | `AugustoSavi/spring-pipeline-lab` |

Preparação da extração (2026-12-11): defaults de monorepo removidos do
pipeline (`--chart`/`HELM_CHART` obrigatórios p/ deploy, `--router-chart`/
`ROUTER_CHART` p/ `--promote`) e documentação sem referências `../` entre
pastas. Os três repos foram criados no GitHub e clonados em `~/Documentos`
com o mesmo nome do repo; árvores copiadas e docs ajustadas — falta
commit/push (mediante autorização) e configurar `vars`/`secrets` no repo app.
Roteiro completo: `blue-green-deployment-simulation/EXTRACTION.md`
(enquanto o workspace existir).

O que **fica neste repo pai** (`home-server`): infra do celular —
`k3s/`, `zot/`, `vault/`, `termux-boot/`, `pihole/`, `monitoring/` etc.,
incluindo o forwarder `k3s/router-forward.sh` e os hooks
`termux-boot/61-router-forward` e `termux-boot/62-vault`.

Ao extrair, copie para cada repo o `README.md` da pasta correspondente
(`app/README.md`, `charts/README.md`, `pipeline/README.md`) e este contexto
resumido quando necessário. Não misture os três num repo só de novo sem motivo.

## 3. Fluxo de CI/CD validado

```text
git push / PR / workflow_dispatch (repo app, GitHub Actions)
  -> checkout app + pipeline + charts (tokens via secrets, sem persistir)
  -> Tailscale (tag:ci) + chave SSH dedicada -> Galaxy A50
  -> túnel SSH localhost:5000 (registry Zot)
  -> pipeline/scripts:
       01-test.sh     Maven test em container (JDK só no container)
       02-build.sh    imagem linux/arm64 via buildx/QEMU
       03-scan.sh     Trivy imagem (gate) + secrets nos fontes + SBOM CycloneDX
       04-publish.sh  docker push no Zot (localhost:5000)
       05-deploy.sh   Helm via túnel SSH p/ API do k3s + helm test
  -> app responde em http://galaxy-a50:30081/ping (tailnet) -> "pong"
```

Comportamento do workflow (repo app):
- `pull_request`: testa, constrói ARM64 e escaneia — **não** publica nem faz deploy;
- `push` em `main`: idem + publica no Zot — **não** faz deploy;
- `workflow_dispatch` com `deploy=true`: publica e implanta a trilha escolhida;
  `promote=true` aponta o `spring-router` para ela.

Localmente, o mesmo fluxo roda com variáveis de ambiente (ver `pipeline/examples/env.example`).

## 4. Contratos entre os repos

### 4.1 Workflow do repo app ↔ pipeline/charts

Variáveis do GitHub (`vars`): `PIPELINE_REPO`, `PIPELINE_REF` (def. `main`),
`PIPELINE_SUBPATH` (vazio se o pipeline for o repo raiz; `pipeline` em monorepo),
`CHART_REPO`, `CHART_REF`, `CHART_APP_PATH` (def. `spring-app`),
`CHART_ROUTER_PATH` (def. `spring-router`), `IMAGE_REPO`
(def. `localhost:5000/spring-app`), `APP_NAMESPACE` (def. `apps`).

Segredos (`secrets`) — **nunca** versionar nem imprimir em log:
`REPO_TOKEN` (leitura dos repos privados pipeline/charts, opcional se públicos),
`TS_OAUTH_CLIENT_ID`, `TS_OAUTH_SECRET`,
`PHONE_HOST`, `PHONE_SSH_PORT` (8022), `PHONE_SSH_USER` (u0_a260),
`PHONE_SSH_PRIVATE_KEY` (chave **dedicada** do CI), `PHONE_SSH_KNOWN_HOSTS`.

### 4.2 Pipeline (`lib.sh`) — variáveis principais

Defaults já pensados p/ o A50: `PLATFORM=linux/arm64`,
`MAVEN_IMAGE=maven:3.9-eclipse-temurin-21`, `TRIVY_IMAGE=aquasec/trivy:0.77.0`,
`SECURITY_GATE=enforce`, `TRIVY_SEVERITY=HIGH,CRITICAL`,
`SSH_HOST=galaxy-a50`, `SSH_PORT=8022`, `API_LOCAL_PORT=16443`,
`NAMESPACE=apps`, `HELM_TIMEOUT=420s`,
`ROUTER_SERVICE_TYPE=NodePort`, `ROUTER_NODEPORT=30080` (ver §6).

Ordem das etapas é fixa e **qualquer falha interrompe** (`set -euo pipefail`);
imagem reprovada no Trivy **não** é publicada nem implantada. Rollback:
`helm history`/`helm rollback` da release da trilha, ou promover a outra trilha
no router.

### 4.3 Contrato da aplicação (imagem)

Toda app Spring deste homelab deve seguir:

- Java 21, Spring Boot atual (validado: 4.2.0), Maven; endpoint `GET /ping` →
  corpo `pong` (o teste de integração depende disso — não mude o contrato à toa);
- `GET /whoami` → `pong from <nome-do-pod>` usando env `POD_NAME`
  (Downward API) com fallback `HOSTNAME`;
- Porta 8080; probes HTTP em `/ping`;
- **UID/GID de runtime `65532`** no Dockerfile **e** no chart
  (`runAsUser/runAsGroup/fsGroup`) — ver restrição crítica nº 1;
- `JAVA_OPTS` enxuto p/ nó pequeno (default do chart), `readOnlyRootFilesystem`
  com `emptyDir` em `/tmp`;
- Resources de referência p/ o A50: requests `100m/192Mi`, limits `1000m/512Mi`;
- `apk upgrade --no-cache` na imagem runtime Alpine (CVEs HIGH do SO);
- Tag de imagem **imutável** (SHA do commit no CI).

### 4.4 Contrato dos charts

- `spring-app`: genérico. Chaves centrais: `image.*`, `track` (`""`/`blue`/`green`,
  entra no seletor), `service.enabled` (desligar em blue/green), `env`/`envFrom`,
  `probes.*` (startup default 60×5s), `resources`, `autoscaling`
  (`enabled/minReplicas/maxReplicas/targetCPUUtilizationPercentage`).
  Schema JSON rejeita chave desconhecida — `helm lint` deve passar limpo.
- `spring-router`: Service estável; `appName` = valor de
  `app.kubernetes.io/name` das releases, `activeTrack` = `blue|green`,
  `service.type`/`service.nodePort` p/ exposição (ver §6).
- Blue/green = **duas releases** do `spring-app` (mesmo `name`, `track`
  diferente, Service próprio desligado) + 1 release do `spring-router`.
  Trocar `track` de release existente exige reinstalar; promover = `helm upgrade`
  do router com outro `activeTrack`.
- `helm test`: standalone bate no Service da release; em blue/green o teste por
  trilha é pulado **por design** (`TEST SUITE: None`) e quem valida é o teste
  do router. Não trate isso como falha.

### 4.5 Cofre de segredos — Vault + ESO + Reloader (permanente)

Detalhes operacionais completos em `vault/README.md` (deste repo). Resumo:

- **Vault 1.19.0** single-node no namespace `vault`, Raft em PVC local-path,
  ClusterIP-only (sem NodePort). Database engine com **static role**
  `payment-role` (usuário `payment`, rotação **168h**; senha atual em
  `database/static-creds/payment-role` — `static-roles/*` devolve só a
  definição). Plugin usado: `mysql-database-plugin`.
- **ESO 2.15.0** (`external-secrets`, webhook/cert-controller desligados):
  ClusterSecretStore `vault` com auth Kubernetes (role `payment-db` →
  SA `external-secrets`), `refreshInterval: 1m`, dono do Secret
  `apps/payment-db` (`DB_USER/DB_NAME/DB_PASSWORD`). **Nunca criar/editar
  esse Secret à mão.**
- **Reloader** (chart 2.2.21): a payment tem
  `reloader.stakater.com/auto: "true"` (`deploymentAnnotations` do chart
  0.2.2+); cada sincronização do ESO reinicia o Deployment.
- Senha do **root** do MariaDB separada, fora do Vault: Secret
  `apps/payment-db-root`. Usuário de gestão do Vault no banco:
  `vault_admin@%` (senha em `/data/vault/vault-admin.pw`).
- **Chave de API + Redis AUTH (desde 2026-12-15):** Vault KV v2 guarda
  `secret/payment-api` (campo `api_key_sha256`) e `secret/redis` (campo
  `password`); o ESO (`vault-kv`) sincroniza `apps/payment-api` e
  `apps/redis-auth`. A payment exige `X-API-Key` em `/ledger/**`
  comparando o SHA-256 apresentado em tempo constante (401 fail-closed;
  `/ping`/`/whoami`/actuator públicos, resto deny-by-default) e o Redis
  exige `--requirepass`. A chave crua e a senha do Redis ficam só em
  `/data/vault/payment-api-key`/`redis-password` (600) + backup offline —
  nunca no cluster/Git. Usuário `payment` do MariaDB só tem
  `SELECT, INSERT` em `payment.*` (V2 aplicada como root; DDL só root).
- Segredos do aparelho em `/data/vault/` (600, **nunca** no Git):
  `keys.json`, `root-token`, `vault-admin.pw`, `payment-api-key`,
  `redis-password`. Perder `keys.json` =
  perder o cofre — manter cópia offline. Boot des-sela via
  `termux-boot/62-vault` → `/data/vault/unseal.sh`.
- Quirks já validados (não redescobrir): entrypoint da imagem do Vault
  morre com rootFS read-only (`command: ["vault"]`); probes tcpSocket
  (health devolve 501 selado); **não existe** `system:auth-delegated`
  neste k3s (ClusterRole dedicada `vault-token-reviewer`); JWT do reviewer
  mora na config do Vault via Secret de SA de longa duração — um token
  de 1h quebraria o ESO depois da expiração; provider do ESO com
  `version: "v1"` (sem `/data/` na URL).
- Rotação sob demanda: `PUT database/rotate-role/payment-role` (ver
  `vault/README.md`); o ciclo completo Vault→ESO→Secret→Reloader→pod foi
  validado em 2026-12-15 (rotação forçada + ciclo seal/unseal).

## 5. HPA por CPU (estado atual)

- Pré-requisito: **metrics-server** no `kube-system`. Neste k3s ele **não** vem
  habilitado: foi instalado manualmente o `components.yaml` **v0.9.1** do upstream,
  com patch de args `--kubelet-insecure-tls=true` (CA do k3s) e
  `--metric-resolution=15s`. Se `kubectl top` falhar, reinstale assim antes de
  mexer no HPA.
- Values atuais (app): `autoscaling.enabled=true`, `minReplicas=1`,
  `maxReplicas=2`, `targetCPUUtilizationPercentage=70` nas duas trilhas.
  Utilização é relativa ao **request** (100m): idle da JVM já é ~15m, então o
  gatilho efetivo é ~70m sustentados. Só a trilha ativa escala de verdade.
- Teto prático no A50: 2 réplicas **só** na ativa. Scale-out leva ~40s sob carga;
  scale-down só após estabilização (~5 min). Cold start de réplica nova gera
  burst de CPU (pode inflar o TARGETS por um tempo — comportamento normal).
- Validado: 25 threads/100s via tailnet → green 1→2 (pico 478m), blue ficou em 1;
  12× `/whoami` distribuíram 6/6.

## 6. Exposição pela tailnet (NodePort + socat)

- O router é `NodePort 30080`, mas **NodePort não é alcançável de peers da
  tailnet** neste aparelho (ver restrição nº 2). O caminho que funciona é um
  forwarder com **socket real**: `socat TCP-LISTEN:30081,fork,reuseaddr
  TCP:127.0.0.1:30080`, rodando como root no celular
  (`/data/k3s/router-forward.sh`, loop com respawn; hook de boot
  `~/.termux/boot/61-router-forward`).
- URL para qualquer dispositivo da tailnet: `http://galaxy-a50:30081/ping`
  (ou pelo IP `100.x.x.x:30081`). A 30081 também escuta na LAN — aceitável em
  casa; **nunca** exponha Zot/k3s na internet.
- Alternativa rápida por máquina, sem socat:
  `ssh -p 8022 -L 8080:<ClusterIP-do-router>:80 u0_a260@galaxy-a50`.

## 7. Restrições críticas do Android/k3s (não redescobrir do zero)

1. **UID de app (10000–19999) não pode abrir socket de rede** (`EPERM`):
   Tomcat morria com `SocketException: Operation not permitted` (nem `nc -l`
   subia). Nem dar o grupo `3003` (AID_INET) resolve. **Use UID/GID 65532**
   em containerd e no chart. Vale para qualquer app nova, não só esta.
2. **NodePort via Tailscale não funciona** (netstack userspace só entrega p/
   socket real). Solução em §6. SSH funciona pelo mesmo motivo (socket real).
3. **k3s CLI**: a sintaxe é `k3s kubectl <verbo> ... -n <ns>` — `k3s kubectl -n`
   é inválido.
4. **API do k3s retorna 401 em `/version`** sem auth: nos health checks de túnel,
   200/401/403 significam "túnel OK".
5. **Helm 4**: `--atomic` virou `--rollback-on-failure` (o `05-deploy.sh` já
   detecta a versão). Não reintroduza `--atomic` fixo.
6. **Trivy em fontes**: escanear `vuln` no `pom.xml` resolve dependências remotas
   e bate em rate limit (HTTP 429) do Maven Central. O scan da **imagem** já
   cobre o JAR; em fontes escaneie só `secret`.
7. **Registry/mirror**: o `registries.yaml` do k3s precisa declarar
   `localhost:5000 -> http://127.0.0.1:5000` (além de `192.168.10.3:5000`) para
   o node puxar imagens publicadas via túnel. Zot é HTTP puro.
8. **Cold start do Spring no A50**: processo ~7–15s, rollout completo passa de
   60s. Por isso startup probe de 60×5s e timeout de Helm de 420s.
9. **Rede Android**: `FORWARD DROP` do Android antes do flannel e `netd`
   reaplicando regras — correções já vivem em `k3s/netfix*.sh` +
   `netfix-watch.sh`; detalhes no `k3s/README.md`. Não duplique essa lógica.
10. **Não matar o containerd do Docker** do celular — o k3s usa o **dele**.
    Sintomas de "dois containerd" são esperados.
11. **Pod em `Running` ≠ saudável**: valide readiness + endpoint (`/ping`,
    `/whoami`) e `helm test` antes de declarar sucesso.

## 8. Segurança (regras permanentes)

- Nenhuma credencial em Git, values, scripts ou `env.example` (só placeholders).
- Nos workflows: `permissions: contents: read`, `persist-credentials: false`
  nos checkouts, `StrictHostKeyChecking yes` com `known_hosts` fixado dos secrets.
- Nunca imprimir kubeconfig (contém client cert/key e **não** é mascarado pelo
  GitHub), chave privada fu0_a260SSH, tokens ou dump de ambiente (`env`/`set -x` proibidos
  nos scripts). O kubeconfig de trabalho fica em diretório temporário fora do
  workspace e é apagado ao fim do deploy.
- Artefatos de CI: apenas `reports/` (logs Maven/Docker, Trivy/SBOM, digest,
  summary). Nada de `.ssh`, kubeconfig ou `.git` dentro deles.
- Gate de segurança **bloqueante** (`HIGH,CRITICAL`) por padrão; exceção só com
  justificativa e prazo registrados, nunca silenciosa.
- Secrets `payment-db`, `payment-api` e `redis-auth` são mantidos pelo
  ESO a partir do Vault (§4.5): nunca criar/editar à mão nem imprimir
  valores; idem para `keys.json`/`root-token`/`payment-api-key`/
  `redis-password` em `/data/vault`.
- Zot/k3s expostos somente na LAN/tailnet. Se um dia houver exposição externa,
  será via mecanismo dedicado (não abrir porta do node).

## 9. Regras de trabalho para o agente

1. **Uma etapa por vez**: diagnosticar → planejar → implementar o mínimo →
   validar → documentar → só então avançar. Não simular sucesso; se uma etapa
   falhar, parar, mostrar o erro real e propor a menor correção.
2. **Inspecione o estado atual antes de mexer** (`kubectl get pods/hpa`,
   `helm list`, `curl` na tailnet, `free -m` no celular). O estado muda.
3. Não remover/reinstalar/configurar de novo os serviços existentes
   (Docker do celular, Pi-hole, Tailscale, k3s, Zot, forwarder) sem necessidade
   demonstrada.
4. Preferir comandos compatíveis com Termux/Android; nada de systemd,
   Docker-in-Docker ou NAT/rede nova sem justificativa.
5. Depois de editar chart/script/workflow: `helm lint`, `helm template`
   (standalone/blue/green/router), `bash -n` nos scripts e parse de YAML
   **antes** de rodar o pipeline.
6. Valide app de verdade: pod Ready + `/ping` e `/whoami` respondendo
   (preferir via `http://galaxy-a50:30081/...`) + `helm test` do router.
7. **Não commitar nem dar push a menos que o usuário peça explicitamente.**
   Ao concluir, mostre `git status` dos repos afetados.
8. Mantenha os três repos autossuficientes (§2); mudanças de contrato entre
   eles devem ser feitas nos dois lados (ex.: novo env obrigatório no chart
   **e** nos values da app; nova variável no `lib.sh` **e** no `env.example`).
9. Registre resultados reais (comandos e saídas) no `STEPS.md` do workspace
   de origem ou no README do repo dono da mudança — não invente resultado.

## 10. Estado validado (snapshot 2026-12-11)

- Namespace `apps`: releases `spring-app-blue`, `spring-app-green`,
  `spring-router` (tráfego ativo: `green` na ocasião da validação).
- Imagens locais de validação: `localhost:5000/spring-app:local-boot420-uid`
  (pré-`/whoami`) e `local-whoami-1` (com `/whoami`, digest `sha256:7cddbe74…`).
  No CI a tag é o SHA completo do commit.
- HPA ativo 1→2 @70% CPU nas duas trilhas; metrics-server v0.9.1 manual.
- Acesso externo validado: `http://galaxy-a50:30081/ping` → `pong`;
  `/whoami` → `pong from spring-app-green-<rs>-<pod>`.
- **Atualização 2026-12-15 (cofre):** Vault+ESO+Reloader permanentes (§4.5);
  `payment-db` sincronizado do Vault (rotação 168h), root separado em
  `payment-db-root`, ciclo completo de rotação e seal/unseal validados.
- **Atualização 2026-12-15 (segurança da payment):** imagem
  `payment-api:local-security-20261215` no ar com API key por SHA-256
  (`/ledger/**` 401 sem/errada, 200 com a chave do operador; probes
  públicos), Redis com AUTH (`NOAUTH` sem senha), MariaDB `payment` só
  com `SELECT, INSERT`; ESO `payment-api`/`redis-auth` em `SecretSynced`
  e Karate contra o pod vivo 11/11 verde. Detalhes em `vault/README.md`.

## 11. Checklist — subir uma nova aplicação Spring

1. Criar repo da app a partir do template da app atual: código + `Dockerfile`
   multi-stage com **UID 65532**, `apk upgrade`, runtime JRE Alpine, non-root.
2. Endpoints `/ping` (`pong`) e `/whoami`; teste de integração cobrindo os dois.
3. `deploy/values.yaml` (standalone), `values-blue.yaml`, `values-green.yaml`
   com: `env POD_NAME` (Downward API), resources do §4.3 e bloco `autoscaling`
   (1→2 @70%) nas trilhas.
4. Copiar `.github/workflows/pipeline.yml` ajustando `vars`/`secrets` (§4.1) e
   paths (`CHART_APP_PATH` etc.). Manter `persist-credentials: false`.
5. Validar local: `helm lint/template` → pipeline (teste/build/scan/publish) →
   deploy blue → conferir `/whoami` → deploy green → promover no router →
   conferir pelo tailnet + `helm test`.
6. Só então considerar commit/push (mediante pedido).

## 12. Troubleshooting rápido

| Sintoma | Causa provável | Ação |
| --- | --- | --- |
| Pod em CrashLoopError com `SocketException: Operation not permitted` | UID na faixa 10000–19999 (§7.1) | Usar 65532 na imagem e no chart |
| `ImagePullBackOff` p/ `localhost:5000` | Mirror ausente no `registries.yaml` ou túnel fechado (§7.7) | Conferir mirror; reabrir túnel `ssh -L 5000` |
| `helm test` = `TEST SUITE: None` em blue/green | Por design (§4.4) | Validar com `helm test` do router |
| HPA com `TARGETS <unknown>` | metrics-server parado (§5) | Reinstalar/verificar o deployment em `kube-system` |
| `curl` da tailnet com timeout (NodePort) | forwarder socat parado (§6) | `pgrep -f socat`; subir `/data/k3s/router-forward.sh` |
| Rollout não fica pronto em ~60s | Cold start do Spring no A50 (§7.8) | Aguardar; conferir startup probe 60×5s e timeout 420s |
| Trivy bloqueando HIGH/CRITICAL | Base Alpine ou deps Java desatualizadas | `apk upgrade` no runtime; subir Spring Boot/deps e reescanear |
| OOMKilled/reinícios sob HPA | Réplicas demais p/ RAM (§5) | `maxReplicas: 2` só na ativa; reduzir requests |
| `kubectl top` = "Metrics API not available" | metrics-server ausente (§5) | Instalar conforme §5 |
| ESO `SecretSyncedError` com 403 no login Kubernetes | TokenReview sem permissão (§4.5) | Conferir ClusterRole `vault-token-reviewer` (`kubectl auth can-i create tokenreviews...`) e o Secret do reviewer |
| ESO `cannot find secret data for key: "password"` | lendo `static-roles/*` ou `creds/*` | Path certo: `static-creds/payment-role` + provider `version: "v1"` |
| Credencial do banco congelada após reboot do celular | Vault selado (hook 62 não rodou) | `~/.termux/boot/62-vault` + `su -c /data/vault/unseal.sh`; ver `vault/README.md` |
| Pod não reinicia após rotação da senha | anotação do Reloader ausente | `deploymentAnnotations` no Deployment; log do Reloader `Changes detected in 'payment-db'` |

## 13. Backlog de evoluções (só quando justificadas)

- Publicar charts como OCI no Zot (`helm push ... oci://localhost:5000/charts`)
  e consumir por versão, em vez de checkout por ref;
- PDB (`pdb.enabled` já existe no chart) ao ter ≥2 réplicas como padrão;
- HPA também por memória se o perfil da app pedir (chart já suporta);
- Runner self-hosted no próprio A50 ou em outra máquina da tailnet, se o
  runner GitHub ficar lento por causa do QEMU;
- Revisitar Nexus (plano original) apenas se houver requisito real de
  Maven proxy/hosted — hoje o Zot + Maven Central resolvem com menos RAM;
- Ingress (Traefik do k3s) + hostname dedicado, se surgirem várias apps —
  mantendo a exposição externa atrás do forwarder/NodePort, sem abrir o node.

## 14. Comandos úteis

```bash
# Acesso / cluster (do workstation, via tailnet)
ssh -p 8022 u0_a260@galaxy-a50
su -c 'export KUBECONFIG=/data/k3s/kubeconfig.yaml
       /data/k3s/bin/k3s kubectl -n apps get pods,hpa,svc -o wide
       /data/k3s/bin/k3s kubectl -n apps top pods'

# App pela tailnet
curl http://galaxy-a50:30081/ping
curl http://galaxy-a50:30081/whoami

# Pipeline local completo (a partir do repo pipeline, com env ajustado;
# APP_DIR/HELM_CHART/ROUTER_CHART apontam para os clones de app/charts)
cp examples/env.example .env.local && set -a && source .env.local && set +a
./scripts/pipeline.sh --track green --values "$APP_DIR/deploy/values-green.yaml" --promote

# Túnel do registry p/ push manual (o workflow abre o seu próprio)
ssh -p 8022 -fN -L 5000:127.0.0.1:5000 u0_a260@galaxy-a50
curl http://127.0.0.1:5000/v2/_catalog
```

---

*Documentos relacionados neste repo pai: `k3s/README.md` (instalação/operação
do k3s e workarounds), `zot/README.md` (registry), `termux-boot/README.md`
(serviços no boot). Nos repos extraídos: `README.md` de cada um e, enquanto
existir, o `STEPS.md` do workspace que originou esta migração.*
