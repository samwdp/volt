#!/usr/bin/env python3
"""Minimal DAP fixture (Content-Length framing). Twin of dap_adapter.ps1."""
from __future__ import annotations

import json
import sys


def send(msg: dict) -> None:
    body = json.dumps(msg, separators=(",", ":")).encode("utf-8")
    sys.stdout.buffer.write(f"Content-Length: {len(body)}\r\n\r\n".encode("ascii"))
    sys.stdout.buffer.write(body)
    sys.stdout.buffer.flush()


def read_message() -> dict | None:
    headers = b""
    while b"\r\n\r\n" not in headers:
        chunk = sys.stdin.buffer.read(1)
        if not chunk:
            return None
        headers += chunk
    length = 0
    for line in headers.decode("ascii", errors="replace").split("\r\n"):
        if line.lower().startswith("content-length:"):
            length = int(line.split(":", 1)[1].strip())
    body = sys.stdin.buffer.read(length)
    if len(body) < length:
        return None
    return json.loads(body.decode("utf-8"))


seq = 0


def event(event_name: str, body: dict | None = None) -> None:
    global seq
    seq += 1
    msg = {"seq": seq, "type": "event", "event": event_name}
    if body is not None:
        msg["body"] = body
    send(msg)


def respond(req: dict, body: dict | None = None, success: bool = True) -> None:
    global seq
    seq += 1
    msg = {
        "seq": seq,
        "type": "response",
        "request_seq": req.get("seq"),
        "success": success,
        "command": req.get("command"),
    }
    if body is not None:
        msg["body"] = body
    send(msg)


while True:
    message = read_message()
    if message is None:
        break
    if message.get("type") != "request":
        continue
    command = message.get("command")
    if command == "initialize":
        respond(
            message,
            {
                "supportsConfigurationDoneRequest": True,
                "supportsSetVariable": True,
            },
        )
        event("initialized")
    elif command == "launch":
        respond(message)
        event("stopped", {"reason": "entry", "threadId": 1})
    elif command == "setBreakpoints":
        source = message.get("arguments", {}).get("source", {})
        bps = message.get("arguments", {}).get("breakpoints", [])
        respond(
            message,
            {
                "breakpoints": [
                    {"verified": True, "line": bp.get("line", 1), "source": source}
                    for bp in bps
                ]
            },
        )
    elif command == "configurationDone":
        respond(message)
    elif command == "threads":
        respond(message, {"threads": [{"id": 1, "name": "main"}]})
    elif command == "stackTrace":
        respond(
            message,
            {
                "stackFrames": [
                    {
                        "id": 1,
                        "name": "main",
                        "line": 1,
                        "column": 1,
                        "source": {"path": "fixture.py"},
                    }
                ],
                "totalFrames": 1,
            },
        )
    elif command == "scopes":
        respond(message, {"scopes": [{"name": "Locals", "variablesReference": 1, "expensive": False}]})
    elif command == "variables":
        respond(
            message,
            {"variables": [{"name": "x", "value": "1", "type": "int", "variablesReference": 0}]},
        )
    elif command in ("continue", "next", "stepIn", "stepOut"):
        respond(message, {"allThreadsContinued": True})
    elif command == "disconnect":
        respond(message)
        break
    else:
        respond(message)
