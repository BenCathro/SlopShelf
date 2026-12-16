#!/usr/bin/env python3
import json
import os
import sys

payload = json.loads(os.environ.get("SLOP_INPUT_JSON", "{}"))
files = payload.get("files", [])
text = payload.get("text") or os.environ.get("SLOP_FIELD_INPUT_TEXT", "")

if files:
    parts = []
    for i, path in enumerate(files, 1):
        print(f"SLOP_PROGRESS {i / len(files):.2f} Reading {os.path.basename(path)}…", flush=True)
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            parts.append(f.read())
    text = "\n".join(parts)

words = len(text.split())
lines = len(text.splitlines()) if text else 0
chars = len(text)
print(f"Words: {words:,}  |  Lines: {lines:,}  |  Chars: {chars:,}")
