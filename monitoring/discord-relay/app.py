#!/usr/bin/env python3
"""Tiny Alertmanager -> Discord relay (stdlib only, no dependencies).

Alertmanager's generic webhook payload has no Discord "content"/"embeds"
fields, so Discord rejects it with 400 "Cannot send an empty message".
This relay translates each alert into a Discord embed and POSTs it to the
webhook URL read from WEBHOOK_FILE (a secret file mounted read-only; the
URL is never logged or returned).
"""
import json
import os
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(os.environ.get("PORT", "19094"))
WEBHOOK_FILE = os.environ.get("WEBHOOK_FILE", "/run/secrets/discord-webhook-url")

COLORS = {"critical": 15158332, "warning": 16776960, "info": 3447003}


def webhook_url() -> str:
    with open(WEBHOOK_FILE, encoding="utf-8") as fh:
        return fh.read().strip()


def alert_embed(alert: dict) -> dict:
    labels = alert.get("labels", {}) or {}
    annotations = alert.get("annotations", {}) or {}
    severity = labels.get("severity", "")
    title = annotations.get("summary") or labels.get("alertname") or "Alert"
    description = annotations.get("description") or ""
    status = (alert.get("status") or "").lower()
    if status == "resolved":
        title = "[resolved] " + title
    embed = {
        "title": title[:256],
        "color": COLORS.get(severity, 3447003),
        "fields": [
            {"name": "alertname", "value": str(labels.get("alertname", "-"))[:80], "inline": True},
            {"name": "severity", "value": str(severity or "-")[:40], "inline": True},
            {"name": "status", "value": str(status or "-")[:40], "inline": True},
        ],
        "footer": {"text": "homelab Galaxy A50"},
        "timestamp": datetime.now(timezone.utc).isoformat(),
    }
    if description:
        embed["description"] = description[:3500]
    return embed


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):  # keep logs free of URLs/credentials
        sys.stderr.write("%s - %s\n" % (self.address_string(), fmt % args))

    def _send(self, code: int, body: bytes = b"ok") -> None:
        self.send_response(code)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:
        if self.path in ("/-/healthy", "/healthz"):
            self._send(200)
        else:
            self._send(404, b"not found")

    def do_POST(self) -> None:
        if self.path != "/notify":
            self._send(404, b"not found")
            return
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b"{}"
        try:
            payload = json.loads(raw.decode("utf-8") or "{}")
        except Exception as exc:  # noqa: BLE001 - surface as 400 to Alertmanager
            self._send(400, f"invalid json: {exc}".encode())
            return
        alerts = payload.get("alerts") or []
        if not alerts:
            self._send(200, b"no alerts")
            return
        message = {
            "username": "Alertmanager A50",
            "embeds": [alert_embed(a) for a in alerts[:10]],
        }
        req = urllib.request.Request(
            webhook_url(),
            data=json.dumps(message).encode("utf-8"),
            # Discord's edge rejects the default Python-urllib UA (403/1010).
            headers={
                "Content-Type": "application/json",
                "User-Agent": "homelab-galaxy-a50-alertmanager-relay/1.0",
            },
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=10) as resp:  # noqa: S310 - fixed webhook host from secret file
                resp.read()
            self._send(200, b"delivered")
        except urllib.error.HTTPError as exc:
            detail = exc.read()[:300].decode("utf-8", "replace")
            sys.stderr.write(f"discord relay: HTTP {exc.code}: {detail}\n")
            self._send(502, f"discord HTTP {exc.code}".encode())
        except Exception as exc:  # noqa: BLE001
            sys.stderr.write(f"discord relay: {exc}\n")
            self._send(502, b"relay error")


if __name__ == "__main__":
    print(f"discord-relay listening on :{PORT} (webhook file: {WEBHOOK_FILE})", flush=True)
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
