# ADR 0005 — Repos independentes por responsabilidade + pipeline reutilizável

**Status:** aceito · **Data:** 2026-12

## Contexto e problema

O homelab começou como um monorepo (`blue-green-deployment-simulation/`).
Problemas: app, charts e pipeline evoluíam em ritmos diferentes; QA não
podia mexer em testes Karate/k6 sem tocar no repo da aplicação; e o
workflow de carga conhecia o cenário (`k6-ping.js`) dentro do pipeline.

## Decisão

Separar por responsabilidade, cada repo autocontido (integração só via
workflow/vars):

| Repo | Responsabilidade |
| --- | --- |
| `spring-app-ping-lab`, `spring-payment-api-lab` | Aplicações (callers **finos** de workflow) |
| `spring-charts-lab` | Charts Helm genéricos, publicados como **OCI** no Zot (`oci://localhost:5000/charts`, plain-HTTP) |
| `spring-pipeline-lab` | Scripts `00`–`08` + workflows **reutilizáveis** (build/deploy/promote/hpa/load) |
| `karate-payment-api-lab`, `k6-*-lab` | Testes E2E/carga contra o pod vivo (QA) |
| `ddl-dml-payment-api-lab` | DDL/DML + infra de dados (MariaDB/Redis) |

O workflow de carga é cenário-agnóstico: o caller passa `k6_repo` +
`k6_script` (+ `k6_env` opcional) e o pipeline executa o script externo
com snapshots + relatório. Build publica imagem com tag imutável (SHA),
scan Trivy é gate bloqueante (HIGH/CRITICAL) e a publicação pode assinar
com **cosign keyless** — imagem reprovada não é publicada nem implantada.
Contratos entre repos (vars/secrets do GitHub, envs do runner) estão no
AGENTS.md §4; segredos nunca são versionados nem logados
(`persist-credentials: false`, known_hosts fixado, kubeconfig temporário
apagado ao fim).

## Consequências

- (+) QA evolui testes/cenários sem PR no repo da app; pipeline reutilizável
  por qualquer app nova; charts versionados como OCI, consumíveis por digest.
- (+) O mesmo workflow de carga roda ping e payment só trocando repo/cenário.
- (−) Mais repos para permissão/segredos (`REPO_TOKEN` precisa ler pipeline,
  charts e repos k6 privados); disciplina de contrato entre os lados
  (ex.: env novo no chart **e** nos values da app).
- (−) Testes da payment mantêm um espelho do DDL aplicado via JDBC no
  Testcontainers (o CI clona só a app; o DDL canônico é o do ddl-dml).
