#!/usr/bin/env python3
"""Quality gate (Stop): roda os testes do repositório da change antes de a sessão parar.

Saída: 0 = nada relevante mudou ou a verificação passou; 2 = a verificação falhou (bloqueia o
Stop e devolve o erro ao agente); 1 = não foi possível afirmar nada (branch-base indisponível, ou
falha repetida num Stop que já vinha de um bloqueio) — aparece como erro do hook, não bloqueia e
não é sucesso.

O que entra na verificação: o repositório do `cwd` da sessão (vem no JSON do Stop — o processo do
hook roda na raiz do workspace, que não é repositório) e os worktrees irmãos da mesma change em
`.worktrees/`. Em cada um, compara a árvore de trabalho com o ponto em que a branch saiu da
branch-base do repositório (origin/HEAD): commits de checkpoint, staged, unstaged e arquivos novos.

Limites conhecidos:
  - sessão que edita um worktree por caminho absoluto sem entrar nele (`cd`) não é coberta;
  - o backend roda `./mvnw -q test`; o CI roda `verify` (inclui os testes de integração);
  - repositório sem remoto `origin` não tem branch-base: só o que não foi commitado é considerado.
"""
import hashlib
import json
import os
import subprocess
import sys

# Fora do escopo dos testes: documentação, specs e configuração de ferramenta.
EXCLUDE = [":(exclude,glob)**/*.md"] + [
    f":(exclude){d}" for d in ("docs", "openspec", ".claude", ".github", "relatorios", "logs")
]
CACHE_FILE = "qa-gate-ok"
CACHE_KEEP = 50


def note(msg):
    print(f"[qa-gate] {msg}", file=sys.stderr)


def git(directory, *args, binary=False):
    p = subprocess.run(["git", "-C", directory, *args], capture_output=True, text=not binary)
    if p.returncode != 0:
        return None
    return p.stdout if binary else p.stdout.strip()


def candidates(cwd):
    """Repositório do cwd e worktrees irmãos da mesma change (<tipo>/<change-id>)."""
    top = git(cwd, "rev-parse", "--show-toplevel")
    if not top:
        return []
    found = [top]
    parent = os.path.dirname(top)
    branch = git(top, "rev-parse", "--abbrev-ref", "HEAD") or ""
    if os.path.basename(parent) == ".worktrees" and "/" in branch:
        change = branch.split("/", 1)[1]
        for name in sorted(os.listdir(parent)):
            other = os.path.join(parent, name)
            if other == top or git(other, "rev-parse", "--show-toplevel") != other:
                continue
            other_branch = git(other, "rev-parse", "--abbrev-ref", "HEAD") or ""
            if other_branch.split("/", 1)[-1] == change:
                found.append(other)
    return found


def stack(top):
    if os.path.isfile(os.path.join(top, "pom.xml")) or os.path.isfile(os.path.join(top, "mvnw")):
        return "backend", [["./mvnw", "-q", "test"]]
    if os.path.isfile(os.path.join(top, "package.json")):
        return "frontend", [["npm", "run", "-s", "lint"], ["npm", "run", "-s", "build"],
                            ["npm", "run", "-s", "test:run", "--if-present"]]
    return None, []


def fork_point(top):
    """('ok', commit) | ('none', None) sem origin | ('unknown', None) com origin mas sem base."""
    if "origin" not in (git(top, "remote") or "").split():
        return "none", None
    base = git(top, "symbolic-ref", "--quiet", "refs/remotes/origin/HEAD")
    commit = git(top, "merge-base", base, "HEAD") if base else None
    return ("ok", commit) if commit else ("unknown", None)


def relevant_state(top, since):
    """(diff binário desde `since` até a árvore de trabalho, arquivos novos) — só o que é testável."""
    diff = git(top, "diff", since or "HEAD", "--binary", "--", ".", *EXCLUDE, binary=True) or b""
    untracked = git(top, "ls-files", "--others", "--exclude-standard", "--", ".", *EXCLUDE) or ""
    return diff, sorted(untracked.splitlines())


def state_key(top, kind, commands, diff, untracked):
    h = hashlib.sha256()
    for part in (top, kind, repr(commands)):
        h.update(part.encode() + b"\0")
    h.update(diff)
    for path in untracked:
        h.update(b"\0" + path.encode() + b"\0")
        try:
            with open(os.path.join(top, path), "rb") as f:
                h.update(f.read())
        except OSError:
            pass
    return h.hexdigest()


def cache_path(top):
    common = git(top, "rev-parse", "--path-format=absolute", "--git-common-dir")
    return os.path.join(common, CACHE_FILE) if common else None


def cache_read(path):
    try:
        with open(path) as f:
            return f.read().split()
    except (OSError, TypeError):
        return []


def main():
    payload = {}
    if not sys.stdin.isatty():
        try:
            payload = json.load(sys.stdin)
        except ValueError:
            payload = {}
    cwd = payload.get("cwd") or ""
    cwd = cwd if os.path.isdir(cwd) else os.getcwd()
    already_blocked = bool(payload.get("stop_hook_active"))

    repos = candidates(cwd)
    if not repos:
        note(f"{cwd} não está num repositório git — nada verificado.")
    unknown = False
    for top in repos:
        kind, commands = stack(top)
        if not kind:
            continue
        status, since = fork_point(top)
        if status == "unknown":
            unknown = True
            note(f"{top}: branch-base indisponível (origin/HEAD ausente) — commits da branch não "
                 f"foram considerados. Rode `git remote set-head origin --auto`.")
        diff, untracked = relevant_state(top, since)
        if not diff and not untracked:
            continue
        key = state_key(top, kind, commands, diff, untracked)
        cache = cache_path(top)
        verified = cache_read(cache)
        if key in verified:
            continue
        for command in commands:
            note(f"{kind}: {' '.join(command)} ({top})")
            if subprocess.run(command, cwd=top, stdout=sys.stderr).returncode != 0:
                note(f"{kind}: `{' '.join(command)}` falhou em {top}")
                if already_blocked:
                    # Este Stop já é consequência de um bloqueio: não bloqueia de novo (evita laço),
                    # mas também não aprova.
                    note("a verificação continua falhando — não bloqueado de novo, e não aprovado.")
                    sys.exit(1)
                sys.exit(2)
        if cache:
            with open(cache, "w") as f:
                f.write("\n".join((verified + [key])[-CACHE_KEEP:]) + "\n")
    if unknown:
        sys.exit(1)


if __name__ == "__main__":
    main()
