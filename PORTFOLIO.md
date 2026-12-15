# Homelab Galaxy A50 — plataforma Kubernetes em smartphone

> Visão de portfólio do projeto (currículo/entrevistas). O manual operacional
> continua sendo o [`AGENTS.md`](AGENTS.md); as decisões e problemas estão em
> [`docs/adr/`](docs/adr/). Este repositório (`home-server`) guarda a infra do
> aparelho (kernel/k3s/Zot/monitoramento); apps, charts e pipeline vivem em
> repos próprios.

## O que é

Uma plataforma **production-like** rodando num Samsung Galaxy A50
(SM-A505GT, Android 11, kernel 4.14, ~3,5 GB de RAM): kernel customizado com
Docker, k3s nativo, registry privado (Zot), CI/CD reutilizável no GitHub
Actions, deploy blue/green com HPA, observabilidade (Prometheus/Grafana/
Alertmanager→Discord, Loki/Fluent Bit para logs e Tempo opt-in para
traces) e duas aplicações Spring Boot de demonstração — tudo atrás de
Tailscale, sem expor nada à internet.

## Arquitetura

```mermaid
flowchart TB
    subgraph GH["GitHub — 9 repositórios independentes"]
        APPS["Apps Spring<br/>ping-lab · payment-api"]
        CHARTS["charts<br/>spring-app · spring-router (OCI)"]
        PIPE["pipeline-lab<br/>scripts 00–08 + workflows reutilizáveis"]
        QA["QA externo<br/>karate · k6-ping · k6-payment"]
        DDL["ddl-dml<br/>DDL/DML + MariaDB/Redis"]
    end

    subgraph CI["GitHub Actions (por repo de app)"]
        SEC["gitleaks<br/>gate de segredos"]
        TEST["test<br/>Maven/JDK 21 em container"]
        BUILD["build ARM64<br/>buildx/QEMU"]
        SCAN["scan<br/>Trivy + SBOM (gate HIGH/CRITICAL)"]
        PUB["publish + cosign<br/>Zot localhost:5000"]
        DEP["deploy/promote<br/>Helm via túnel SSH"]
        SEC --> TEST --> BUILD --> SCAN --> PUB --> DEP
    end

    subgraph PHONE["Galaxy A50 — nó único (k3s + Docker host)"]
        ZOT["Zot registry<br/>imagens + charts OCI"]
        K3S["k3s · namespace apps<br/>blue/green + HPA 1→2"]
        ROUTER["spring-router<br/>NodePort 30080"]
        SOCAT["socat 30081<br/>socket real p/ tailnet"]
        PAY["payment-api<br/>logs JSON · NodePort 30082"]
        MDB[("MariaDB 11<br/>ledger")]
        REDIS[("Redis")]
        BKP["backup diário 03:00<br/>retenção 7d + sha256"]
        FLB["Fluent Bit (DaemonSet)<br/>tail CRI /var/log/containers<br/>filtro kubernetes via API local"]
        K3S --> ROUTER --> SOCAT
        K3S --> PAY --> MDB
        PAY --> REDIS
        MDB -. dump .-> BKP
        K3S -. stdout JSON .-> FLB
    end

    subgraph OBS["Observabilidade no aparelho (Docker host)"]
        PROM["Prometheus<br/>scrapes + blackbox probes"]
        GRAF["Grafana<br/>serviços · bateria · SLO · logs<br/>/d/payment-api-logs"]
        REC["Recording rules<br/>SLO 99,5% / error budget 30d"]
        AM["Alertmanager"]
        RELAY["relay Discord :19094<br/>webhook só no aparelho"]
        DISC["Discord<br/>alertas + falhas de backup"]
        LOKI["Loki :3100<br/>perfil logs · UID 65532 · retenção 7d"]
        TEMPO["Tempo :3200 · OTLP :4318<br/>perfil tracing · desligado (opt-in)"]
        PROM --> REC --> GRAF
        PROM --> AM --> RELAY --> DISC
        BKP -. erro .-> RELAY
        FLB --> LOKI --> GRAF
        TEMPO -. datasource provisionado .-> GRAF
    end

    APPS --> CI
    CHARTS --> CI
    PIPE --> CI
    QA -->|load-test / E2E| CI
    DDL -. schema aplicado antes .-> PHONE
    CI -->|Tailscale tag:ci + SSH + túneis| PHONE
    PUB --> ZOT
    PHONE -->|"curl galaxy-a50:30081/ping"| USER["Dispositivos da tailnet / LAN"]
    K3S --> PROM
    PAY --> PROM
    PROM -->|"sondas /ping"| SOCAT
    PROM -->|"sondas /ping"| PAY
    PAY -. OTel agent (OTEL_ENABLED=false) .-> TEMPO
```

## Mapa dos repositórios

| # | Repo | Conteúdo |
| --- | --- | --- |
| 1 | `home-server` (este) | Kernel/recovery, k3s, Zot, Termux:Boot, Pi-hole, monitoramento (Prometheus/Grafana/Alertmanager/blackbox, Loki + Fluent Bit + dashboard de logs, Tempo opt-in), forwarder socat, ADRs e drills |
| 2 | `spring-app-ping-lab` | App Spring de referência (`/ping`, `/whoami`, Actuator/Micrometer, OpenAPI versionado) |
| 3 | `spring-payment-api-lab` | Payment API + ledger append-only (MariaDB, Redis, saldo com idempotência), DDD/Clean Architecture, logs JSON (`correlationId`/`trace_id`) e tracing OTel opt-in |
| 4 | `spring-charts-lab` | Charts Helm genéricos `spring-app`/`spring-router`, publicados como **OCI** no Zot |
| 5 | `spring-pipeline-lab` | Scripts `00`–`08`, workflows reutilizáveis (build/deploy/promote/hpa/load genérico), relatório de escala |
| 6 | `karate-payment-api-lab` | Testes Karate E2E contra o pod em execução (QA) |
| 7 | `ddl-dml-payment-api-lab` | DDL/DML do ledger + manifestos MariaDB/Redis |
| 8 | `k6-app-ping-lab` | Cenários k6 da ping-lab (o workflow de carga do pipeline é cenário-agnóstico) |
| 9 | `k6-payment-api-lab` | Cenários k6 da payment-api (jornada in/out/saldo + smoke) |

## Evidências (resultados reais, não roadmap)

- **Carga/HPA**: experimento k6 versionado (`spring-pipeline-lab/examples/scale-report-2026-12-12.md`) — 2.054 requisições, 0 falhas, HPA 1→2 réplicas só na trilha ativa.
- **Alertas**: 12 regras no Prometheus (`monitoring/alerts.yml`) entregues ao Discord via Alertmanager + relay; validadas com alerta de teste real (ver `monitoring/README.md`). Inclui `BatteryTemperatureHigh` (>30,0 °C) e dashboard dedicado do celular (`/d/galaxy-a50-phone`: temperatura/carga/tensão/corrente/estado).
- **SLO/error budget**: blackbox sondando `/ping` das duas apps (200 + corpo `pong`) a cada 15 s; recording rules em `monitoring/recording-rules.yml` (alvo 99,5%/30d, budget restante/consumido, downtime) e dashboard `/d/galaxy-a50-slo`; `SLOErrorBudgetLow` alerta abaixo de 25% de budget.
- **Backup diário**: daemon no aparelho roda dump do MariaDB às 03:00 (retenção 7 dias, `gzip -t` + sha256) e avisa no Discord em qualquer falha (`monitoring/mariadb-backup*.sh`); dump manual continua coberto pelo drill abaixo.
- **Drill de restore**: backup/​restore do MariaDB do ledger executado no cluster — contagens conferem, restore em 4 s (volume de teste pequeno; ver [`docs/drill-mariadb.md`](docs/drill-mariadb.md)).
- **Segurança**: gitleaks bloqueante nos 9 repos + no job inicial do pipeline, Dependabot semanal (Maven/Docker/Actions), gate Trivy, SBOM CycloneDX, cosign keyless, NetworkPolicy/PDB nos charts, segredos fora do Git (inclusive o webhook do Discord, só no aparelho).
- **Cofre + rotação automática de senhas (2026-12-15)**: HashiCorp Vault permanente no A50 (Raft em PVC, namespace `vault`) com database engine e static role do MariaDB (rotação de 168h), autenticação Kubernetes via TokenReview (sem token de bootstrap), External Secrets Operator sincronizando o Secret `payment-db` a cada 1 min e Reloader reiniciando a aplicação — ciclo completo validado com rotação forçada real (senha trocada no banco → Secret atualizado → pod reiniciado → `/ping` OK, zero `access denied`) e com ciclo selar/des-selar via hook de boot. Senha do root separada da senha da aplicação. Ver `vault/README.md`.
- **Segurança da aplicação (2026-12-15)**: Spring Security stateless com API key (`X-API-Key`) protegendo `/ledger/**` da payment-api — a app guarda só o SHA-256 da chave (Vault KV → ESO → Secret `payment-api`, comparação em tempo constante, fail-closed com 401); Redis 7 com `--requirepass` (Secret `redis-auth` do Vault) e usuário MariaDB da app reduzido a `SELECT, INSERT` em `payment.*` (schema só como root). Validado ao vivo no A50: probes públicos 200, `/ledger/**` 401 sem/com chave errada e 200 com a chave do operador, Redis sem AUTH → `NOAUTH`, e Karate **11/11 cenários verdes** contra o pod. Ver `vault/README.md`, seção "Segurança da aplicação".
- **Testes**: suítes JUnit/Testcontainers + contrato OpenAPI anti-drift nas apps; Karate e k6 em repos de QA separados, rodando contra o pod vivo.
- **DDD/Clean Architecture (2026-12-14)**: payment-api reestruturada em `domain` (puro) → `application` (use cases + ports) → `adapters` (web/JDBC/Redis), com ArchUnit barrando dependência reversa — 25 testes verdes, contratos HTTP intactos (ver `spring-payment-api-lab/README.md`).
- **Logs JSON + tracing (2026-12-14)**: logs estruturados com `correlationId`/`trace_id` no MDC, javaagent OTel opt-in → Tempo, Loki + datasources versionados sob perfis opt-in do compose; validados ponta-a-ponta na estação de trabalho (trace `POST /ledger/entries → SELECT/INSERT` no Tempo, linha localizada no Loki por `correlationId`). **No aparelho**: Loki ativo (perfil `logs`, UID 65532), Fluent Bit aplicado/validado no k3s Android (`hostNetwork`, tail CRI `/var/log/containers`, JSON mesclado pelo filtro kubernetes) e dashboard **Spring Payment API — Logs** (`/d/payment-api-logs`) importado no Grafana com volume, nível, WARN/ERROR e lançamentos do ledger. O **Tempo** segue como perfil opt-in desligado e o tracing da app (`OTEL_ENABLED=false`) também — ativação sob demanda (ver `monitoring/README.md`).

## Problemas reais enfrentados (e onde estão explicados)

Kernel sem SysV IPC, UID de app sem socket, NodePort inalcançável pela
tailnet, DNAT `multiport` ausente, cold start lento da JVM no A50, payload
genérico do Alertmanager rejeitado pelo Discord… Cada um virou um ADR curto
com contexto → decisão → consequências: [`docs/adr/`](docs/adr/).

## Limites honestos

É um homelab de um nó só, com ~850 MB de RAM livre em operação: nada de
cAdvisor ou múltiplas réplicas fora da trilha ativa; Loki está ativo como
perfil opt-in iniciado manualmente e o Tempo segue desligado por padrão.
As escolhas registram esses trade-offs explícitamente — são parte do
aprendizado, não vergonha.

Próxima fronteira desenhada (ainda não implementada): rate limit por IP +
global e proteção anti-DDoS em camadas — desenho, plano de validação e
ordem de implementação em [`docs/rate-limit-e-ddos.md`](docs/rate-limit-e-ddos.md).
