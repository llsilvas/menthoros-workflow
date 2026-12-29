#!/usr/bin/env python3
"""Ledger de ROI de uma change: o que prometeu x o que entregou, lido 30 dias depois.

O bloco vive no próprio tasks.md, com título exato '## ROI ledger':

    ## ROI ledger
    - prometido: <uma linha>
    - metrica: <nome e alvo, ou "sem metrica mensuravel">
    - ler_em: YYYY-MM-DD
    - entregue:

O `/done` escreve o bloco (prometido, metrica, ler_em = hoje + 30 dias) e o lê
de novo quando o prazo vence. Vencido sem `entregue` é pendência: ou se mede,
ou se escreve "sem dado" com o motivo.

  roi-ledger.py <dir-changes>             fila de leitura: DUE / OK / NOBLOCK
  roi-ledger.py <tasks.md>                exit 0 ok | 1 vencido | 3 sem bloco | 2 ilegivel
  opcional: --today YYYY-MM-DD
Exit global do modo dir: 1 se existe ao menos um DUE, 2 se não leu o diretório.
"""
import datetime as dt
import re
import sys
from pathlib import Path

SECTION = "## roi ledger"
FENCE = re.compile(r"^\s{0,3}(`{3,}|~{3,})")
KEYS = ("prometido", "metrica", "ler_em", "entregue")


def parse_block(path: Path):
    """-> dict com as chaves ou None se não há bloco."""
    found, inside, fence = None, False, ""
    try:
        text = path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        raise RuntimeError(str(exc))
    for line in text.splitlines():
        m = FENCE.match(line)
        if fence:
            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence) \
                    and not line.strip().strip(fence[0]):
                fence = ""
            continue
        if m:
            fence = m.group(1)
            continue
        if line.strip().casefold().startswith("## "):
            inside = line.strip().casefold() == SECTION
            if inside:
                found = {}
            continue
        if inside and found is not None:
            m = re.match(r"^\s*[-*]\s+([A-Za-z_]+)\s*:\s*(.*)$", line)
            if m and m.group(1).lower() in KEYS:
                found[m.group(1).lower()] = m.group(2).strip()
    return found


def status(block, today):
    if block is None:
        return "NOBLOCK"
    if block.get("entregue", "").strip():
        return "OK"
    raw = block.get("ler_em", "").strip()
    if not re.match(r"^\d{4}-\d{2}-\d{2}$", raw):
        return "NODATE"
    try:
        due = dt.date.fromisoformat(raw)
    except ValueError:
        return "NODATE"
    return "DUE" if due <= today else "WAIT"


def main(argv):
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    today = dt.date.today()
    if "--today" in argv:
        i = argv.index("--today")
        try:
            today = dt.date.fromisoformat(argv[i + 1])
        except (IndexError, ValueError):
            print("[roi-ledger] --today inválido", file=sys.stderr)
            return 2
    target = Path(argv[1])

    if target.is_file():
        try:
            block = parse_block(target)
        except RuntimeError as exc:
            print(f"[roi-ledger] não li {target}: {exc}", file=sys.stderr)
            return 2
        st = status(block, today)
        print(f"{st}\t{target}\t{(block or {}).get('ler_em', '')}\t{(block or {}).get('prometido', '')}")
        return {"OK": 0, "WAIT": 0, "DUE": 1, "NOBLOCK": 3, "NODATE": 1}[st]

    if not target.is_dir():
        print(f"[roi-ledger] não é arquivo nem diretório: {target}", file=sys.stderr)
        return 2

    due = 0
    for tasks in sorted(target.rglob("tasks.md")):
        try:
            block = parse_block(tasks)
        except RuntimeError as exc:
            print(f"[roi-ledger] não li {tasks}: {exc}", file=sys.stderr)
            continue
        st = status(block, today)
        rel = tasks.parent.name
        if st == "DUE":
            due += 1
        if st in ("DUE", "OK") and block is not None:
            print(f"{st}\t{rel}\t{block.get('ler_em', '')}\t{block.get('prometido', '')}")
    print(f"vencidos sem leitura: {due}")
    return 1 if due else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
