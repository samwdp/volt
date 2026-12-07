#!/usr/bin/env python3
"""Minimal ACP fixture (newline-delimited JSON). Twin of acp_agent.ps1."""
from __future__ import annotations

import json
import sys


def send(msg: dict) -> None:
    sys.stdout.write(json.dumps(msg, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def read_message() -> dict | None:
    while True:
        line = sys.stdin.readline()
        if not line:
            return None
        line = line.strip()
        if line.startswith("{"):
            return json.loads(line)


sys.stdout.write("fixture agent ready\n")
sys.stdout.flush()

while True:
    message = read_message()
    if message is None:
        break
    method = message.get("method")
    if method == "initialize":
        req_ver = int(message.get("params", {}).get("protocolVersion") or 1)
        if req_ver >= 2:
            send(
                {
                    "jsonrpc": "2.0",
                    "id": message["id"],
                    "result": {
                        "protocolVersion": 2,
                        "capabilities": {"session": {}},
                        "authMethods": [],
                        "info": {"name": "fixture", "title": "Fixture", "version": "2"},
                    },
                }
            )
        else:
            send(
                {
                    "jsonrpc": "2.0",
                    "id": message["id"],
                    "result": {
                        "protocolVersion": 1,
                        "agentCapabilities": {
                            "loadSession": True,
                            "sessionCapabilities": {"list": {}},
                        },
                        "authMethods": [],
                        "agentInfo": {"name": "fixture", "version": "1"},
                    },
                }
            )
    elif method == "session/list":
        cwd = message.get("params", {}).get("cwd")
        send(
            {
                "jsonrpc": "2.0",
                "id": message["id"],
                "result": {
                    "sessions": [
                        {
                            "sessionId": "root",
                            "title": "Current root",
                            "cwd": cwd,
                            "updatedAt": "2026-01-01T00:00:00Z",
                        },
                        {
                            "sessionId": "saved-1",
                            "title": "Saved Alpha",
                            "cwd": cwd,
                            "updatedAt": "2026-01-02T00:00:00Z",
                        },
                        {"sessionId": "saved-2", "title": "Saved Beta", "cwd": cwd},
                    ]
                },
            }
        )
    elif method == "session/new":
        send(
            {
                "jsonrpc": "2.0",
                "id": message["id"],
                "result": {"sessionId": "new-1"},
            }
        )
    elif method == "session/load":
        loaded = message.get("params", {}).get("sessionId")
        send(
            {
                "jsonrpc": "2.0",
                "method": "session/update",
                "params": {
                    "sessionId": loaded,
                    "update": {
                        "sessionUpdate": "agent_message_chunk",
                        "content": {"type": "text", "text": f"loaded {loaded}"},
                    },
                },
            }
        )
        send({"jsonrpc": "2.0", "id": message["id"], "result": {}})
    elif method == "session/resume":
        loaded = message.get("params", {}).get("sessionId")
        replay = message.get("params", {}).get("replayFrom") is not None
        if replay:
            send(
                {
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": loaded,
                        "update": {
                            "sessionUpdate": "agent_message_chunk",
                            "content": {"type": "text", "text": f"Loaded {loaded}"},
                        },
                    },
                }
            )
            send(
                {
                    "jsonrpc": "2.0",
                    "method": "session/update",
                    "params": {
                        "sessionId": loaded,
                        "update": {"sessionUpdate": "replay_complete"},
                    },
                }
            )
        send(
            {
                "jsonrpc": "2.0",
                "method": "session/update",
                "params": {
                    "sessionId": loaded,
                    "update": {"sessionUpdate": "state_update", "state": "idle"},
                },
            }
        )
        send({"jsonrpc": "2.0", "id": message["id"], "result": {}})
    elif method == "session/prompt":
        send(
            {
                "jsonrpc": "2.0",
                "method": "session/update",
                "params": {
                    "sessionId": message.get("params", {}).get("sessionId"),
                    "update": {
                        "sessionUpdate": "agent_message_chunk",
                        "content": {"type": "text", "text": "fixture reply"},
                    },
                },
            }
        )
        send(
            {
                "jsonrpc": "2.0",
                "method": "session/update",
                "params": {
                    "sessionId": message.get("params", {}).get("sessionId"),
                    "update": {
                        "sessionUpdate": "state_update",
                        "state": "idle",
                        "stopReason": "end_turn",
                    },
                },
            }
        )
        send(
            {
                "jsonrpc": "2.0",
                "id": message["id"],
                "result": {"stopReason": "end_turn"},
            }
        )
    elif method == "shutdown":
        send({"jsonrpc": "2.0", "id": message["id"], "result": None})
        break
    elif "id" in message:
        send(
            {
                "jsonrpc": "2.0",
                "id": message["id"],
                "error": {"code": -32601, "message": f"method not found: {method}"},
            }
        )
