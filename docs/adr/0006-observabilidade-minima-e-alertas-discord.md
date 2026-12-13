# ADR 0006 — Observabilidade mínima viável no A50 + alertas no Discord

**Status:** aceito · **Data:** 2026-12

## Contexto e problema

Precisávamos responder “o que está rodando no celular, no Docker e no
k3s — e me avise quando quebrar” sem derrubar o aparelho de 3,5 GB.
Tentativas ingênuas falharam: `hostPort` no node-exporter (DNAT
`multiport` ausente no kernel), coletores default do node-exporter
(`filesystem`/`diskstats`/`processes` travavam o scrape varrendo o
Android) e cAdvisor pesado demais para o nó.

## Decisão

- **Coleta enxuta**: Prometheus+Grafana em Docker com rede host no
  próprio celular; exporter do Termux (9101) expondo sensores/bateria e
  já `docker_*`/`host_*`; addons `kube-state-metrics` (30091) e
  `node-exporter` (30092) com coletores mínimos, sem `hostPort`.
  Dashboards versionados em `monitoring/grafana/` (k3s e serviços/Docker).
- **Alertas**: 10 regras (`monitoring/alerts.yml`) → Alertmanager (9093)
  → **relay local** (`monitoring/discord-relay/app.py`, porta 19094;
  9094 estava ocupada no netns do host) → Discord.
  Dois problemas reais no caminho: o payload genérico do webhook do
  Alertmanager é rejeitado pelo Discord (`400 Cannot send an empty
  message` — faltam `content`/`embeds`) e o User-Agent default do
  `urllib` é bloqueado na borda (`403`, erro 1010). O relay traduz
  alerta→embed e se identifica com UA próprio.
- O webhook do Discord é **segredo**: arquivo só no aparelho
  (`~/monitoring/secrets/`, fora do Git), montado read-only no relay;
  instalação via `install-discord-secret.sh` (prompt interativo).

## Consequências

- Uso de CPU/memória **por pod** continua fora (exigiria cAdvisor);
  estado/requests vêm do kube-state-metrics, uso do nó do node-exporter
  e o da app do Actuator/Micrometer.
- Quando o Termux morre (sshd + exporter caem juntos), Docker/k3s seguem
  de pé, mas sensores/Docker/host somem das métricas — a própria alerta
  `PhoneExporterDown` documenta a recuperação em 2 comandos.
- Alertar por disco usa `host_filesystem_usage_percent` do exporter do
  Termux (fs do Android), não do node-exporter (coletor desabilitado).

## Atualização (2026-12-13)

Uma 11ª regra foi adicionada no mesmo dia: `BatteryTemperatureHigh`
(`android_battery_temperature_celsius > 30`, `for: 2m`), com dashboard
próprio do aparelho (`galaxy-a50-phone`) mostrando temperatura, carga,
tensão/corrente e estado da bateria.
