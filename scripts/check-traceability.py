#!/usr/bin/env python3
"""Verifica a rastreabilidade Iniciativa -> Change declarada nos `proposal.md` do OpenSpec.

Uma change declara, em qualquer ponto do proposal, um campo por linha:

    **Iniciativa:** INI-03, INI-07        (ou: nenhuma — <justificativa>)
    **Gaps:** GAP-101, GAP-102            (ou: nenhum)
    **Decisões:** <referências>           (opcional, texto livre)
    **Evidências:** <referências>         (opcional, texto livre)
    **Origem:** <change-pai>              (só em change nascida de um split)

Os IDs são conferidos contra o portfólio G5: iniciativas em `G5-01*.md`, gaps e a iniciativa de
cada gap em `G5-02*.md`. Change <-> iniciativa e change <-> gap são muitos-para-muitos; gap ->
iniciativa segue o G5 (um gap, uma iniciativa). Nada aqui encerra gap nem altera o G5.

Uso:
    check-traceability.py --openspec <dir> --g5 <dir> [--require <change-id> ...]
    check-traceability.py --openspec <dir> --g5 <dir> --query GAP-101

Sem `--require`, só as changes que declaram `**Iniciativa:**` são validadas (o acervo anterior à
regra não tem o campo). `--require` exige o campo na change citada.
Saída: 0 = válido; 1 = referência inválida; 2 = não foi possível verificar (G5 ou OpenSpec ausente).
"""
import argparse
import re
import sys
from pathlib import Path

FIELD = re.compile(r"^\*\*(Iniciativa|Gaps|Decisões|Evidências|Origem):\*\*[ \t]*(.*)$", re.M)
INI = re.compile(r"INI-\d{2}")
GAP = re.compile(r"GAP-\d{3}")
GAP_ROW = re.compile(r"^\|\s*`?(GAP-\d{3})`?\s*\|\s*`?(INI-\d{2})`?\s*\|", re.M)
NONE = re.compile(r"nenhuma?\b[\s—–:-]*(.*)", re.I | re.S)
ARCHIVE_PREFIX = re.compile(r"^\d{4}-\d{2}-\d{2}-")


def unverifiable(msg):
    print(f"[traceability] não foi possível verificar: {msg}", file=sys.stderr)
    sys.exit(2)


def load_g5(g5):
    registers = sorted(g5.glob("G5-01*.md"))
    matrices = sorted(g5.glob("G5-02*.md"))
    if not registers or not matrices:
        unverifiable(f"G5-01 e G5-02 não encontrados em {g5}")
    initiatives = set(INI.findall(registers[0].read_text()))
    rows = set(GAP_ROW.findall(matrices[0].read_text()))
    gap_initiative = dict(rows)
    if len(gap_initiative) != len(rows):  # um gap pertence a UMA iniciativa; conflito não se escolhe
        twice = sorted({g for g, _ in rows if sum(1 for x, _ in rows if x == g) > 1})
        unverifiable(f"G5-02 associa o mesmo gap a mais de uma iniciativa: {', '.join(twice)}")
    if not initiatives or not gap_initiative:
        unverifiable(f"portfólio G5 em {g5} sem iniciativas ou sem matriz de gaps legível")
    return initiatives, gap_initiative


def load_changes(openspec):
    """{change-id: (estado, campos)} das changes ativas e arquivadas."""
    root = openspec / "changes"
    if not root.is_dir():
        unverifiable(f"{root} não existe")
    changes = {}
    for proposal in sorted(root.glob("*/proposal.md")):
        if proposal.parent.name != "archive":
            changes[proposal.parent.name] = ("ativa", dict(FIELD.findall(proposal.read_text())))
    for proposal in sorted(root.glob("archive/*/*/proposal.md")):
        change_id = ARCHIVE_PREFIX.sub("", proposal.parent.name)
        changes.setdefault(change_id, ("arquivada", dict(FIELD.findall(proposal.read_text()))))
    return changes


def ids(pattern, value):
    """(ids válidos, pedaços que não são um ID) de uma lista separada por vírgula."""
    parts = [p.strip().strip("`") for p in value.split(",") if p.strip()]
    return [p for p in parts if pattern.fullmatch(p)], [p for p in parts if not pattern.fullmatch(p)]


def declared(fields):
    """(iniciativas, gaps) declarados, ignorando o que for inválido."""
    initiatives = ids(INI, fields.get("Iniciativa", ""))[0]
    gaps = ids(GAP, fields.get("Gaps", ""))[0]
    return set(initiatives), set(gaps)


def validate(change_id, fields, changes, initiatives, gap_initiative):
    errors = []
    value = fields["Iniciativa"].strip()
    none = NONE.fullmatch(value)
    if none:
        if len(none.group(1).strip()) < 10:
            errors.append("`Iniciativa: nenhuma` exige justificativa (ex.: `nenhuma — manutenção de CI`)")
        own_initiatives = set()
    else:
        valid, invalid = ids(INI, value)
        errors += [f"iniciativa mal formada: {p!r}" for p in invalid]
        errors += [f"iniciativa inexistente no G5: {i}" for i in valid if i not in initiatives]
        if not valid and not invalid:
            errors.append("`Iniciativa` vazia")
        own_initiatives = set(valid)

    gaps_value = fields.get("Gaps", "").strip()
    gaps_none = bool(NONE.fullmatch(gaps_value))
    own_gaps = set()
    if none:
        if gaps_value and not gaps_none:
            errors.append("change sem iniciativa não pode declarar gaps")
    elif not gaps_value:
        errors.append("falta `**Gaps:**` (liste os gaps cobertos ou escreva `nenhum`)")
    elif not gaps_none:
        valid, invalid = ids(GAP, gaps_value)
        errors += [f"gap mal formado: {p!r}" for p in invalid]
        for gap in valid:
            if gap not in gap_initiative:
                errors.append(f"gap inexistente no G5: {gap}")
            elif gap_initiative[gap] not in own_initiatives:
                errors.append(f"{gap} pertence a {gap_initiative[gap]}, que não está em `Iniciativa`")
        own_gaps = set(valid)

    parent_id = fields.get("Origem", "").strip().strip("`")
    if parent_id:
        if parent_id not in changes:
            errors.append(f"change de origem inexistente: {parent_id}")
        else:
            parent_fields = changes[parent_id][1]
            extra = sorted(own_gaps - declared(parent_fields)[1])
            if extra and "Gaps" not in parent_fields:
                errors.append(f"a origem {parent_id} não declara `**Gaps:**` — declare lá antes de "
                              f"herdar {', '.join(extra)}")
            elif extra:
                errors.append(f"gaps fora da change de origem {parent_id}: {', '.join(extra)}")
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--openspec", required=True, type=Path)
    parser.add_argument("--g5", required=True, type=Path)
    parser.add_argument("--require", nargs="*", default=[], metavar="CHANGE_ID")
    parser.add_argument("--query", metavar="ID")
    args = parser.parse_args()

    initiatives, gap_initiative = load_g5(args.g5)
    changes = load_changes(args.openspec)

    if args.query:
        hits = [(cid, state) for cid, (state, fields) in sorted(changes.items())
                if args.query in set().union(*declared(fields))]
        for cid, state in hits:
            print(f"{state}\t{cid}")
        if not hits:
            print(f"[traceability] nenhuma change declara {args.query}", file=sys.stderr)
        return 0

    failed = False
    for cid in args.require:
        if cid not in changes:
            print(f"[traceability] {cid}: change não encontrada", file=sys.stderr)
            failed = True
        elif "Iniciativa" not in changes[cid][1]:
            print(f"[traceability] {cid}: falta `**Iniciativa:**` no proposal.md", file=sys.stderr)
            failed = True
    for cid, (state, fields) in sorted(changes.items()):
        if "Iniciativa" not in fields:
            continue
        for error in validate(cid, fields, changes, initiatives, gap_initiative):
            print(f"[traceability] {cid} ({state}): {error}", file=sys.stderr)
            failed = True
    if failed:
        return 1
    print("[traceability] ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
