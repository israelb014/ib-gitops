"""Alertmanager -> ntfy bridge.

Alertmanager's webhook sends a JSON document; ntfy expects a plain-text body with
optional Title/Priority/Tags headers. This tiny stdlib-only server translates one
into the other. No third-party dependencies, so the image stays minimal.
"""

from __future__ import annotations

import json
import logging
import os
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any

log = logging.getLogger("ntfy-bridge")

PRIORITY = {"critical": "urgent", "warning": "high", "info": "default"}
MAX_BODY = 1024 * 1024


def format_message(payload: dict[str, Any]) -> tuple[str, str, str, str]:
    """Return (title, body, priority, tags) for an Alertmanager webhook payload."""
    status = str(payload.get("status", "firing"))
    alerts = payload.get("alerts") or []
    common = payload.get("commonLabels") or {}
    name = common.get("alertname") or (alerts[0].get("labels", {}).get("alertname") if alerts else "alert")
    severity = str(common.get("severity", "warning"))
    firing = sum(1 for a in alerts if a.get("status") == "firing")
    title = f"[{status.upper()}] {name}" + (f" ({firing} firing)" if firing > 1 else "")
    lines = []
    for a in alerts:
        labels = a.get("labels", {})
        ann = a.get("annotations", {})
        where = ", ".join(f"{k}={labels[k]}" for k in ("namespace", "target", "pod") if k in labels)
        text = ann.get("summary") or ann.get("description") or labels.get("alertname", "")
        lines.append(f"- {a.get('status', status)}: {text}" + (f" [{where}]" if where else ""))
    body = "\n".join(lines) or "(no alerts)"
    priority = "low" if status == "resolved" else PRIORITY.get(severity, "default")
    tags = "white_check_mark" if status == "resolved" else ("rotating_light" if severity == "critical" else "warning")
    return title, body, priority, tags


def send(url: str, title: str, body: str, priority: str, tags: str, timeout: float = 10) -> int:
    req = urllib.request.Request(  # noqa: S310 - URL comes from trusted config
        url,
        data=body.encode("utf-8"),
        method="POST",
        headers={"Title": title, "Priority": priority, "Tags": tags},
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:  # noqa: S310
        return int(resp.status)


class Handler(BaseHTTPRequestHandler):
    server_version = "ntfy-bridge"
    ntfy_url = os.environ.get("NTFY_URL", "https://ntfy.sh/ib-gitops-alerts-x9q4")
    dry_run = os.environ.get("DRY_RUN", "false").lower() == "true"

    def log_message(self, fmt: str, *args: Any) -> None:  # route access logs to logging
        log.debug(fmt, *args)

    def _reply(self, code: int, text: str) -> None:
        data = text.encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:
        if self.path == "/healthz":
            self._reply(200, "ok\n")
        else:
            self._reply(404, "not found\n")

    def do_POST(self) -> None:
        if self.path != "/alert":
            self._reply(404, "not found\n")
            return
        length = int(self.headers.get("Content-Length", "0"))
        if length <= 0 or length > MAX_BODY:
            self._reply(400, "bad length\n")
            return
        try:
            payload = json.loads(self.rfile.read(length))
        except json.JSONDecodeError:
            self._reply(400, "invalid json\n")
            return
        title, body, priority, tags = format_message(payload)
        log.info("alert received title=%r alerts=%d", title, len(payload.get("alerts") or []))
        if self.dry_run:
            log.info("DRY_RUN: would send to %s: %s | %s", self.ntfy_url, title, body.replace("\n", " "))
            self._reply(200, "dry-run\n")
            return
        try:
            status = send(self.ntfy_url, title, body, priority, tags)
        except OSError as exc:
            log.error("ntfy delivery failed: %s", exc)
            self._reply(502, "delivery failed\n")
            return
        log.info("delivered to ntfy status=%d", status)
        self._reply(200, "sent\n")


def main() -> None:  # pragma: no cover
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s %(message)s")
    port = int(os.environ.get("PORT", "8080"))
    log.info("listening on :%d dry_run=%s url=%s", port, Handler.dry_run, Handler.ntfy_url)
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()  # noqa: S104


if __name__ == "__main__":  # pragma: no cover
    main()
