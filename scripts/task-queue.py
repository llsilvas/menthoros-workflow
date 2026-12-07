#!/usr/bin/env python3
"""Fila de um tasks.md: implementação de um lado, validação pós-deploy do outro.

A seção de título exato '## Validação pós-deploy' fica fora da fila de /implement e da
pré-condição de /pr. Qualquer outro título é implementação: errar o título nunca esconde task.

  task-queue.py <tasks.md>                 tasks de implementação pendentes
  task-queue.py <tasks.md> --post-deploy   itens pós-deploy pendentes
  task-queue.py <tasks.md> --summary       contagem dos dois lados
  task-queue.py <tasks.md> --ready         exit 1 se sobra task de implementação
  task-queue.py <tasks.md> --task <id>     implementation (0) | post-deploy (3) | ausente (1)
  task-queue.py <tasks.md> --archivable    exit 1 se sobra implementação OU validação pós-deploy

Exit 2: tasks.md ilegível — nunca tratar como fila vazia.
"""
import re
import sys

SECTION = "## validação pós-deploy"
TASK = re.compile(r"^\s*[-*]\s+\[([ xX])\]\s+(.*\S)\s*$")
HEADING = re.compile(r"^#{1,2}\s")
FENCE = re.compile(r"^\s{0,3}(`{3,}|~{3,})")


def parse(path):
    """-> [(post_deploy, done, text)]"""
    items, post, fence = [], False, ""
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            m = FENCE.match(line)
            if fence:  # só fecha com o mesmo caractere, em comprimento igual ou maior, sozinho na linha
                if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence) \
                        and not line.strip().strip(fence[0]):
                    fence = ""
                continue
            if m:
                fence = m.group(1)
                continue
            if HEADING.match(line):
                post = line.strip().casefold() == SECTION
                continue
            m = TASK.match(line)
            if m:
                items.append((post, m.group(1) != " ", m.group(2)))
    return items


def main(argv):
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        items = parse(argv[1])
    except (OSError, UnicodeDecodeError) as exc:
        print(f"[task-queue] não li {argv[1]}: {exc}", file=sys.stderr)
        return 2
    mode = argv[2] if len(argv) > 2 else ""
    impl = [(d, t) for p, d, t in items if not p]
    post = [(d, t) for p, d, t in items if p]
    if mode == "":
        print("\n".join(t for d, t in impl if not d), end="\n" if any(not d for d, _ in impl) else "")
        return 0
    if mode == "--post-deploy":
        print("\n".join(t for d, t in post if not d), end="\n" if any(not d for d, _ in post) else "")
        return 0
    if mode == "--summary":
        print(f"impl_pending={sum(not d for d, _ in impl)} impl_total={len(impl)} "
              f"post_pending={sum(not d for d, _ in post)} post_total={len(post)}")
        return 0
    if mode == "--ready":
        pending = [t for d, t in impl if not d]
        for t in pending:
            print(t)
        return 1 if pending else 0
    if mode == "--archivable":
        open_impl, open_post = sum(not d for d, _ in impl), sum(not d for d, _ in post)
        if open_impl:
            print(f"implementação pendente: {open_impl}")
        if open_post:
            print(f"validação pós-deploy pendente: {open_post}")
        return 1 if open_impl or open_post else 0
    if mode == "--task" and len(argv) > 3:
        for p, _, t in items:
            if t.split()[0].strip("*_`").rstrip(".:") == argv[3]:  # `**1.2**` e `1.2` são a mesma task
                print("post-deploy" if p else "implementation")
                return 3 if p else 0
        print(f"[task-queue] task {argv[3]} não existe em {argv[1]}", file=sys.stderr)
        return 1
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
