#!/usr/bin/env python3
"""Pareceres de DoR e /qa gravados na íntegra, e o veredito do DoR preso ao CONTEÚDO da spec.

  review-log.py record --product <repo> --change <id> --gate dor|qa --round <n> --reviewer <nome> --file <arq|->
                       [--commit <sha>]     grava um parecer (no qa, --commit é obrigatório)
  review-log.py waive  --product <repo> --change <id> --reviewer <nome> --quote <frase do fundador> --reason <motivo>
  review-log.py carry  --product <repo> --change <id> --reason <motivo>
                       a edição depois do READY não muda o que se constrói nem como se prova
  review-log.py check  --product <repo> --change <id> [--committed]

Arquivos em <product>/reviews/<change>/, fora de openspec/: o próximo revisor não lê o parecer anterior.
O hash cobre proposal.md, design.md e specs/**/*.md. tasks.md fica fora porque muda a cada task
concluída: task nova que altere comportamento continua sendo julgamento da sessão e do revisor.

Exit 0: gravou / há DoR válido. 1: recusado / não há (motivo na saída). 2: não deu para verificar —
nunca é aprovação. Isto evita erro, não má-fé: a dispensa registra a frase do fundador, não a autentica.
"""
import argparse
import datetime
import hashlib
import re
import subprocess
import sys
from pathlib import Path

MAX_BYTES = 200_000
SLUG = re.compile(r"[a-z0-9]+(-[a-z0-9]+)*")
VERDICT = re.compile(r"[*_`#\s]*VEREDITO:[*_`\s]*(NOT READY|READY)[*_`.\s]*")
TRACK = re.compile(r"Trilha:?\*{0,2}:?\s*(Full|Fast)\b")
REQUIRED = {"review": ("round", "reviewer", "verdict"), "waiver": ("reviewer", "quote", "reason"),
            "carry": ("from_hash", "changed", "reason")}


class Refused(Exception):
    """Pedido recusado ou DoR inválido: exit 1."""


class Unverifiable(Exception):
    """Não dá para saber: exit 2."""


def one_line(text, name):
    text = " ".join((text or "").split())
    if not text:
        raise Refused(f"--{name} não pode ser vazio")
    return text


def git(repo, *args):
    p = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True)
    if p.returncode:
        raise Unverifiable(f"git {args[0]} falhou em {repo}: {p.stderr.strip()}")
    return p.stdout.strip()


class Log:
    def __init__(self, product, change):
        if not SLUG.fullmatch(change):
            raise Unverifiable(f"change-id inválido: {change}")
        self.product, self.change = Path(product), change
        self.spec = self.product / "openspec" / "changes" / change
        self.dir = self.product / "reviews" / change
        if not (self.spec / "proposal.md").is_file():
            raise Unverifiable(f"{self.spec}/proposal.md não existe")
        files = [self.spec / n for n in ("proposal.md", "design.md")] + sorted((self.spec / "specs").rglob("*.md"))
        self.files = {f.relative_to(self.spec).as_posix(): hashlib.sha256(f.read_bytes()).hexdigest()
                      for f in files if f.is_file()}
        self.hash = hashlib.sha256("\n".join(f"{n}\0{h}" for n, h in self.files.items()).encode()).hexdigest()
        self.records = self.load()

    def load(self):
        records = []
        for path in sorted(self.dir.glob("*.md")) if self.dir.is_dir() else []:
            head = path.read_text(encoding="utf-8").split("\n---\n", 1)[0].split("\n")
            r = dict(line.split(": ", 1) for line in head[1:] if ": " in line)
            needed = ("seq", "change", "gate", "kind", *REQUIRED.get(r.get("kind"), ("kind válido",)))
            if head[0] != "---" or any(not r.get(k) for k in needed) or r["change"] != self.change:
                raise Unverifiable(f"registro ilegível: {path}")
            try:
                r["seq"], r["round"] = int(r["seq"]), int(r.get("round", 0))
            except ValueError:
                raise Unverifiable(f"registro ilegível: {path}")
            if r["gate"] == "dor" and not r.get("spec_hash"):
                raise Unverifiable(f"registro sem spec_hash: {path}")
            r["path"] = path
            records.append(r)
        return sorted(records, key=lambda r: r["seq"])

    def dor(self, kind):
        return [r for r in self.records if r["gate"] == "dor" and r["kind"] == kind]

    def write(self, stem, header, body=""):
        seq = max((r["seq"] for r in self.records), default=0) + 1
        header = {"seq": seq, "change": self.change, **header, "date": datetime.date.today().isoformat()}
        text = "---\n" + "".join(f"{k}: {v}\n" for k, v in header.items()) + "---\n" + body
        self.dir.mkdir(parents=True, exist_ok=True)
        n = 1
        while True:
            path = self.dir / (f"{stem}.md" if n == 1 else f"{stem}-{n}.md")
            try:
                with open(path, "x", encoding="utf-8") as fh:  # nunca sobrescreve
                    fh.write(text)
                return path
            except FileExistsError:
                n += 1

    def spec_header(self):
        return {"spec_hash": self.hash, "spec_files": " ".join(f"{n}={h[:12]}" for n, h in self.files.items())}

    def chain(self, start):
        """[start, hash de onde ele foi levado por carry, ...]"""
        hashes, carries = [start], []
        while True:
            c = next((c for c in reversed(self.dor("carry")) if c["spec_hash"] == hashes[-1]), None)
            if not c or c["from_hash"] in hashes:
                return hashes, carries
            hashes.append(c["from_hash"])
            carries.append(c)

    def evaluate(self, start):
        """(motivos para não valer, observações)"""
        hashes, carries = self.chain(start)
        reviews = [r for r in self.dor("review") if r["spec_hash"] in hashes]
        if not reviews:
            return ["nenhum parecer de DoR para o conteúdo atual da spec"], []
        waivers, why, used = self.dor("waiver"), [], []
        last = max(r["round"] for r in reviews)

        def waived(reviewer, after=0, any_content=False):
            w = next((w for w in reversed(waivers) if w["reviewer"] == reviewer and w["seq"] > after
                      and (any_content or w["spec_hash"] in hashes)), None)
            if w and w not in used:
                used.append(w)
            return bool(w)

        for r in reviews:
            # vale a última rodada de cada revisor: quem reprovou não some por faltar na rodada seguinte
            newest = max(x["round"] for x in reviews if x["reviewer"] == r["reviewer"])
            if r["round"] == newest and r["verdict"] != "READY" and not waived(r["reviewer"], after=r["seq"]):
                why.append(f"rodada {newest}: {r['reviewer']} deu {r['verdict']} ({r['path'].name})")
        if not any(r["round"] == last and r["reviewer"] == "spec-reviewer" for r in reviews) \
                and not waived("spec-reviewer"):
            why.append(f"rodada {last}: falta o parecer do spec-reviewer")
        # A ausência do modelo cruzado é dispensada para a change; um NOT READY, só para o conteúdo revisado.
        # `sonnet` é o fallback do fundador (28/12/2026): mesma família do autor, roda quando o Codex não
        # está acessível e o gate o aceita, mas fica registrado como observação. `kimi` segue aceito só
        # para registro feito antes de 28/12/2026 (assinatura cancelada).
        if not any(r["reviewer"] in ("codex", "kimi", "sonnet") for r in reviews) and not waived("codex", any_content=True):
            why.append("falta o parecer do Codex (ou do fallback Sonnet), ou a dispensa do Codex")
        fallback_note = []
        if not any(r["reviewer"] in ("codex", "kimi") for r in reviews) \
                and any(r["reviewer"] == "sonnet" for r in reviews):
            fallback_note = ["modelo cruzado não rodou: gate satisfeito pelo fallback Sonnet "
                             "(mesma família do autor, não é modelo cruzado)"]
        track = TRACK.search((self.spec / "proposal.md").read_text(encoding="utf-8"))
        if not track or track.group(1) == "Full":
            first = min(r["round"] for r in self.dor("review"))
            passes = sum(r["round"] == first and r["reviewer"] == "spec-reviewer" for r in self.dor("review"))
            if passes < 2 and not waived("spec-reviewer"):
                why.append(f"trilha {'Full' if track else 'não identificada (conta como Full)'}: "
                           f"a primeira rodada pede 2 pareceres do spec-reviewer, há {passes}")
        notes = [f"dispensa de {w['reviewer']} em {w.get('date')}: \"{w['quote']}\" — {w['reason']}" for w in used]
        notes += [f"edição após o READY ({c['changed']}): {c['reason']}" for c in carries]
        notes += fallback_note
        return why, notes


def record(log, a):
    if not SLUG.fullmatch(a.reviewer):
        raise Refused(f"revisor inválido: {a.reviewer}")
    raw = sys.stdin.buffer.read() if a.file == "-" else Path(a.file).read_bytes()
    if len(raw) > MAX_BYTES:
        raise Refused(f"parecer com {len(raw)} bytes (máximo {MAX_BYTES}): grave só a mensagem final do revisor")
    body = raw.decode("utf-8").strip()
    lines = body.splitlines()
    m = VERDICT.fullmatch(lines[-1]) if lines else None
    if not body or (a.gate == "dor" and not m):
        raise Refused("a última linha do parecer precisa ser `VEREDITO: READY` ou `VEREDITO: NOT READY`")
    header = {"gate": a.gate, "kind": "review", "round": a.round, "reviewer": a.reviewer,
              "verdict": m.group(1) if m else "não informado"}
    if a.gate == "dor":
        rounds = {r["round"]: r["spec_hash"] for r in log.dor("review")}
        last = max(rounds, default=0)
        if not (1 <= a.round <= last + 1):
            raise Refused(f"rodada {a.round} fora de sequência: a última é {last}")
        if a.round <= last and rounds.get(a.round) != log.hash:
            raise Refused(f"a rodada {a.round} revisou outro conteúdo: use --round {last + 1}")
        header.update(log.spec_header())
        header["commit"] = git(log.product, "log", "-1", "--format=%h", "--", str(log.spec.resolve())) or "sem commit"
    else:
        if a.round < 1 or not re.fullmatch(r"[0-9a-f]{7,40}", a.commit or ""):
            raise Refused("no gate qa, --round >= 1 e --commit <sha do código revisado> são obrigatórios")
        header["commit"] = a.commit
    return log.write(f"{a.gate}-r{a.round}-{a.reviewer}", header, body + "\n")


def waive(log, a):
    if not SLUG.fullmatch(a.reviewer):
        raise Refused(f"revisor inválido: {a.reviewer}")
    return log.write(f"dor-waiver-{a.reviewer}", {
        "gate": "dor", "kind": "waiver", "reviewer": a.reviewer, "quote": one_line(a.quote, "quote"),
        "reason": one_line(a.reason, "reason"), **log.spec_header()})


def carry(log, a):
    reason = one_line(a.reason, "reason")
    if not log.evaluate(log.hash)[0]:
        raise Refused("o DoR já vale para o conteúdo atual: não há o que declarar")
    if any(r["spec_hash"] == log.hash for r in log.dor("review")):
        raise Refused("há parecer sobre o conteúdo atual: carry não substitui veredito")
    # o mais recente, não o último READY: carry não pula por cima de um NOT READY posterior
    base = max((r for r in log.dor("review") + log.dor("carry")), key=lambda r: r["seq"], default=None)
    if not base or log.evaluate(base["spec_hash"])[0]:
        raise Refused("não há DoR válido imediatamente anterior para levar adiante")
    old = dict(p.rsplit("=", 1) for p in base.get("spec_files", "").split())
    new = {n: h[:12] for n, h in log.files.items()}
    changed = ", ".join(n for n in sorted(old.keys() | new.keys()) if old.get(n) != new.get(n))
    return log.write("dor-carry", {"gate": "dor", "kind": "carry", "from_hash": base["spec_hash"],
                                   "changed": changed, "reason": reason, **log.spec_header()})


def check(log, a):
    why, notes = log.evaluate(log.hash)
    if a.committed and log.dir.is_dir():
        pending = git(log.product, "status", "--porcelain", "--ignored", "--", str(log.dir.resolve()))
        if pending:
            why.append("registros não commitados:\n" + pending)
    for n in notes:
        print(f"obs: {n}")
    if why:
        raise Refused("DoR não vale para a spec atual:\n- " + "\n- ".join(why))
    return f"DoR válido (conteúdo {log.hash[:12]})"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    cmds = {}
    for name in ("record", "waive", "carry", "check"):
        cmds[name] = sub.add_parser(name)
        cmds[name].add_argument("--product", required=True)
        cmds[name].add_argument("--change", required=True)
    cmds["record"].add_argument("--gate", required=True, choices=("dor", "qa"))
    cmds["record"].add_argument("--round", required=True, type=int)
    cmds["record"].add_argument("--reviewer", required=True)
    cmds["record"].add_argument("--file", required=True)
    cmds["record"].add_argument("--commit")
    for opt in ("reviewer", "quote", "reason"):
        cmds["waive"].add_argument(f"--{opt}", required=True)
    cmds["carry"].add_argument("--reason", required=True)
    cmds["check"].add_argument("--committed", action="store_true")
    a = ap.parse_args()
    try:
        print({"record": record, "waive": waive, "carry": carry, "check": check}[a.cmd](Log(a.product, a.change), a))
        return 0
    except Refused as exc:
        print(f"[review-log] {exc}", file=sys.stderr)
        return 1
    except (Unverifiable, OSError, UnicodeDecodeError) as exc:
        print(f"[review-log] não deu para verificar: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
