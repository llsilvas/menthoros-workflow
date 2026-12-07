#!/usr/bin/env bash
# Quality gate (Stop): roda os testes do repositório da change. Exit 2 em falha.
exec python3 "$(cd "$(dirname "$0")" && pwd)/qa-gate.py"
