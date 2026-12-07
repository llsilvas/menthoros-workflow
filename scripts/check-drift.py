#!/usr/bin/env python3
"""Drift entre local, remoto, OpenSpec e Kanban — somente leitura (não faz fetch, não move ref).

  check-drift.py --product <repo> --brain <repo> [--change <id>]

Uma linha por achado: CATEGORIA<TAB>repo<TAB>detalhe

  LOCAL_DIVERGENCE       arquivo alterado ou novo, ainda não commitado
  UNPUBLISHED            commit local que o remoto não tem (lista autor e arquivos de cada um)
  REMOTE_DIVERGENCE      o remoto tem commit que o local não tem
  SYNC_FAILURE           o remoto não respondeu — o estado remoto é desconhecido
  CARD_ABSENT_EXPECTED   change arquivada sem card no Kanban: informativo, não é drift
  INCONSISTENCY          OpenSpec e Kanban discordam sobre a change

Exit: 0 sem drift · 1 há drift · 2 não foi possível verificar (SYNC_FAILURE). O remoto é consultado
com `ls-remote`: a referência local `origin/<branch>` pode estar velha e não serve de prova.
"""
import argparse
import glob
import os
import subprocess
import sys

KANBAN = os.path.join("10-Product", "Kanban - Menthoros.md")
found = []


def report(category, repo, detail):
    found.append(category)
    print(f"{category}\t{repo}\t{detail}")


def git(repo, *args):
    try:
        p = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.SubprocessError):
        return None
    return p.stdout.strip() if p.returncode == 0 else None


def check_repo(name, repo):
    status = git(repo, "status", "--porcelain")
    branch = git(repo, "branch", "--show-current")
    if status is None or not branch:
        report("SYNC_FAILURE", name, f"{repo} não é um repositório git numa branch")
        return
    for line in status.splitlines():
        report("LOCAL_DIVERGENCE", name, line.strip())
    remote = git(repo, "ls-remote", "origin", f"refs/heads/{branch}")
    if remote is None:
        report("SYNC_FAILURE", name, f"origin não respondeu para {branch}")
        return
    head, sha = git(repo, "rev-parse", "HEAD"), remote.split()[0] if remote else ""
    if sha == head:
        return
    known = bool(sha) and git(repo, "cat-file", "-e", sha) is not None
    if sha and not (known and git(repo, "merge-base", "--is-ancestor", sha, "HEAD") is not None):
        behind = known and git(repo, "merge-base", "--is-ancestor", "HEAD", sha) is not None
        report("REMOTE_DIVERGENCE", name,
               f"{branch}: remoto em {sha[:8]}, local em {head[:8]}"
               + ("" if behind else " — as duas pontas têm commit próprio ou o commit remoto não está aqui"))
        if behind or not known:
            return
    pending = git(repo, "log", "--format=%x00%h %an: %s", "--name-only", f"{sha}..HEAD" if known else "HEAD")
    if pending is None:  # não saber o que está pendente não é o mesmo que não haver pendência
        report("SYNC_FAILURE", name, f"{branch}: não foi possível listar os commits não publicados")
        return
    for block in pending.split("\0"):
        lines = [x for x in block.splitlines() if x]
        if lines:
            report("UNPUBLISHED", name, f"{lines[0]} [{', '.join(lines[1:])}]")


def card_column(brain, change):
    """Título da coluna do card, '' se não há card, None se o Kanban não pôde ser lido."""
    try:
        with open(os.path.join(brain, KANBAN), encoding="utf-8") as fh:
            column = ""
            for line in fh:
                if line.startswith("## "):
                    column = line[3:].strip()
                elif line.lstrip().startswith(("- [", "* [")) and f"`{change}`" in line:
                    return column
    except (OSError, UnicodeDecodeError):
        return None
    return ""


def check_change(product, brain, change):
    changes = os.path.join(product, "openspec", "changes")
    active = os.path.isdir(os.path.join(changes, change))
    archived = bool(glob.glob(os.path.join(changes, "archive", "*", f"*-{change}")))
    column = card_column(brain, change)
    if column is None:
        report("SYNC_FAILURE", "brain", f"Kanban ilegível em {os.path.join(brain, KANBAN)}")
        return
    done = "feito" in column.casefold()
    if active and archived:
        report("INCONSISTENCY", "product", f"{change} está ativa e arquivada ao mesmo tempo")
    elif not active and not archived:
        report("INCONSISTENCY", "product", f"{change} não existe em openspec/changes nem no archive"
               + (f" (card em '{column}')" if column else ""))
    elif active and not column:
        report("INCONSISTENCY", "brain", f"{change} está ativa e não tem card no Kanban")
    elif active and done:
        report("INCONSISTENCY", "brain", f"{change} está ativa, mas o card está em '{column}'")
    elif archived and not column:
        print(f"CARD_ABSENT_EXPECTED\tbrain\t{change} está arquivada e não tem card")
    elif archived and not done:
        report("INCONSISTENCY", "brain", f"{change} está arquivada, mas o card está em '{column}'")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--product", required=True)
    ap.add_argument("--brain", required=True)
    ap.add_argument("--change")
    a = ap.parse_args()
    check_repo("product", a.product)
    check_repo("brain", a.brain)
    if a.change:
        check_change(a.product, a.brain, a.change)
    return 2 if "SYNC_FAILURE" in found else 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
