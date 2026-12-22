import base64
import json
import struct
import subprocess
import threading
import urllib.error
import urllib.request

import pytest

import ink_server as srv

PNG = b"\x89PNG\r\n\x1a\n" + struct.pack(">I4sII", 13, b"IHDR", 640, 480) + b"rest"
NOTE = {"text": "x = 6", "box": [1, 2, 3, 4]}


@pytest.fixture
def server():
    calls = []

    def ai(png, width, height):
        calls.append((png, width, height))
        return [NOTE]

    httpd = srv.make_server("127.0.0.1", 0, "good-code", ai)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    httpd.calls = calls
    yield httpd
    httpd.shutdown()
    httpd.server_close()


def call(httpd, path, body=None, code="good-code"):
    data = None if body is None else (body if isinstance(body, bytes) else json.dumps(body).encode())
    req = urllib.request.Request(
        f"http://127.0.0.1:{httpd.server_address[1]}{path}", data=data,
        headers={"Authorization": f"Bearer {code}"})
    try:
        with urllib.request.urlopen(req, timeout=5) as r:
            return r.status, json.load(r)
    except urllib.error.HTTPError as e:
        return e.code, json.load(e)


def picture(raw=PNG):
    return {"image": base64.b64encode(raw).decode()}


def test_ask_returns_notes_and_measures_the_picture(server):
    assert call(server, "/ask", picture()) == (200, {"notes": [NOTE]})
    assert server.calls == [(PNG, 640, 480)]


def test_health(server):
    assert call(server, "/health") == (200, {"ok": True})


@pytest.mark.parametrize("path,body", [("/health", None), ("/ask", picture())])
def test_wrong_code_is_refused_and_does_not_reach_the_ai(server, path, body):
    assert call(server, path, body, code="bad")[0] == 401
    assert server.calls == []


@pytest.mark.parametrize("body", [b"not json", b"[]", {}, {"image": "***"}, {"image": 5}, picture(b"GIF89a")])
def test_bad_input_is_refused(server, body):
    assert call(server, "/ask", body)[0] == 400
    assert server.calls == []


def test_large_request_is_refused(server, monkeypatch):
    monkeypatch.setattr(srv, "MAX_BODY", 10)
    assert call(server, "/ask", picture())[0] == 413


def test_ai_failure_gives_a_readable_error(server):
    def broken(*_):
        raise srv.AIError("Sign in first")
    server.ai = broken
    assert call(server, "/ask", picture()) == (502, {"error": "Sign in first"})


def fake_run(monkeypatch, result, returncode=0):
    seen = {}

    def run(cmd, **kw):
        seen.update(cmd=cmd, **kw)
        return subprocess.CompletedProcess(cmd, returncode, json.dumps(result) + "\n", "")
    monkeypatch.setattr(srv.subprocess, "run", run)
    monkeypatch.setattr(srv.shutil, "which", lambda _: "claude")
    return seen


def test_claude_code_gets_picture_but_no_tools_or_api_key(monkeypatch):
    monkeypatch.setenv("ANTHROPIC_API_KEY", "secret")
    seen = fake_run(monkeypatch, {"type": "result", "is_error": False, "structured_output": {"notes": [NOTE]}})
    assert srv.ask_claude_code(PNG, 640, 480) == [NOTE]
    cmd = seen["cmd"]
    assert cmd[cmd.index("--tools") + 1] == ""
    assert "--strict-mcp-config" in cmd and "--safe-mode" in cmd
    assert "ANTHROPIC_API_KEY" not in seen["env"]
    content = json.loads(seen["input"])["message"]["content"]
    assert base64.b64decode(content[0]["source"]["data"]) == PNG
    assert "640" in content[1]["text"] and "480" in content[1]["text"]


@pytest.mark.parametrize("result", [
    {"type": "result", "is_error": True, "result": "Failed to authenticate"},
    {"type": "result", "is_error": False, "result": "no notes here"},
    {"type": "result", "is_error": False, "structured_output": {"notes": [{"text": "a", "box": [1, 2]}]}},
    {"type": "system"},
])
def test_claude_code_failures_raise(monkeypatch, result):
    fake_run(monkeypatch, result)
    with pytest.raises(srv.AIError):
        srv.ask_claude_code(PNG, 640, 480)


def test_claude_code_timeout(monkeypatch):
    fake_run(monkeypatch, {})
    def slow(cmd, **kw):
        raise subprocess.TimeoutExpired(cmd, 1)
    monkeypatch.setattr(srv.subprocess, "run", slow)
    with pytest.raises(srv.AIError):
        srv.ask_claude_code(PNG, 640, 480)


def test_pairing_code_is_kept(tmp_path):
    path = tmp_path / "sub" / "code.txt"
    first = srv.load_code(path)
    assert len(first) >= 12
    assert srv.load_code(path) == first
