# ADR 0001 — Smartphone Android como nó do homelab (kernel custom + k3s nativo)

**Status:** aceito · **Data:** 2026-12

## Contexto e problema

O hardware disponível era um Galaxy A50 (Android 11, kernel 4.14) com o
kernel de fábrica. O Docker oficial exige recursos (`overlay2`, cgroups,
namespaces de rede, bridge/NAT) que esse kernel não tinha completos, e não
existe k3s suportado “dentro” do Android via Termux sem root.

## Decisão

- Compilar um kernel para o `SM-A505GT` (base CWA1) habilitando o mínimo
  necessário (`OVERLAY_FS`, `CGROUP_DEVICE`, `VETH`, `BRIDGE`,
  `NETFILTER`, `IP_NF_MASQUERADE`…) e empacot-lo numa recovery Magisk
  preservando o ramdisk — procedimento reproduzível neste repo
  (`README.md` raiz, `patches/a505gt-cwa1-docker/`).
- Rodar o **k3s como binário nativo root**, fora do Docker do Termux
  (containerd próprio do k3s, SQLite, boot manual via
  `/data/k3s/run-k3s.sh` + `~/.termux/boot/60-k3s`) — sem systemd.

## Consequências

- Ganhamos um cluster Kubernetes real (HPA, PDB, NetworkPolicy funcionam)
  num aparelho de ~3,5 GB de RAM — ótimo laboratório de restrições reais.
- Viragam constraints permanentes: nada de `hostPort` (DNAT `multiport`
  ausente), `--performance-schema`/footprints enxutos, probes generosos
  para cold start, e o containerd do Docker do celular **não** pode ser
  morto (o k3s enxerga o containerd dele como “segundo” — sintoma normal).
- Acesso só com `su` (o usuário Termux não lê `/data/k3s`); sintaxe do CLI
  é `k3s kubectl <verbo> -n <ns>`.
