#!/usr/bin/env bash
# Guardrail PreToolUse(Bash): bloqueia operações git proibidas pelo CLAUDE.md da raiz.
exec python3 "$(cd "$(dirname "$0")" && pwd)/git-guard.py"
