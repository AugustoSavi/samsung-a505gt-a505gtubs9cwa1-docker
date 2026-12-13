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
Alertmanager→Discord) e duas aplicações Spring Boot de demonstração —
tudo atrás de Tailscale, sem expor nada à internet.

```text
push/PR (GitHub Actions, por repo de app)
  → checkout app + pipeline + charts (+ repo de cenários k6, no load-test)
  → Tailscale (tag:ci) + SSH dedicado → Galaxy A50
  → túnel SSH p/ Zot (localhost:5000) e p/ API do k3s
  → pipeline: test (Maven/JDK21 em container) → build ARM64 (buildx/QEMU)
              → scan Trivy+SBOM (gate HIGH/CRITICAL bloqueante)
              → publish Zot (+ cosign keyless) → Helm (chart local ou OCI)
  → app exposta via spring-router (NodePort 30080) + socat 30081 na tailnet
  → Prometheus/Grafana/Alertmanager observam tudo; alertas vão p/ Discord
```

## Mapa dos repositórios

| Repo | Conteúdo |
| --- | --- |
| `home-server` (este) | Kernel/recovery, k3s, Zot, Termux:Boot, Pi-hole, monitoramento (Prometheus/Grafana/Alertmanager), forwarder socat, ADRs e drills |
| `spring-app-ping-lab` | App Spring de referência (`/ping`, `/whoami`, Actuator/Micrometer, OpenAPI versionado) |
| `spring-payment-api-lab` | Payment API + ledger append-only (MariaDB, Redis, saldo com idempotência) |
| `spring-charts-lab` | Charts Helm genéricos `spring-app`/`spring-router`, publicados como **OCI** no Zot |
| `spring-pipeline-lab` | Scripts `00`–`08`, workflows reutilizáveis (build/deploy/promote/hpa/load genérico), relatório de escala |
| `karate-payment-api-lab` | Testes Karate E2E contra o pod em execução (QA) |
| `ddl-dml-payment-api-lab` | DDL/DML do ledger + manifestos MariaDB/Redis |
| `k6-app-ping-lab` / `k6-payment-api-lab` | Cenários k6 por app (o workflow de carga do pipeline é cenário-agnóstico) |

## Evidências (resultados reais, não roadmap)

- **Carga/HPA**: experimento k6 versionado (`spring-pipeline-lab/examples/scale-report-2026-12-12.md`) — 2.054 requisições, 0 falhas, HPA 1→2 réplicas só na trilha ativa.
- **Alertas**: 11 regras no Prometheus (`monitoring/alerts.yml`) entregues ao Discord via Alertmanager + relay; validadas com alerta de teste real (ver `monitoring/README.md`). Inclui `BatteryTemperatureHigh` (>30,0 °C) e dashboard dedicado do celular (`/d/galaxy-a50-phone`: temperatura/carga/tensão/corrente/estado).
- **Drill de restore**: backup/​restore do MariaDB do ledger executado no cluster — contagens conferem, restore em 4 s (volume de teste pequeno; ver [`docs/drill-mariadb.md`](docs/drill-mariadb.md)).
- **Segurança**: gate Trivy bloqueante, SBOM CycloneDX, cosign keyless, NetworkPolicy/PDB nos charts, segredos fora do Git (inclusive o webhook do Discord, só no aparelho).
- **Testes**: suítes JUnit/Testcontainers + contrato OpenAPI anti-drift nas apps; Karate e k6 em repos de QA separados, rodando contra o pod vivo.

## Problemas reais enfrentados (e onde estão explicados)

Kernel sem SysV IPC, UID de app sem socket, NodePort inalcançável pela
tailnet, DNAT `multiport` ausente, cold start lento da JVM no A50, payload
genérico do Alertmanager rejeitado pelo Discord… Cada um virou um ADR curto
com contexto → decisão → consequências: [`docs/adr/`](docs/adr/).

## Limites honestos

É um homelab de um nó só, com ~850 MB de RAM livre em operação: nada de
cAdvisor, Loki/Tempo pesados ou múltiplas réplicas fora da trilha ativa.
As escolhas registram esses trade-offs explicitamente — são parte do
aprendizado, não vergonha.
