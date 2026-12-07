#!/usr/bin/env python3
"""Guardrail PreToolUse(Bash): bloqueia operações git proibidas pelo CLAUDE.md da raiz.

É prevenção local de acidente, não fronteira de segurança: quem decide o que entra em develop/main
é a proteção de branch no servidor. O comando é quebrado em segmentos respeitando aspas, e cada
`git` é julgado pelo subcomando, pelos argumentos e pelo repositório em que de fato roda.

Limites conhecidos (não cobertos, por decisão: isto não é um interpretador de shell):
  - aliases de git e de shell, funções e scripts que chamam git por dentro;
  - `export GIT_DIR=...` e variáveis vindas de substituição de comando ou de fora do comando;
  - expansões ($(...), crases, globs) no lugar de diretório, subcomando ou ref;
  - `cd` dentro de subshell vale para o resto do comando (erra para o lado de bloquear);
  - destino de push definido só por configuração (remote.*.push, push.default diferente de simple);
  - wrappers fora da lista (WRAPPERS) e opções deles que levam valor fora de WRAPPER_VALUE_OPTS;
  - aspas desbalanceadas caem num modo degradado, que lê os tokens sem tratar aspas.
"""
import json
import os
import re
import shlex
import subprocess
import sys

PROTECTED = {"develop", "main", "master"}
# menthoros-product (specs), menthoros-workflow (este plugin) e menthoros-brain (notas/kanban)
# trabalham direto em master, por decisão do CLAUDE.md da raiz — não têm develop nem feature branch.
MASTER_ONLY = {"menthoros-product", "menthoros-workflow", "menthoros-brain"}
# Palavras que antecedem o comando de fato: wrappers e palavras estruturais do shell.
WRAPPERS = {"env", "command", "exec", "sudo", "time", "nice", "nohup", "xargs", "rtk", "proxy",
            "if", "then", "else", "elif", "do", "while", "until", "!", "{"}
WRAPPER_VALUE_OPTS = {"-u", "-C", "-S", "-g", "-n", "-I", "-P", "-L"}
SHELLS = {"bash", "sh", "zsh"}
SEP, REDIR = "\x00", "\x01"  # marcadores postos pelo scanner onde havia operador FORA de aspas
ASSIGNMENT = re.compile(r"(\w+)=(.*)", re.S)
VARIABLE = re.compile(r"\$(\w+)|\$\{(\w+)\}")
# Opções que consomem o argumento seguinte: sem isto o valor de `-m` seria lido como flag.
VALUE_OPTS = {
    "commit": {"-m", "-F", "-C", "-c", "-t", "--message", "--file", "--author", "--date", "--reuse-message",
               "--reedit-message", "--template", "--fixup", "--squash", "--cleanup", "--trailer",
               "--pathspec-from-file"},
    "merge": {"-m", "-F", "-s", "-X", "--message", "--file", "--strategy", "--strategy-option", "--into-name",
              "--cleanup"},
    "push": {"-o", "--push-option", "--repo", "--receive-pack", "--exec"},
    "pull": {"-s", "-X", "-o", "-j", "--strategy", "--strategy-option", "--server-option", "--jobs", "--depth",
             "--deepen", "--shallow-since", "--shallow-exclude", "--upload-pack", "--negotiation-tip",
             "--refmap"},
}
NO_VERIFY_SUBCOMMANDS = {"commit", "push", "merge", "pull", "rebase", "am"}


def block(msg):
    print(f"[git-guard] BLOCKED: {msg}", file=sys.stderr)
    sys.exit(2)


def run_git(directory, *args):
    try:
        return subprocess.run(["git", "-C", directory, *args], capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.SubprocessError):
        return None


def git_out(directory, *args):
    p = run_git(directory, *args)
    return p.stdout.strip() if p and p.returncode == 0 else ""


def git_ok(directory, *args):
    p = run_git(directory, *args)
    return bool(p) and p.returncode == 0


def heredoc_open(cmd, i):
    """`i` aponta para `<<`. -> (delimitador já sem aspas, <<-?, fim da palavra) ou None.
    O delimitador é uma palavra do shell: `E'OF'`, `"EOF"` e `\\EOF` terminam todos em `EOF`."""
    n, j = len(cmd), i + 2
    strip_tabs = cmd[j:j + 1] == "-"
    j += strip_tabs
    while j < n and cmd[j] in " \t":
        j += 1
    word, start = [], j
    while j < n and not cmd[j].isspace() and cmd[j] not in "<>&|;()":
        c = cmd[j]
        if c in "'\"":
            end = cmd.find(c, j + 1)
            if end == -1:
                return None
            word.append(cmd[j + 1:end])
            j = end + 1
        elif c == "\\" and j + 1 < n:
            word.append(cmd[j + 1])
            j += 2
        else:
            word.append(c)
            j += 1
    return ("".join(word), strip_tabs, j) if j > start else None


def drop_fd(out):
    """`2>arquivo`, `0<<EOF`: o descritor é do redirecionamento, não o nome do comando."""
    j = len(out)
    while j and out[j - 1].isdigit():
        j -= 1
    if j < len(out) and (j == 0 or out[j - 1][-1:].isspace()):
        del out[j:]


def scan(cmd):
    """Marca o que é sintaxe do shell fora de aspas: separadores de comando viram SEP,
    redirecionamentos viram REDIR, corpos de heredoc e comentários somem. O que está entre aspas
    passa intacto — um `;` citado é argumento, não separador."""
    out, quote, i, n, pending = [], None, 0, len(cmd), []
    while i < n:
        c = cmd[i]
        if quote:
            if c == "\\" and quote == '"' and i + 1 < n:
                out.append(cmd[i:i + 2])
                i += 2
                continue
            if c == quote:
                quote = None
            out.append(c)
            i += 1
        elif c == "\\" and i + 1 < n:
            if cmd[i + 1] != "\n":  # barra + quebra de linha continua a linha
                out.append(cmd[i:i + 2])
            i += 2
        elif c in "'\"":
            quote = c
            out.append(c)
            i += 1
        elif c == "#" and (i == 0 or cmd[i - 1].isspace()):
            end = cmd.find("\n", i)
            i = n if end == -1 else end
        elif c == "\n":
            i += 1
            for delimiter, strip_tabs in pending:
                while i < n:
                    end = cmd.find("\n", i)
                    line = cmd[i:n if end == -1 else end]
                    i = n if end == -1 else end + 1
                    if (line.lstrip("\t") if strip_tabs else line) == delimiter:
                        break
            pending = []
            out.append(f" {SEP} ")
        elif cmd.startswith("<<", i) and not cmd.startswith("<<<", i) and heredoc_open(cmd, i):
            delimiter, strip_tabs, i = heredoc_open(cmd, i)
            pending.append((delimiter, strip_tabs))
            drop_fd(out)
        elif c in "<>" or (c == "&" and cmd[i + 1:i + 2] == ">"):
            i += 1
            while i < n and cmd[i] in "<>&|":
                i += 1
            drop_fd(out)
            out.append(f" {REDIR} ")
        elif c in "&|;()":
            out.append(f" {SEP} ")
            i += 1
        else:
            out.append(c)
            i += 1
    return "".join(out)


def segments(cmd):
    """Lista de comandos simples (listas de tokens), separados por && || ; | & ( ) e quebra de linha."""
    text = scan(cmd)
    try:
        tokens = shlex.split(text)
    except ValueError:
        tokens = text.split()  # modo degradado: aspas desbalanceadas, tokens sem tratar aspas
    result, current, skip = [], [], False
    for tok in tokens:
        if tok == SEP:
            if current:
                result.append(current)
            current, skip = [], False
        elif tok == REDIR:
            skip = True  # o alvo do redirecionamento não é argumento do comando
        elif skip:
            skip = False
        else:
            current.append(tok)
    if current:
        result.append(current)
    return result


def expand(token, variables):
    token = VARIABLE.sub(lambda m: variables.get(m.group(1) or m.group(2), m.group(0)), token)
    return os.path.expanduser(token) if token.startswith("~") else token


def resolve(base, path):
    """Diretório resultante, ou None quando não dá para saber (expansão não resolvida, `cd -`)."""
    if path is None or "$" in path or "`" in path or path == "-":
        return None
    if os.path.isabs(path):
        return os.path.normpath(path)
    return os.path.normpath(os.path.join(base, path)) if base else None


def parse_options(sub, rest):
    """(flags, posicionais). Clusters curtos viram flags unitárias: `-nm x` -> -n, -m."""
    value_opts = VALUE_OPTS.get(sub, set())
    short_value = {o[1] for o in value_opts if len(o) == 2}
    flags, positional, i = [], [], 0
    while i < len(rest):
        arg = rest[i]
        if arg == "--":
            positional += rest[i + 1:]
            break
        if arg.startswith("--"):
            flags.append(arg)
            if "=" not in arg and arg in value_opts:
                i += 1
        elif arg.startswith("-") and len(arg) > 1:
            for j, letter in enumerate(arg[1:], 1):
                flags.append("-" + letter)
                if letter in short_value:
                    if j == len(arg) - 1:
                        i += 1
                    break
        else:
            positional.append(arg)
        i += 1
    return flags, positional


def has_long(flags, name, min_prefix):
    """`name`, `name=valor` ou abreviação inequívoca dele (git aceita prefixo único de opção longa)."""
    for flag in flags:
        key = flag.split("=", 1)[0]
        if key.startswith(min_prefix) and name.startswith(key):
            return True
    return False


def enabled(flags, name, min_prefix, short=None):
    """Estado final de uma opção booleana: vale a última ocorrência, `--x` ou `--no-x`."""
    state = False
    for flag in flags:
        if flag == short or has_long([flag], name, min_prefix):
            state = True
        elif has_long([flag], "--no-" + name[2:], "--no-" + min_prefix[2:]):
            state = False
    return state


class Guard:
    def __init__(self, session_cwd):
        self.session_cwd = session_cwd
        self.branch_after_checkout = {}

    def effective_dir(self, directory):
        # Diretório desconhecido ou inexistente: vale o cwd da sessão, como o hook sempre fez.
        return directory if directory and os.path.isdir(directory) else self.session_cwd

    def worktree_key(self, d):
        # git dir do worktree: o mesmo para qualquer subdiretório dele
        return git_out(d, "rev-parse", "--path-format=absolute", "--git-dir") or os.path.realpath(d)

    def repo(self, directory):
        """(branch atual, nome do repositório principal) do diretório onde o git vai rodar."""
        d = self.effective_dir(directory)
        common = git_out(d, "rev-parse", "--path-format=absolute", "--git-common-dir")
        name = os.path.basename(os.path.dirname(common)) if common else ""
        branch = self.branch_after_checkout.get(self.worktree_key(d)) or git_out(d, "rev-parse", "--abbrev-ref", "HEAD")
        return branch, name

    def analyze(self, cmd, directory, variables):
        for seg in segments(cmd):
            seg = [expand(tok, variables) for tok in seg]
            inline, i, wrapped = {}, 0, False
            while i < len(seg):
                m = ASSIGNMENT.fullmatch(seg[i])
                if m:
                    inline[m.group(1)] = m.group(2)
                elif os.path.basename(seg[i]) in WRAPPERS:
                    wrapped = True
                elif wrapped and seg[i].startswith("-"):  # opção do wrapper: `env -i`, `sudo -u dev`
                    i += seg[i] in WRAPPER_VALUE_OPTS
                else:
                    break
                i += 1
            if i >= len(seg):
                variables.update(inline)
                continue
            word, args = os.path.basename(seg[i]), seg[i + 1:]
            if word in ("cd", "pushd"):
                target = next((a for a in args if not a.startswith("-") or a == "-"), None)
                directory = resolve(directory, target) if target else os.path.expanduser("~")
            elif word in SHELLS and "-c" in args[:-1]:
                self.analyze(args[args.index("-c") + 1], directory, dict(variables))
            elif word == "eval":
                self.analyze(" ".join(args), directory, variables)
            elif word == "git":
                where = directory
                if inline.get("GIT_WORK_TREE"):
                    where = resolve(directory, inline["GIT_WORK_TREE"])
                elif inline.get("GIT_DIR"):
                    where = resolve(directory, inline["GIT_DIR"])
                self.check_git(args, where)

    def check_git(self, args, directory):
        config = []
        while args:
            a = args[0]
            if a in ("-C", "--git-dir", "--work-tree") and len(args) > 1:
                directory = resolve(directory, args[1])
                args = args[2:]
            elif a == "-c" and len(args) > 1:
                config.append(args[1])
                args = args[2:]
            elif a in ("--namespace", "--exec-path", "--super-prefix", "--config-env") and len(args) > 1:
                args = args[2:]
            elif a.startswith(("--git-dir=", "--work-tree=")):
                directory = resolve(directory, a.split("=", 1)[1])
                args = args[1:]
            elif a.startswith("-C") and not a.startswith("--"):  # forma anexada: -C<dir>
                directory = resolve(directory, a[2:])
                args = args[1:]
            elif a.startswith("-c") and not a.startswith("--"):  # forma anexada: -c<chave=valor>
                config.append(a[2:])
                args = args[1:]
            elif a.startswith("-"):
                args = args[1:]
            else:
                break
        if not args:
            return
        sub, rest = args[0], args[1:]
        flags, positional = parse_options(sub, rest)

        if any(c.split("=", 1)[0].lower() == "core.hookspath" for c in config):
            block("-c core.hooksPath desvia os hooks do repositório — não é permitido.")
        if sub in NO_VERIFY_SUBCOMMANDS and has_long(flags, "--no-verify", "--no-veri"):
            block("--no-verify is not allowed.")
        if sub == "commit" and "-n" in flags:
            block("git commit -n é --no-verify — não é permitido.")
        if sub == "reset" and has_long(flags, "--hard", "--ha"):
            block("git reset --hard requires explicit confirmation.")

        if sub == "commit":
            branch, name = self.repo(directory)
            if branch in ("develop", "main") or (branch == "master" and name not in MASTER_ONLY):
                block(f"direct commit on '{branch}' is not allowed — use feature/<change-id>.")
        elif sub == "push":
            self.check_push(flags, positional, directory)
        elif sub == "merge":
            if not any(has_long(flags, name, prefix) for name, prefix in
                       (("--abort", "--ab"), ("--continue", "--con"), ("--quit", "--q"))):
                self.check_integration(directory, "merge")
        elif sub == "pull":
            self.check_pull(flags, positional, directory)
        elif sub in ("checkout", "switch"):
            self.check_branch_switch(sub, rest, positional, directory)

    def check_push(self, flags, positional, directory):
        if enabled(flags, "--dry-run", "--dr", short="-n"):  # `--dry-run --no-dry-run` envia de verdade
            return
        branch, name = self.repo(directory)
        d = self.effective_dir(directory)
        force_all = ("-f" in flags or has_long(flags, "--mirror", "--mir")
                     or has_long(flags, "--force-with-lease", "--forc"))
        delete_all = "-d" in flags or has_long(flags, "--delete", "--de")
        # protegidas que existem neste repositório: é o que `--all`, `--mirror` e o refspec `:` alcançam
        existing = {b for b in PROTECTED if git_ok(d, "show-ref", "--verify", "--quiet", f"refs/heads/{b}")}
        targets = []  # (destino, forçado, deleção)
        for spec in positional[1:]:
            forced = spec.startswith("+") or force_all
            src, colon, dst = spec.lstrip("+").partition(":")
            if colon and not src and not dst:  # `:` e `+:` enviam todas as branches correspondentes
                targets += [(b, forced, False) for b in existing]
                continue
            dst = (dst or src).removeprefix("refs/heads/")
            if dst in ("HEAD", "@"):
                dst = branch
            targets.append((dst, forced, delete_all or (bool(colon) and not src)))
        if not positional[1:]:
            if any(has_long(flags, n, p) for n, p in (("--all", "--al"), ("--mirror", "--mir"), ("--branches", "--br"))):
                targets += [(b, force_all, delete_all) for b in existing]
            elif not enabled(flags, "--tags", "--ta"):  # `push --tags` sem refspec envia só tags
                upstream = git_out(d, "rev-parse", "--abbrev-ref", "@{u}")
                targets += [(b, force_all, delete_all) for b in {branch, upstream.partition("/")[2]}]
        for dst, forced, deleting in targets:
            if dst not in PROTECTED:
                continue
            if forced:
                block("force-push to a protected branch requires explicit confirmation.")
            if deleting:
                block(f"apagar a branch protegida '{dst}' no remoto não é permitido.")
            if dst != "master" or name not in MASTER_ONLY:
                block(f"push direto para '{dst}' não é permitido — integre via Pull Request "
                      f"(/menthoros-workflow:pr).")

    def check_integration(self, directory, what):
        branch, _ = self.repo(directory)
        if branch in PROTECTED:
            block(f"local {what} into '{branch}' is not allowed — integrate via Pull Request "
                  f"(/menthoros-workflow:pr).")

    def check_pull(self, flags, positional, directory):
        """`pull` é fetch + merge: segue a regra do merge, menos para atualizar a própria branch."""
        branch, name = self.repo(directory)
        if branch not in PROTECTED:
            return
        sources = {s.lstrip("+").partition(":")[0].removeprefix("refs/heads/") for s in positional[1:]}
        if sources - {branch, "HEAD"}:
            self.check_integration(directory, "merge (pull de outra branch)")
        ff_only = rebase = False  # vale a última opção: `--ff-only --no-ff` não é ff-only
        for flag in flags:
            key = flag.split("=", 1)[0]
            if has_long([key], "--ff-only", "--ff-o"):
                ff_only = True
            elif key == "--ff" or has_long([key], "--no-ff", "--no-f"):
                ff_only = False
            elif key == "-r" or has_long([key], "--rebase", "--reb"):
                rebase = True
            elif has_long([key], "--no-rebase", "--no-r"):
                rebase = False
        if (branch != "master" or name not in MASTER_ONLY) and (rebase or not ff_only):
            block(f"pull em '{branch}' só com --ff-only — a branch protegida não recebe merge local.")

    def check_branch_switch(self, sub, rest, positional, directory):
        d = self.effective_dir(directory)
        target = positional[0] if positional else ""
        if sub == "switch":
            switching, ref = True, ""
        elif "--" in rest:
            return
        elif any(a == "--orphan" or (re.fullmatch(r"-[A-Za-z]+", a) and re.search("[bB]", a)) for a in rest):
            switching, ref = True, ""
        else:
            refs = [a for a in rest if a == "-" or not a.startswith("-")]
            if not refs:
                return
            switching, ref, target = False, refs[0], refs[0]
        if target in PROTECTED:
            # os segmentos seguintes do mesmo comando rodam nessa branch
            self.branch_after_checkout[self.worktree_key(d)] = target
        # Troca de branch no worktree principal de repo com develop (backend/front). HEAD é do
        # diretório, não da sessão: um checkout ali muda a branch de toda sessão que estiver no mesmo
        # diretório (incidentes 2026-08-09 e 2026-11-04). Cada change roda no próprio worktree.
        if directory and not os.path.isdir(directory):
            return
        git_dir = git_out(d, "rev-parse", "--path-format=absolute", "--git-dir")
        if not git_dir or git_dir != git_out(d, "rev-parse", "--path-format=absolute", "--git-common-dir"):
            return
        if not (git_ok(d, "show-ref", "--verify", "--quiet", "refs/heads/develop")
                or git_ok(d, "show-ref", "--verify", "--quiet", "refs/remotes/origin/develop")):
            return
        # ref que resolve como commit, ou nome de branch só remota (o checkout cria a local por DWIM)
        if (switching or ref == "-" or git_ok(d, "rev-parse", "--verify", "--quiet", ref + "^{commit}")
                or git_out(d, "for-each-ref", "--count=1", f"refs/remotes/*/{ref}")):
            block("troca de branch no diretório principal do repo — use um worktree por change "
                  "(/menthoros-workflow:implement init ou git worktree add).")


def main():
    try:
        payload = json.load(sys.stdin)
    except ValueError:
        return
    cmd = (payload.get("tool_input") or {}).get("command") or ""
    if "git" not in cmd:
        return
    # O harness manda o cwd atual da sessão no JSON; o processo do hook pode não estar nele (ex.:
    # depois de um `cd` para o worktree da change).
    cwd = payload.get("cwd") or ""
    cwd = cwd if os.path.isdir(cwd) else os.getcwd()
    Guard(cwd).analyze(cmd, cwd, dict(os.environ))


if __name__ == "__main__":
    main()
