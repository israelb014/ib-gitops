import json
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer
from typing import Any

import pytest

import app

PAYLOAD: dict[str, Any] = {
    "status": "firing",
    "commonLabels": {"alertname": "TargetDown", "severity": "critical"},
    "alerts": [
        {
            "status": "firing",
            "labels": {"alertname": "TargetDown", "target": "ib-fix", "namespace": "ib-status-prod"},
            "annotations": {"summary": "ib-fix has been down for 5 minutes"},
        }
    ],
}


def test_format_firing_critical() -> None:
    title, body, prio, tags = app.format_message(PAYLOAD)
    assert title == "[FIRING] TargetDown"
    assert "ib-fix has been down" in body
    assert "target=ib-fix" in body
    assert prio == "urgent"
    assert tags == "rotating_light"


def test_format_resolved_and_multiple() -> None:
    p = dict(PAYLOAD, status="resolved", alerts=[PAYLOAD["alerts"][0]] * 2)
    title, _, prio, tags = app.format_message(p)
    assert title.startswith("[RESOLVED]")
    assert prio == "low"
    assert tags == "white_check_mark"
    p2 = dict(PAYLOAD, alerts=[PAYLOAD["alerts"][0]] * 3)
    assert app.format_message(p2)[0] == "[FIRING] TargetDown (3 firing)"


def test_format_empty_payload() -> None:
    title, body, prio, _ = app.format_message({})
    assert title == "[FIRING] alert"
    assert body == "(no alerts)"
    assert prio == "high"


@pytest.fixture
def server(monkeypatch: pytest.MonkeyPatch):
    sent: list[tuple[str, ...]] = []
    monkeypatch.setattr(app, "send", lambda *a, **k: sent.append(a) or 200)
    srv = ThreadingHTTPServer(("127.0.0.1", 0), app.Handler)
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()
    yield f"http://127.0.0.1:{srv.server_address[1]}", sent
    srv.shutdown()


def _post(url: str, data: bytes) -> tuple[int, str]:
    req = urllib.request.Request(url, data=data, method="POST")
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()


def test_http_endpoints(server, monkeypatch: pytest.MonkeyPatch) -> None:
    base, sent = server
    with urllib.request.urlopen(base + "/healthz") as r:
        assert r.read() == b"ok\n"
    assert _post(base + "/alert", json.dumps(PAYLOAD).encode()) == (200, "sent\n")
    assert sent[0][1] == "[FIRING] TargetDown"
    assert _post(base + "/alert", b"{not json")[0] == 400
    assert _post(base + "/nope", b"{}")[0] == 404
    monkeypatch.setattr(app.Handler, "dry_run", True)
    assert _post(base + "/alert", json.dumps(PAYLOAD).encode()) == (200, "dry-run\n")
    assert len(sent) == 1
    with pytest.raises(urllib.error.HTTPError):
        urllib.request.urlopen(base + "/missing")


def test_delivery_failure_returns_502(server, monkeypatch: pytest.MonkeyPatch) -> None:
    base, _ = server

    def boom(*a: Any, **k: Any) -> int:
        raise OSError("down")

    monkeypatch.setattr(app, "send", boom)
    assert _post(base + "/alert", json.dumps(PAYLOAD).encode())[0] == 502


def test_send_posts_headers(monkeypatch: pytest.MonkeyPatch) -> None:
    captured = {}

    class Resp:
        status = 200

        def __enter__(self):
            return self

        def __exit__(self, *a):
            return False

    def fake_urlopen(req, timeout):
        captured["req"] = req
        return Resp()

    monkeypatch.setattr(app.urllib.request, "urlopen", fake_urlopen)
    assert app.send("https://ntfy.example/t", "T", "B", "high", "warning") == 200
    assert captured["req"].get_header("Title") == "T"
    assert captured["req"].data == b"B"
