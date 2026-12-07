#!/usr/bin/env bash
# =============================================================================
# Test suite for menthoros-workflow hooks. Dependency-free: bash + git + python3.
# Run: bash tests/run.sh    (exit 0 = all green)
# =============================================================================
set -uo pipefail
HOOKS="$(cd "$(dirname "$0")/../hooks" && pwd)"
SCRIPTS="$(cd "$(dirname "$0")/../scripts" && pwd)"
pass=0; fail=0
ok(){ printf "  ok   %s\n" "$1"; pass=$((pass+1)); }
ko(){ printf "  FAIL %s (exit %s, want %s)\n" "$1" "$2" "$3"; fail=$((fail+1)); }

newrepo(){ # echoes a fresh temp git repo path on branch $1
  local d; d="$(mktemp -d)"
  git -C "$d" init -q
  git -C "$d" config user.email t@t; git -C "$d" config user.name t
  git -C "$d" commit -q --allow-empty -m init
  git -C "$d" branch -m "$1"
  echo "$d"
}

# ---- git-guard: feed a command via stdin JSON, return exit code ----
guard(){ # $1=command $2=branch -> exit code
  local d; d="$(newrepo "$2")"
  local json; json="$(python3 -c 'import json,sys;print(json.dumps({"tool_input":{"command":sys.argv[1]}}))' "$1")"
  ( cd "$d" && printf '%s' "$json" | bash "$HOOKS/git-guard.sh" >/dev/null 2>&1 )
  local rc=$?; rm -rf "$d"; echo $rc
}
gexpect(){ local got; got="$(guard "$2" "$3")"; [ "$got" = "$4" ] && ok "$1" || ko "$1" "$got" "$4"; }

echo "git-guard — must BLOCK (exit 2):"
gexpect "commit on develop"         "git commit -m x"                  develop   2
gexpect "commit on main"            "git commit -m x"                  main      2
gexpect "commit on master"         "git commit -m x"                  master    2
gexpect "force-push to develop"     "git push --force origin develop"  feature/x 2
gexpect "push -f to develop"        "git push -f origin develop"       feature/x 2
gexpect "force-push while on main"  "git push --force"                 main      2
gexpect "reset --hard"              "git reset --hard HEAD~1"          feature/x 2
gexpect "commit --no-verify"        "git commit -m x --no-verify"      feature/x 2
gexpect "merge local na develop (PR-only)" "git merge feature/x --no-ff -m m" develop   2

echo "git-guard — integração local na protegida (PR-only):"
gexpect "chained checkout develop + merge" "git checkout develop && git merge feature/x" feature/x 2

echo "git-guard — must ALLOW (exit 0):"
gexpect "status on develop"         "git status"                       develop   0
gexpect "commit on feature"         "git commit -m x"                  feature/x 0
gexpect "push feature (no force)"   "git push -u origin feature/x"     feature/x 0
gexpect "merge develop into feature (update)" "git merge develop" feature/x 0
gexpect "non-git command"           "./mvnw clean test"                develop   0
gexpect "git log"                   "git log --oneline"                main      0

# ---- git-guard: troca de branch no worktree principal de repo com develop ----
# $1=descrição $2=comando (REPO vira o path do repo) $3=modo $4=exit esperado
#   main  -> hook roda no worktree principal (em develop, com branch feat/x e src/a.java)
#   wt    -> hook roda num worktree secundário do mesmo repo
#   nodev -> repo sem develop (classe master-only: product, workflow, brain, infra)
#   out   -> hook roda fora de qualquer repo (o comando aponta o repo por cd/-C)
bguard(){
  local r w o json rc
  r="$(newrepo develop)"; mkdir -p "$r/src"; echo a > "$r/src/a.java"
  git -C "$r" add . && git -C "$r" commit -q -m s && git -C "$r" branch feat/x
  w="$(mktemp -d)/wt"; git -C "$r" worktree add -q "$w" -b feat/y 2>/dev/null
  o="$(mktemp -d)"
  if [ "$3" = nodev ]; then git -C "$r" branch -q -m develop master; fi
  git -C "$r" update-ref refs/remotes/origin/feat/rem HEAD
  # prefixo CWD: -> o JSON leva "cwd" = repo, como o harness manda; o processo do hook roda fora dele
  json="$(python3 -c 'import json,sys
c=sys.argv[1].replace("REPO",sys.argv[2]); d={"tool_input":{"command":c}}
if c.startswith("CWD:"): d={"tool_input":{"command":c[4:]},"cwd":sys.argv[2]}
print(json.dumps(d))' "$2" "$r")"
  case "$3" in wt) cd_to="$w" ;; out) cd_to="$o" ;; *) cd_to="$r" ;; esac
  ( cd "$cd_to" && printf '%s' "$json" | bash "$HOOKS/git-guard.sh" >/dev/null 2>&1 ); rc=$?
  rm -rf "$r" "$(dirname "$w")" "$o"; echo $rc
}
bexpect(){ local got; got="$(bguard "$1" "$2" "$3")"; [ "$got" = "$4" ] && ok "$1" || ko "$1" "$got" "$4"; }

echo "git-guard — troca de branch no principal: must BLOCK (exit 2):"
bexpect "checkout -b no principal"        "git checkout -b feat/z"                 main 2
bexpect "checkout -B no principal"        "git checkout -B feat/z"                 main 2
bexpect "checkout de branch no principal" "git checkout feat/x"                    main 2
bexpect "switch no principal"             "git switch feat/x"                      main 2
bexpect "switch -c no principal"          "git switch -c feat/z"                   main 2
bexpect "cd <repo> && checkout -b"        "cd REPO && git checkout -b feat/z"      out  2
bexpect "git -C <repo> checkout -b"       "git -C REPO checkout -b feat/z"         out  2
bexpect "git -c k=v checkout"             "git -c core.x=y checkout feat/x"        main 2
bexpect "git --no-pager checkout"         "git --no-pager checkout feat/x"         main 2
bexpect "flags combinadas -qb"            "git checkout -qb feat/z"                main 2
bexpect "branch só remota (DWIM)"         "git checkout feat/rem"                  main 2
bexpect "-C por segmento"                 "git -C /tmp status && git -C REPO checkout -b q" out 2
bexpect "git -C <repo> commit em develop" "git -C REPO commit -m x"                out  2
bexpect "cwd do JSON (hook fora do repo)" "CWD:git checkout -b feat/z"             out  2

echo "git-guard — troca de branch: must ALLOW (exit 0):"
bexpect "checkout -- arquivo"             "git checkout -- src/a.java"             main 0
bexpect "checkout ref -- arquivo"         "git checkout HEAD -- src/a.java"        main 0
bexpect "checkout arquivo sem --"         "git checkout src/a.java"                main 0
bexpect "restore"                         "git restore src/a.java"                 main 0
bexpect "checkout no worktree secundário" "git checkout feat/x"                    wt   0
bexpect "repo sem develop (master-only)"  "git checkout -b docs/x"                 nodev 0
bexpect "worktree add no principal"       "git worktree add ../w -b feat/z"        main 0
bexpect "-C por segmento (checkout fora)" "git -C REPO status && git -C /tmp checkout -b q" out 0

# ---- qa-gate: decision logic with stubbed mvnw/npm ----
qagate(){ # $1=projectdir -> exit code (PATH may be augmented by caller via $2)
  ( cd "$1" && CLAUDE_PROJECT_DIR="$1" PATH="${2:-$PATH}" bash "$HOOKS/qa-gate.sh" >/dev/null 2>&1 )
  echo $?
}
qexpect(){ [ "$2" = "$3" ] && ok "$1" || ko "$1" "$2" "$3"; }

echo "qa-gate — decision logic:"

# (a) no change in src/ -> exit 0 (skip)
d="$(newrepo main)"; mkdir -p "$d/src"; echo a > "$d/src/a"; git -C "$d" add .; git -C "$d" commit -q -m s
qexpect "skip when src unchanged" "$(qagate "$d")" 0; rm -rf "$d"

# (b) backend: pom.xml + changed src + mvnw stub
d="$(newrepo main)"; mkdir -p "$d/src"; echo a > "$d/src/a"; touch "$d/pom.xml"; git -C "$d" add .; git -C "$d" commit -q -m s
echo 'changed' >> "$d/src/a"   # unstaged change in src/
printf '#!/bin/sh\nexit 0\n' > "$d/mvnw"; chmod +x "$d/mvnw"
qexpect "backend tests pass -> 0" "$(qagate "$d")" 0
printf '#!/bin/sh\nexit 1\n' > "$d/mvnw"; chmod +x "$d/mvnw"
qexpect "backend tests fail -> 2" "$(qagate "$d")" 2; rm -rf "$d"

# (c) frontend: package.json + changed src + npm stub on PATH
d="$(newrepo main)"; mkdir -p "$d/src" "$d/bin"; echo a > "$d/src/a"; echo '{}' > "$d/package.json"; git -C "$d" add .; git -C "$d" commit -q -m s
echo 'changed' >> "$d/src/a"
printf '#!/bin/sh\nexit 0\n' > "$d/bin/npm"; chmod +x "$d/bin/npm"
qexpect "frontend checks pass -> 0" "$(qagate "$d" "$d/bin:$PATH")" 0
printf '#!/bin/sh\nexit 1\n' > "$d/bin/npm"; chmod +x "$d/bin/npm"
qexpect "frontend checks fail -> 2" "$(qagate "$d" "$d/bin:$PATH")" 2; rm -rf "$d"


# ---- migration-guard: destructive Flyway DDL on Edit|Write|MultiEdit ----
mguard(){ # $1=json $2=optional env assignment -> exit code
  if [ -n "${2:-}" ]; then
    printf '%s' "$1" | env "$2" bash "$HOOKS/migration-guard.sh" >/dev/null 2>&1
  else
    printf '%s' "$1" | bash "$HOOKS/migration-guard.sh" >/dev/null 2>&1
  fi
  echo $?
}
mwrite(){ python3 -c 'import json,sys;print(json.dumps({"tool_input":{"file_path":sys.argv[1],"content":sys.argv[2]}}))' "$1" "$2"; }
medit(){  python3 -c 'import json,sys;print(json.dumps({"tool_input":{"file_path":sys.argv[1],"new_string":sys.argv[2]}}))' "$1" "$2"; }
mmulti(){ python3 -c 'import json,sys;print(json.dumps({"tool_input":{"file_path":sys.argv[1],"edits":[{"new_string":sys.argv[2]}]}}))' "$1" "$2"; }
MIG="apps/menthoros-backend/src/main/resources/db/migration/V36__x.sql"

echo "migration-guard — must BLOCK (exit 2):"
qexpect "DROP TABLE (Write)"   "$(mguard "$(mwrite "$MIG" 'DROP TABLE tb_atleta;')")"       2
qexpect "TRUNCATE (Write)"     "$(mguard "$(mwrite "$MIG" 'TRUNCATE tb_treino;')")"         2
qexpect "DROP COLUMN (Edit)"   "$(mguard "$(medit  "$MIG" 'ALTER TABLE tb_x DROP COLUMN y;')")" 2
qexpect "destructive (MultiEdit)" "$(mguard "$(mmulti "$MIG" 'DROP TABLE z;')")"            2

echo "migration-guard — must ALLOW (exit 0):"
qexpect "CREATE TABLE migration"   "$(mguard "$(mwrite "$MIG" 'CREATE TABLE tb_new (id uuid);')")" 0
qexpect "DROP in non-migration"    "$(mguard "$(mwrite "src/Foo.java" 'DROP TABLE x;')")"   0
qexpect "destructive + override"   "$(mguard "$(mwrite "$MIG" 'DROP TABLE x;')" "MENTHOROS_ALLOW_DESTRUCTIVE_MIGRATION=1")" 0

# ---- deepseek-review: argument validation and preflight checks (no network) ----
dsreview(){ # $1..=args -> exit code (isolated from the real DEEPSEEK_API_KEY / any .env)
  ( unset DEEPSEEK_API_KEY; cd /tmp && bash "$SCRIPTS/deepseek-review.sh" "$@" >/dev/null 2>&1 )
  echo $?
}

echo "deepseek-review — argument/preflight validation:"
qexpect "no mode -> usage error"       "$(dsreview)"                                   64
qexpect "unknown mode -> usage error"  "$(dsreview bogus)"                              64
qexpect "unknown flag -> usage error"  "$(dsreview review --nope x)"                    64
qexpect "missing cwd -> not found"     "$(dsreview review --cwd /no/such/dir)"          66
d="$(mktemp -d)"; qexpect "no API key, no .env -> missing key" "$(dsreview review --cwd "$d")" 69; rm -rf "$d"

# ---- check-traceability: Iniciativa -> Change (R10-ENG-009) ----
# Portfólio G5 mínimo: INI-01 (GAP-001, GAP-002) e INI-02 (GAP-003). Cada caso monta um OpenSpec.
tfix(){ # ecoa a raiz; cria g5/ e openspec/changes/
  local t; t="$(mktemp -d)"; mkdir -p "$t/g5" "$t/openspec/changes/archive/2026-12"
  printf '| `INI-01` | a |\n| `INI-02` | b |\n' > "$t/g5/G5-01 Register.md"
  printf '| `GAP-001` | `INI-01` | x |\n| `GAP-002` | `INI-01` | x |\n| `GAP-003` | `INI-02` | x |\n' > "$t/g5/G5-02 Matrix.md"
  echo "$t"
}
tchange(){ # $1=raiz $2=caminho relativo a changes/ $3..=linhas do proposal
  local d="$1/openspec/changes/$2"; mkdir -p "$d"; shift 2; printf '%s\n' "# proposta" "$@" > "$d/proposal.md"
}
trace(){ # $1=raiz, resto=args -> exit code
  local t="$1"; shift
  python3 "$SCRIPTS/check-traceability.py" --openspec "$t/openspec" --g5 "$t/g5" "$@" >/dev/null 2>&1; echo $?
}

echo "check-traceability — Iniciativa -> Change:"
t="$(tfix)"
tchange "$t" valida        '**Tamanho:** S · **Trilha:** Fast' '' '**Iniciativa:** INI-01' '**Gaps:** GAP-001, GAP-002'
tchange "$t" duas-ini      '**Iniciativa:** INI-01, INI-02' '**Gaps:** GAP-002, GAP-003' '**Decisões:** R10-D25'
tchange "$t" sem-gap       '**Iniciativa:** INI-02' '**Gaps:** nenhum'
tchange "$t" manutencao    '**Iniciativa:** nenhuma — manutenção do CI, sem relação com o portfólio'
tchange "$t" legado        'sem campos de rastreabilidade'
tchange "$t" filha         '**Iniciativa:** INI-01' '**Gaps:** GAP-001' '**Origem:** valida'
tchange "$t" archive/2026-12/2026-12-01-antiga '**Iniciativa:** INI-01' '**Gaps:** GAP-001'
qexpect "acervo válido (N:M, split, sem iniciativa, legado) -> 0" "$(trace "$t")" 0
qexpect "--require em change com o campo -> 0"                  "$(trace "$t" --require valida)" 0
qexpect "--require em change legada sem o campo -> 1"           "$(trace "$t" --require legado)" 1
qexpect "--require em change inexistente -> 1"                  "$(trace "$t" --require nao-existe)" 1
got="$(python3 "$SCRIPTS/check-traceability.py" --openspec "$t/openspec" --g5 "$t/g5" --query GAP-001 2>/dev/null | sort | tr '\n\t' ' :')"
qexpect "consulta reversa GAP-001 acha ativas e arquivada" "$got" "arquivada:antiga ativa:filha ativa:valida "
got="$(python3 "$SCRIPTS/check-traceability.py" --openspec "$t/openspec" --g5 "$t/g5" --query INI-02 2>/dev/null | sort | tr '\n\t' ' :')"
qexpect "consulta reversa INI-02 (muitos-para-muitos)"     "$got" "ativa:duas-ini ativa:sem-gap "
rm -rf "$t"

tbad(){ # $1=descrição, resto=linhas do proposal de uma única change inválida -> espera exit 1
  local t d; t="$(tfix)"; d="$1"; shift
  tchange "$t" pai '**Iniciativa:** INI-01' '**Gaps:** GAP-001'
  tchange "$t" alvo "$@"
  qexpect "$d -> 1" "$(trace "$t")" 1; rm -rf "$t"
}
tbad "iniciativa inexistente"                 '**Iniciativa:** INI-99' '**Gaps:** nenhum'
tbad "iniciativa mal formada"                 '**Iniciativa:** INI-1' '**Gaps:** nenhum'
tbad "gap inexistente"                        '**Iniciativa:** INI-01' '**Gaps:** GAP-999'
tbad "gap de outra iniciativa"                '**Iniciativa:** INI-01' '**Gaps:** GAP-003'
tbad "iniciativa declarada sem o campo Gaps"  '**Iniciativa:** INI-01'
tbad "nenhuma sem justificativa"              '**Iniciativa:** nenhuma'
tbad "sem iniciativa mas com gaps"            '**Iniciativa:** nenhuma — manutenção de infraestrutura' '**Gaps:** GAP-001'
tbad "origem inexistente"                     '**Iniciativa:** INI-01' '**Gaps:** GAP-001' '**Origem:** sumiu'
tbad "filha com gap fora da origem"           '**Iniciativa:** INI-01' '**Gaps:** GAP-001, GAP-002' '**Origem:** pai'
t="$(tfix)"; tchange "$t" pai '**Iniciativa:** INI-01' '**Gaps:** nenhum'; tchange "$t" alvo '**Iniciativa:** INI-01' '**Gaps:** GAP-001' '**Origem:** pai'
qexpect "C009-1 filha com gap e origem sem gaps -> 1" "$(trace "$t")" 1; rm -rf "$t"
t="$(tfix)"; tchange "$t" pai 'legado, sem campos'; tchange "$t" alvo '**Iniciativa:** INI-01' '**Gaps:** GAP-001' '**Origem:** pai'
qexpect "C009-1 filha com gap e origem sem rastreabilidade -> 1" "$(trace "$t")" 1; rm -rf "$t"
t="$(tfix)"; printf '| `GAP-001` | `INI-02` | y |\n' >> "$t/g5/G5-02 Matrix.md"
qexpect "C009-2 gap em duas iniciativas no G5 -> 2" "$(trace "$t")" 2; rm -rf "$t"
t="$(tfix)"; rm "$t/g5/G5-02 Matrix.md"
qexpect "G5 ausente não é sucesso -> 2" "$(trace "$t")" 2; rm -rf "$t"

# ---- task-queue — pós-deploy fora da fila de implementação (R10-ENG-010) ----
echo "task-queue — validação pós-deploy fora da fila:"
tq(){ # $1=arquivo, resto=args -> "<exit>|<stdout em uma linha>"
  local f="$1" out rc; shift
  out="$(python3 "$SCRIPTS/task-queue.py" "$f" "$@" 2>/dev/null | tr '\n' ';')"; rc=${PIPESTATUS[0]}
  echo "$rc|$out"
}
tqf="$(mktemp)"
cat > "$tqf" <<'TASKS'
# Tasks

## 1. Backend
- [x] 1.1 Criar endpoint
- [ ] 1.2 Validar entrada
  - verify: ./mvnw clean test

```
- [ ] 9.9 exemplo dentro de bloco de código
```

## Validação pós-deploy
- [ ] 3.1 Smoke em testes — critério CA1, ambiente testes, componente backend
### Produção
- [ ] 3.2 Medir métrica em produção
- [x] 3.3 Conferir log

## 2. Frontend
* [ ] 2.1 Tela
TASKS
qexpect "fila de implementação ignora pós-deploy e bloco de código" "$(tq "$tqf")" "0|1.2 Validar entrada;2.1 Tela;"
qexpect "--post-deploy lista só os pendentes da seção"             "$(tq "$tqf" --post-deploy)" "0|3.1 Smoke em testes — critério CA1, ambiente testes, componente backend;3.2 Medir métrica em produção;"
qexpect "--summary conta os dois lados"                            "$(tq "$tqf" --summary)" "0|impl_pending=2 impl_total=3 post_pending=2 post_total=3;"
qexpect "--ready com task de implementação aberta -> 1"            "$(tq "$tqf" --ready | cut -d'|' -f1)" 1
qexpect "--task de implementação -> 0"                             "$(tq "$tqf" --task 1.2)" "0|implementation;"
qexpect "--task de pós-deploy -> 3 (não entra em /implement)"      "$(tq "$tqf" --task 3.2)" "3|post-deploy;"
qexpect "--task inexistente -> 1"                                  "$(tq "$tqf" --task 7.7 | cut -d'|' -f1)" 1
qexpect "--task não casa prefixo (1.2 não é 1.20)"                 "$(tq "$tqf" --task 1 | cut -d'|' -f1)" 1
qexpect "--archivable com implementação aberta -> 1"                "$(tq "$tqf" --archivable | cut -d'|' -f1)" 1
sed -i '' -e 's/- \[ \] 1.2/- [x] 1.2/' -e 's/\* \[ \] 2.1/* [x] 2.1/' "$tqf"
qexpect "--archivable com validação pós-deploy pendente -> 1"      "$(tq "$tqf" --archivable)" "1|validação pós-deploy pendente: 2;"
sed -i '' -e 's/- \[ \] 3.1/- [x] 3.1/' -e 's/- \[ \] 3.2/- [x] 3.2/' "$tqf"
qexpect "--archivable com tudo resolvido -> 0"                     "$(tq "$tqf" --archivable)" "0|"
sed -i '' -e 's/- \[x\] 3.1/- [ ] 3.1/' -e 's/- \[x\] 3.2/- [ ] 3.2/' "$tqf"
qexpect "--ready só com pós-deploy pendente -> 0"                  "$(tq "$tqf" --ready | cut -d'|' -f1)" 0
qexpect "fila vazia com pós-deploy pendente"                       "$(tq "$tqf")" "0|"
printf '# Tasks\n- [ ] 1.1 A\n## validacao pos-deploy\n- [ ] 2.1 B\n' > "$tqf"
qexpect "título fora do padrão não vira seção (não esconde task)"  "$(tq "$tqf")" "0|1.1 A;2.1 B;"
qexpect "arquivo ausente não é fila vazia -> 2"                    "$(tq /nao/existe/tasks.md | cut -d'|' -f1)" 2
printf '# Tasks\n- [ ] **1.1** A\n- [ ] `1.2` B\n## Validação pós-deploy\n~~~md\n## Exemplo de saída\n~~~\n````\n```\n## Outro\n````\n- [ ] **3.1** Smoke\n' > "$tqf"
qexpect "C010-1 título dentro de bloco ~~~ ou ```` não fecha a seção" "$(tq "$tqf" --task 3.1)" "3|post-deploy;"
qexpect "C010-2 id em negrito é achado"                           "$(tq "$tqf" --task 1.1)" "0|implementation;"
qexpect "C010-2 id entre crases é achado"                         "$(tq "$tqf" --task 1.2)" "0|implementation;"
rm -f "$tqf"

# ---- check-drift — Product e Brain antes de publicar (R10-ENG-011) ----
echo "check-drift — drift entre local, remoto, OpenSpec e Kanban:"
dfix(){ # ecoa a raiz: product/ e brain/ clonados de origins bare, change `chg` ativa com card em Fazendo
  local t r; t="$(mktemp -d)"
  for r in product brain; do
    git init -q --bare "$t/$r.git"; git init -q "$t/$r"
    git -C "$t/$r" config user.email t@t; git -C "$t/$r" config user.name t
    git -C "$t/$r" remote add origin "$t/$r.git"
  done
  mkdir -p "$t/product/openspec/changes/chg" "$t/product/openspec/changes/archive/2026-11/2026-11-30-velha" "$t/brain/10-Product"
  echo p > "$t/product/openspec/changes/chg/proposal.md"; echo p > "$t/product/openspec/changes/archive/2026-11/2026-11-30-velha/proposal.md"
  printf '## A Fazer\n\n## Fazendo\n- [ ] `chg` card\n\n## Feito\n' > "$t/brain/10-Product/Kanban - Menthoros.md"
  for r in product brain; do
    git -C "$t/$r" add . && git -C "$t/$r" commit -q -m base && git -C "$t/$r" branch -m master && git -C "$t/$r" push -q -u origin master
  done
  echo "$t"
}
drift(){ # $1=raiz, resto=args -> "<exit>|<CATEGORIA:repo ...>" (ordenado, sem repetição)
  local t="$1" out rc; shift
  out="$(python3 "$SCRIPTS/check-drift.py" --product "$t/product" --brain "$t/brain" "$@" 2>/dev/null)"; rc=$?
  echo "$rc|$(printf '%s\n' "$out" | awk -F'\t' 'NF>1{print $1":"$2}' | sort -u | tr '\n' ' ')"
}
dkanban(){ printf "$2" > "$1/brain/10-Product/Kanban - Menthoros.md"; git -C "$1/brain" commit -q -am kanban; git -C "$1/brain" push -q origin master; }
t="$(dfix)"
qexpect "tudo publicado e coerente -> 0"                    "$(drift "$t" --change chg)" "0|"
echo x >> "$t/product/openspec/changes/chg/proposal.md"
qexpect "arquivo alterado e não commitado -> LOCAL"         "$(drift "$t" --change chg)" "1|LOCAL_DIVERGENCE:product "
git -C "$t/product" commit -q -am local
qexpect "commit local não publicado -> UNPUBLISHED"         "$(drift "$t" --change chg)" "1|UNPUBLISHED:product "
got="$(python3 "$SCRIPTS/check-drift.py" --product "$t/product" --brain "$t/brain" 2>/dev/null | grep -c 'openspec/changes/chg/proposal.md')"
qexpect "UNPUBLISHED lista os arquivos do commit pendente"  "$got" 1
echo n > "$t/product/nota.txt"; git -C "$t/product" add nota.txt; git -C "$t/product" commit -q -m segundo
got="$(python3 "$SCRIPTS/check-drift.py" --product "$t/product" --brain "$t/brain" 2>/dev/null | cut -f3 | sed 's/^[0-9a-f]* //' | sort | tr '\n' ';')"
qexpect "C011-2 cada commit pendente com os seus arquivos" "$got" "t: local [openspec/changes/chg/proposal.md];t: segundo [nota.txt];"
git -C "$t/product" push -q origin master
git clone -q "$t/brain.git" "$t/outro"; git -C "$t/outro" config user.email o@o; git -C "$t/outro" config user.name o
echo y > "$t/outro/nota.md"; git -C "$t/outro" add nota.md; git -C "$t/outro" commit -q -m alheio; git -C "$t/outro" push -q origin master
before="$(git -C "$t/brain" rev-parse origin/master)"
qexpect "remoto à frente -> REMOTE"                         "$(drift "$t" --change chg)" "1|REMOTE_DIVERGENCE:brain "
qexpect "somente leitura: não faz fetch nem move ref"       "$(git -C "$t/brain" rev-parse origin/master)$(ls "$t/brain/.git/FETCH_HEAD" 2>/dev/null)" "$before"
git -C "$t/brain" pull -q --ff-only origin master
git -C "$t/product" remote set-url origin "$t/nao-existe.git"
qexpect "remoto inacessível não é sucesso -> 2"             "$(drift "$t" --change chg)" "2|SYNC_FAILURE:product "
git -C "$t/product" remote set-url origin "$t/product.git"
qexpect "change arquivada sem card -> 0 (ausência esperada)" "$(drift "$t" --change velha)" "0|CARD_ABSENT_EXPECTED:brain "
qexpect "change inexistente -> INCONSISTENCY"               "$(drift "$t" --change fantasma)" "1|INCONSISTENCY:product "
dkanban "$t" '## A Fazer\n\n## Fazendo\n- [ ] `velha` card\n\n## Feito\n- [x] `chg` card\n'
qexpect "arquivada com card em Fazendo -> INCONSISTENCY"    "$(drift "$t" --change velha)" "1|INCONSISTENCY:brain "
qexpect "ativa com card em Feito -> INCONSISTENCY"          "$(drift "$t" --change chg)" "1|INCONSISTENCY:brain "
dkanban "$t" '## A Fazer\n\n## Fazendo\n\n## Feito\n'
qexpect "ativa sem card -> INCONSISTENCY"                   "$(drift "$t" --change chg)" "1|INCONSISTENCY:brain "
rm -rf "$t"

# ---- plugin manifest — must be loadable (regression guard for the 1.8.2 fallback bug) ----
echo "plugin manifest — must be valid & loadable:"
python3 "$(dirname "$0")/validate-manifests.py" >/dev/null 2>&1
manifests_rc=$?
qexpect "hooks.json/plugin.json/marketplace.json valid" "$manifests_rc" 0

echo
echo "==== $pass passed, $fail failed ===="
[ "$fail" -eq 0 ]
