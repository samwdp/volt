#!/usr/bin/env python3
"""Minimal LSP fixture (stdio Content-Length framing). Twin of lsp_server.ps1."""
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


did_open = 0
while True:
    message = read_message()
    if message is None:
        break
    method = message.get("method")
    if method is None:
        continue
    if method == "initialize":
        send(
            {
                "jsonrpc": "2.0",
                "id": message["id"],
                "result": {
                    "capabilities": {
                        "completionProvider": {"triggerCharacters": ["."]},
                        "documentFormattingProvider": True,
                        "documentRangeFormattingProvider": True,
                    }
                },
            }
        )
        send(
            {
                "jsonrpc": "2.0",
                "id": 1,
                "method": "workspace/configuration",
                "params": {"items": [{"section": "fixture"}]},
            }
        )
        sys.stderr.write("fixture stderr line\n")
        sys.stderr.flush()
        send(
            {
                "jsonrpc": "2.0",
                "method": "window/logMessage",
                "params": {"type": 3, "message": "fixture log message"},
            }
        )
    elif method == "textDocument/didOpen":
        did_open += 1
        uri = message["params"]["textDocument"]["uri"]
        send(
            {
                "jsonrpc": "2.0",
                "method": "textDocument/publishDiagnostics",
                "params": {
                    "uri": uri,
                    "diagnostics": [
                        {
                            "range": {
                                "start": {"line": 0, "character": 0},
                                "end": {"line": 0, "character": 3},
                            },
                            "severity": 2,
                            "message": "fixture diagnostic",
                        }
                    ],
                },
            }
        )
        if did_open == 1:
            for payload in (
                {
                    "token": "fixture/index",
                    "value": {
                        "kind": "begin",
                        "title": "Indexing",
                        "message": "Scanning workspace",
                        "percentage": 12,
                    },
                },
                {
                    "token": "fixture/roots",
                    "value": {"kind": "begin", "title": "Roots Scanned", "percentage": 40},
                },
                {
                    "token": "fixture/index",
                    "value": {
                        "kind": "report",
                        "message": "Building symbol graph",
                        "percentage": 58,
                    },
                },
                {
                    "token": "fixture/index",
                    "value": {"kind": "end", "message": "Indexed workspace"},
                },
                {"token": "fixture/roots", "value": {"kind": "end"}},
            ):
                send({"jsonrpc": "2.0", "method": "$/progress", "params": payload})
    elif method == "textDocument/completion":
        send(
            {
                "jsonrpc": "2.0",
                "id": message["id"],
                "result": {
                    "isIncomplete": False,
                    "items": [
                        {"label": "print", "insertText": "print"},
                        {"label": "sprint", "insertText": "sprint"},
                        {"label": "println", "insertText": "println"},
                    ],
                },
            }
        )
    elif method == "textDocument/definition":
        send(
            {
                "jsonrpc": "2.0",
                "id": message["id"],
                "result": {
                    "uri": message["params"]["textDocument"]["uri"],
                    "range": {
                        "start": {"line": 2, "character": 1},
                        "end": {"line": 2, "character": 1},
                    },
                },
            }
        )
    elif method == "textDocument/hover":
        send(
            {
                "jsonrpc": "2.0",
                "id": message["id"],
                "result": {"contents": {"kind": "markdown", "value": "fixture hover"}},
            }
        )
    elif method in ("textDocument/formatting", "textDocument/rangeFormatting"):
        send({"jsonrpc": "2.0", "id": message["id"], "result": []})
    elif method == "shutdown":
        send({"jsonrpc": "2.0", "id": message["id"], "result": None})
    elif method == "exit":
        break
    else:
        if "id" in message:
            send(
                {
                    "jsonrpc": "2.0",
                    "id": message["id"],
                    "error": {"code": -32601, "message": f"method not found: {method}"},
                }
            )
