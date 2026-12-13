# ADR 0004 — Exposição pela tailnet via socat (NodePort não basta)

**Status:** aceito · **Data:** 2026-12

## Contexto e problema

O `spring-router` expõe a app ping-lab em NodePort 30080. Da estação de
trabalho (peer da mesma tailnet Tailscale) o `curl` para o NodePort
simplesmente expirava — embora SSH funcionasse. Causa raiz: o modo
userspace/netstack do Tailscale neste aparelho só entrega tráfego para
**sockets reais** do node; NodePort (iptables/DNAT no caminho do k3s)
não é alcançável de peers.

## Decisão

Um forwarder socat como root no celular, com respawn em loop
(`/data/k3s/router-forward.sh`, hook de boot `61-router-forward`):

```text
socat TCP-LISTEN:30081,fork,reuseaddr TCP:127.0.0.1:30080
```

URL estável de qualquer dispositivo da tailnet:
`http://galaxy-a50:30081/ping`. A mesma técnica serve para túneis de
trabalho (`ssh -L` para NodePort 30082 da payment-api, para o registry
Zot `localhost:5000` no CI e para a API do k3s no deploy).

## Consequências

- A porta 30081 escuta também na LAN — aceitável em casa; **nunca**
  expor Zot/k3s/NodePort direto na internet.
- Apps standalone sem forwarder dedicado (payment-api hoje) só são
  acessíveis via túnel SSH ou localhost no aparelho — inclusive o
  load-test do GitHub precisa de uma `LOAD_TEST_URL` roteável (forwarder)
  para exercícios de carga da payment a partir do CI.
- O Prometheus no aparelho (rede host) alcança addons e apps pela
  combinação NodePort-localhost + forwarder 30081, sem abrir nada novo.
