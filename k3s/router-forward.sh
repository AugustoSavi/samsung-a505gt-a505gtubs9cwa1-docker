#!/system/bin/sh
# Forwarder: host port 30081 (reachable from the Tailscale network) ->
# k3s NodePort 30080 of spring-app-router on localhost.
#
# Why: Tailscale's userspace netstack on Android only delivers peer
# connections to real listening sockets. kube-proxy NodePort is iptables
# DNAT-only (no socket), so tailnet peers time out. socat provides the
# real socket; its outbound connection to 127.0.0.1:30080 goes through
# the normal OUTPUT path and reaches the pod.
#
# Installed on the phone at /data/k3s/router-forward.sh and started by
# ~/.termux/boot/61-router-forward. Requires: pkg install socat (Termux).
export PATH=/data/data/com.termux/files/usr/bin:/system/bin:/system/xbin:$PATH
while true; do
  socat TCP-LISTEN:30081,fork,reuseaddr TCP:127.0.0.1:30080
  sleep 2
done
