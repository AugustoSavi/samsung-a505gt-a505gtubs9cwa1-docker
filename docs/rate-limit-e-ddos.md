# Rate limit e proteção anti-DDoS — desenho para o homelab A50

**Status:** proposta (ainda não implementado) · **Contexto:** exposição atual
é só tailnet/LAN, sem nada publicado na internet.

## Ponto de partida: qual é a superfície hoje?

| Porta/serviço | De onde alcança | Observação |
| --- | --- | --- |
| `30081` (socat → router 30080) | tailnet **e LAN** (bind em todas as interfaces) | único caminho externo da ping-lab |
| `30082` (NodePort payment) | só localhost no aparelho (NodePort não atravessa a tailnet — ADR 0004) | Prometheus sonda local |
| `5000` (Zot), `9090` (Prometheus), `3000` (Grafana), `9093/19094` | interfaces do aparelho | registry jamais deve vazar (AGENTS.md §8) |
| `8022` (SSH Termux) | tailnet/LAN | chave dedicada; força bruta só faz sentido com senha habilitada |

Conclusão: hoje o “DDoS de vários IPs” realista é **dispositivo comprometido
da LAN/tailnet, vizinho no Wi-Fi, ou abuso acidental (script/k6 descontrolado)**.
Se um dia houver exposição pública, a ameaça muda de natureza — ver Fase 3.

## Princípio central

Rate limit por IP (token bucket) **não segura** um ataque distribuído: com
mil IPs cada um abaixo do limite, o agregado derruba o serviço. A defesa
correta é em camadas:

1. **Por IP** — cada origem tem sua cota (para abuso de um cliente só).
2. **Global** — teto agregado de requisições/concorrência (para N IPs).
3. **Degradação graciosa** — timeouts, filas curtas e teto de réplicas (HPA
   max 2) fazem o serviço *piorar*, não *cair em cascata*.
4. **A montante** — DDoS volumétrico (L3/L4) só se mitiga fora do aparelho
   (borda do provedor/CDN); nenhum script no A50 resolve link saturado.

## Fase 0 — Fechar a exposição (barato, fazer primeiro)

- `socat` da 30081 escutar **só no IP da tailnet** (`100.94.196.72`), não na
  LAN inteira — um parâmetro a menos de superfície sem perder nada.
- Zot/Prometheus/Grafana com bind no IP da tailnet ou `127.0.0.1` +
  túnel SSH para acesso administrativo.
- Tailscale ACLs: só dispositivos nomeados alcançam o node; tag `ci` sem
  acesso interativo amplo. SSH do Termux com `PasswordAuthentication no`
  (sem senha, força bruta não tem o que adivinhar).

## Fase 1 — Proxy de borda com rate limit (o “montar o rate limit”)

Substituir o `socat` cru por um proxy leve na frente do router — `nginx`
do Termux ou container `nginx:alpine` com rede host (cabe no A50, ~10–20 MB):

```text
cliente ──► nginx :30081 ──► 127.0.0.1:30080 (spring-router)
                  └─► (futuro) nginx :30082 ──► payment NodePort local
```

Configuração mínima (conceito):

```nginx
# Cotas: 1) por IP  2) GLOBAL (chave constante = um bucket só p/ todos)
map $remote_addr $global_key { default "all"; }
limit_req_zone $binary_remote_addr zone=per_ip:10m  rate=20r/s;
limit_req_zone $global_key       zone=global:10m   rate=200r/s;
limit_conn_zone $binary_remote_addr zone=per_conn:10m;

server {
    listen 30081;
    client_max_body_size 16k;            # /ping e ledger sao payloads pequenos
    client_body_timeout 5s;              # slowloris
    location / {
        limit_req zone=per_ip burst=40 nodelay;
        limit_req zone=global burst=100 nodelay;
        limit_conn per_conn 20;
        proxy_pass http://127.0.0.1:30080;
        proxy_set_header X-Forwarded-For $remote_addr;  # sobrescreve o do cliente
    }
    location ~* ^/(ledger|pagamentos) {  # escrita: cota bem menor que leitura
        limit_req zone=per_ip burst=10 nodelay;
        limit_req zone=global burst=50 nodelay;
        proxy_pass http://127.0.0.1:30080;
    }
}
```

- Estouro → **429** com `Retry-After` (o nginx faz isso; corpo customizável).
- O proxy é quem define o IP confiável: adiante, a app só aceita
  `X-Forwarded-For` vindo do localhost — header forjado por cliente é
  descartado na borda (senão o atacante troca de “IP” a cada request).
- Logs do nginx (IP, status, upstream time) viram métrica: taxa de 429 por
  minuto no Grafana + alerta novo, sem precisar de coletor novo.

## Fase 2 — Rate limit dentro da app (defesa em profundidade)

- Spring: filtro com Bucket4j (ou `RateLimiter` próprio) **por endpoint**:
  `/ping` folgado, escrita do ledger estrita, `/actuator/**` só de
  localhost (rede interna do pod já limita, mas o cinto é extra).
- Bucket **global de concorrência** (semáforo) além do por-IP — é o que
  protege contra N IPs “comportados” somando mais que a JVM aguenta.
- Contador Micrometer `ratelimit.rejected{endpoint}` → visível no Grafana
  e alertável; testes de filtro cobrindo spoof de `X-Forwarded-For`.

## Fase 3 — Se um dia for público (não é o caso hoje)

- **Cloudflare Tunnel** (ou túnel equivalente): zero porta aberta, DDoS e
  WAF/rate-limit de borda na rede deles, absorção volumétrica real. É a
  única resposta séria a L3/L4 distribuído para um appliance home.
- **Não** usar Tailscale Funnel para isto: publica o serviço sem as
  camadas acima e expõe o node a varredura contínua da internet.
- Alternativa no cluster: Ingress Traefik com middleware `rateLimit`
  (`sourceCriterion.ipStrategy`, burst/average) — só faz sentido com a
  exposição já resolvida; no A50 o Traefik é RAM demais para o ganho atual.

## O que NetworkPolicy/HPA fazem (e não fazem)

- `NetworkPolicy` (já nos charts): quem pode falar com quem (L3/L4) — não
  limita taxa.
- HPA (max 2): teto de custo/escala — protege o nó de escalar sem fim, mas
  sozinho não distingue cliente bom de ruim.
- `ResourceQuota`/`LimitRange` por namespace: impede um pod barulhento de
  consumir o nó inteiro — complemento, não substitui proxy/filtro.

## Deteção (já temos as peças)

Sonda blackbox+SLO (`/d/galaxy-a50-slo`) percebe queda de disponibilidade;
faltam: painel/alerta de **429/min e requisições por IP** (log do proxy da
Fase 1) e alerta de CPU do nó sustentada. Com isso, “estão me atacando” vira
um número no Grafana, não um palpite.

## Plano de validação quando implementar

1. k6 da ping-lab a partir de **dois dispositivos** da tailnet: um estoura a
   cota por-IP e recebe 429s; o outro segue atendido (exceto o teto global).
2. Aumentar VUs até o teto global: ambos degradam com 429 — nunca 5xx em
   cascata nem pod morrendo.
3. Tentar `X-Forwarded-For` forjado: nenhuma diferença (IP real prevalece).
4. Conferir no Grafana: 429/min sobe, SLO de `/ping` mostra o impacto,
   alerta dispara no Discord.

## Ordem sugerida de implementação

1. Fase 0 (binds + ACL + SSH sem senha) — minutos, sem código novo.
2. Fase 1 (nginx na frente do socat 30081, depois 30082) — o MVP que
   realmente “monta o rate limit”.
3. Fase 2 (Bucket4j nas apps quando virarem charts novos) — defesa extra.
4. Fase 3 só se/quando houver requisito de exposição pública.
