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
  - repositório sem remoto `origin` não tem branch-base: só o que não foi commitado é considerado;
  - o cache identifica o código (base, diff e arquivos novos), não o ambiente: `.env` ignorado,
    dependências instaladas e o interior de submódulos não invalidam uma aprovação;
  - irmãos são casados pelo sufixo da branch (`<tipo>/<change-id>`) ou pelo nome do diretório
    (`<repo>-<change-id>`); worktree em HEAD destacado e com outro padrão de nome fica de fora;
  - Markdown na raiz e tudo em docs/, openspec/, .claude/, .github/, relatorios/ e logs/ não
    dispara teste, mesmo que seja código (ex.: templates em docs/);
  - o prazo interno (QA_GATE_TIMEOUT, segundos) encerra o comando de teste, não os processos que
    ele tiver deixado.
"""
import hashlib
import json
import os
import subprocess
import sys
import time

# Fora do escopo dos testes: documentação, specs e configuração de ferramenta. Markdown só na
# raiz: sob src/ ele é recurso de execução (prompts em resources/skills têm teste de contrato).
EXCLUDE = [":(exclude,glob)*.md"] + [
    f":(exclude){d}" for d in ("docs", "openspec", ".claude", ".github", "relatorios", "logs")
]
CACHE_FILE = "qa-gate-ok"
CACHE_KEEP = 50
# Abaixo do timeout do hook (hooks.json): estourar aqui vira exit 1 explícito, não um cancelamento mudo.
DEADLINE = time.monotonic() + int(os.environ.get("QA_GATE_TIMEOUT", "1100"))


def note(msg):
    print(f"[qa-gate] {msg}", file=sys.stderr)


def git(directory, *args, binary=False):
    p = subprocess.run(["git", "-C", directory, *args], capture_output=True, text=not binary)
    if p.returncode != 0:
        return None
    return p.stdout if binary else p.stdout.strip()


def candidates(cwd):
    """Repositório do cwd e worktrees irmãos da mesma change: mesma branch `<tipo>/<change-id>`
    ou mesmo diretório `<repo>-<change-id>` — o nome do diretório vale também em HEAD destacado."""
    top = git(cwd, "rev-parse", "--show-toplevel")
    if not top:
        return []
    found = [top]
    parent = os.path.dirname(top)
    branch = git(top, "rev-parse", "--abbrev-ref", "HEAD") or ""
    if os.path.basename(parent) == ".worktrees":
        change = branch.split("/", 1)[1] if "/" in branch else None
        suffix = os.path.basename(top).partition("-")[2]
        for name in sorted(os.listdir(parent)):
            other = os.path.join(parent, name)
            if other == top or git(other, "rev-parse", "--show-toplevel") != other:
                continue
            other_branch = git(other, "rev-parse", "--abbrev-ref", "HEAD") or ""
            if (change and other_branch.split("/", 1)[-1] == change) or \
                    (suffix and name.partition("-")[2] == suffix):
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
    """(diff binário desde `since` até a árvore de trabalho, arquivos novos) — só o que é testável.
    None quando o git falha: erro não é o mesmo que 'nada mudou'."""
    diff = git(top, "diff", since or "HEAD", "--binary", "--", ".", *EXCLUDE, binary=True)
    # -z: sem ele o git devolve nome não-ASCII entre aspas e escapado, e o arquivo não é achado
    untracked = git(top, "ls-files", "-z", "--others", "--exclude-standard", "--", ".", *EXCLUDE,
                    binary=True)
    if diff is None or untracked is None:
        return None
    return diff, sorted(x for x in untracked.split(b"\0") if x)


def state_key(top, kind, commands, since, diff, untracked):
    """Identidade do código testado, ou None se algum arquivo novo não pôde ser lido (sem cache)."""
    h = hashlib.sha256()
    for part in (top, kind, repr(commands), since or ""):  # a base entra: mesmo patch, outra árvore
        h.update(part.encode() + b"\0")
    h.update(diff)
    for path in untracked:
        h.update(b"\0" + path + b"\0")
        try:
            with open(os.path.join(os.fsencode(top), path), "rb") as f:
                h.update(f.read())
        except OSError:
            return None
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
        state = relevant_state(top, since)
        if state is None:
            unknown = True
            note(f"{top}: o git não informou o que mudou — nada verificado neste repositório.")
            continue
        if not any(state):
            continue
        # sem branch-base o diff é contra HEAD: é o HEAD que identifica a árvore
        base = since or git(top, "rev-parse", "HEAD")
        key = state_key(top, kind, commands, base, *state)
        cache = cache_path(top)
        verified = cache_read(cache)
        if key and key in verified:
            continue
        for command in commands:
            note(f"{kind}: {' '.join(command)} ({top})")
            try:
                rc = subprocess.run(command, cwd=top, stdout=sys.stderr,
                                    timeout=max(DEADLINE - time.monotonic(), 0.1)).returncode
            except subprocess.TimeoutExpired:
                note(f"{kind}: `{' '.join(command)}` passou do prazo em {top} — não aprovado.")
                sys.exit(1)
            if rc != 0:
                note(f"{kind}: `{' '.join(command)}` falhou em {top}")
                if already_blocked:
                    # Este Stop já é consequência de um bloqueio: não bloqueia de novo (evita laço),
                    # mas também não aprova.
                    note("a verificação continua falhando — não bloqueado de novo, e não aprovado.")
                    sys.exit(1)
                sys.exit(2)
        # Só aprova o que foi testado: se a árvore mudou durante a suíte, o que passou não é o
        # estado atual — sem cache e sem sucesso.
        after = relevant_state(top, since)
        if after is None or state_key(top, kind, commands, base, *after) != key:
            if key:
                unknown = True
                note(f"{top}: a árvore mudou durante a verificação — resultado inconclusivo.")
        elif cache and key:
            # shortcut: sem lock — duas sessões podem perder a entrada uma da outra (custa uma
            # suíte a mais, nunca uma aprovação indevida); a troca é atômica para não corromper.
            tmp = f"{cache}.{os.getpid()}"
            with open(tmp, "w") as f:
                f.write("\n".join((verified + [key])[-CACHE_KEEP:]) + "\n")
            os.replace(tmp, cache)
    if unknown:
        sys.exit(1)


if __name__ == "__main__":
    main()
