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
  ( cd "$1" && CLAUDE_PROJECT_DIR="$1" PATH="${2:-$PATH}" bash "$HOOKS/qa-gate.sh" </dev/null >/dev/null 2>&1 )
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

# ---- qa-gate: fluxo de worktree (R10-ENG-002) ----
# Workspace sem git na raiz, como o real: CLAUDE_PROJECT_DIR aponta para a raiz e o repo da change
# é um worktree em .worktrees/<repo>-<change>. O hook recebe o cwd da sessão no JSON do Stop.
# qws <stack...> -> cria o workspace e ecoa a raiz. Cada stack (backend|front) vira um clone com
# origin, base em develop e um worktree em feat/chg com uma alteração de src/ JÁ COMMITADA.
qws(){
  local t s o m w; t="$(mktemp -d)"; mkdir -p "$t/.worktrees" "$t/bin" "$t/origins" "$t/apps"
  for s in "$@"; do
    o="$t/origins/$s.git"; m="$t/apps/$s"; w="$t/.worktrees/$s-chg"
    git init -q --bare "$o"; git init -q "$m"
    git -C "$m" config user.email t@t; git -C "$m" config user.name t
    mkdir -p "$m/src"; echo a > "$m/src/a"; echo doc > "$m/README.md"
    if [ "$s" = backend ]; then touch "$m/pom.xml"; printf '#!/bin/sh\nexec "$QA_STUB"\n' > "$m/mvnw"; chmod +x "$m/mvnw"
    else echo '{}' > "$m/package.json"; fi
    git -C "$m" add . && git -C "$m" commit -q -m base && git -C "$m" branch -m develop
    git -C "$m" remote add origin "$o" && git -C "$m" push -q origin develop
    git -C "$m" remote set-head origin develop
    git -C "$m" worktree add -q "$w" -b feat/chg
    echo changed >> "$w/src/a"; git -C "$w" commit -q -am checkpoint
  done
  printf '#!/bin/sh\nexit 0\n' > "$t/bin/ok"; printf '#!/bin/sh\nexit 1\n' > "$t/bin/ko"; chmod +x "$t/bin/ok" "$t/bin/ko"
  echo "$t"
}
# qstop <raiz> <cwd> <ok|ko> [stop_hook_active] [ok|ko do npm] -> exit code.
# ok|ko é o resultado dos testes stubados (mvnw e npm; o 5º argumento separa o do npm).
qstop(){
  local t="$1" json; mkdir -p "$t/stub"; ln -sf "$t/bin/${5:-$3}" "$t/stub/npm"
  json="$(python3 -c 'import json,sys;print(json.dumps({"cwd":sys.argv[1],"stop_hook_active":sys.argv[2]=="true"}))' "$2" "${4:-false}")"
  ( cd "$t" && printf '%s' "$json" | CLAUDE_PROJECT_DIR="$t" QA_STUB="$t/bin/$3" PATH="$t/stub:$PATH" bash "$HOOKS/qa-gate.sh" >/dev/null 2>&1 )
  echo $?
}

echo "qa-gate — worktree, checkpoint e cache:"
t="$(qws backend)"; w="$t/.worktrees/backend-chg"
qexpect "raiz sem git + checkpoint commitado + teste quebrado -> 2" "$(qstop "$t" "$w" ko)" 2
qexpect "mesmo cenário com teste verde -> 0"                         "$(qstop "$t" "$w" ok)" 0
qexpect "cwd na raiz (fora de repo) -> 0, nada a verificar"          "$(qstop "$t" "$t" ko)" 0
qexpect "hook recursivo (stop_hook_active) não bloqueia de novo -> 1" "$(echo x >> "$w/src/a"; qstop "$t" "$w" ko true)" 1
rm -rf "$t"

t="$(qws front)"; w="$t/.worktrees/front-chg"
qexpect "front verde grava o cache -> 0"                 "$(qstop "$t" "$w" ok)" 0
qexpect "cache válido: mesmo estado não roda de novo -> 0" "$(qstop "$t" "$w" ko)" 0
echo more >> "$w/src/a"
qexpect "cache invalidado por alteração em src -> 2"     "$(qstop "$t" "$w" ko)" 2
qexpect "falha não vira cache de aprovação -> 2"         "$(qstop "$t" "$w" ko)" 2
git -C "$w" checkout -q -- src/a; echo n > "$w/src/novo.ts"
qexpect "arquivo novo não rastreado -> 2"                "$(qstop "$t" "$w" ko)" 2
rm "$w/src/novo.ts"; echo '{"x":1}' > "$w/package.json"
qexpect "só configuração alterada (package.json) -> 2"   "$(qstop "$t" "$w" ko)" 2
rm -rf "$t"

t="$(qws front)"; w="$t/.worktrees/front-chg"
git -C "$w" reset -q --soft HEAD~1 && git -C "$w" checkout -q HEAD -- src/a 2>/dev/null; git -C "$w" reset -q
echo doc2 >> "$w/README.md"
qexpect "só documentação alterada -> 0, sem rodar"       "$(qstop "$t" "$w" ko)" 0
git -C "$t/apps/front" remote set-head origin --delete
qexpect "baseline indisponível não é sucesso -> 1"       "$(qstop "$t" "$w" ko)" 1
rm -rf "$t"

t="$(qws backend front)"
qexpect "multi-repo: irmão da mesma change quebrado -> 2" "$(qstop "$t" "$t/.worktrees/backend-chg" ok false ko)" 2
qexpect "multi-repo: os dois verdes -> 0"                 "$(qstop "$t" "$t/.worktrees/backend-chg" ok)" 0
rm -rf "$t"

# Achados da revisão Codex (C002-1..4) e prazo interno.
t="$(qws backend)"; w="$t/.worktrees/backend-chg"; m="$t/apps/backend"
qexpect "C002-1 aprova o estado inicial -> 0" "$(qstop "$t" "$w" ok)" 0
echo b > "$m/src/b"; git -C "$m" add src/b; git -C "$m" commit -q -m outra; git -C "$m" push -q origin develop
git -C "$w" rebase -q develop
qexpect "C002-1 mesmo patch sobre outra base roda de novo -> 2" "$(qstop "$t" "$w" ko)" 2
rm -rf "$t"

t="$(qws backend)"; w="$t/.worktrees/backend-chg"
echo um > "$w/src/é.java"
qexpect "C002-2 arquivo novo com acento, verde -> 0"            "$(qstop "$t" "$w" ok)" 0
echo dois > "$w/src/é.java"
qexpect "C002-2 conteúdo do arquivo com acento mudou -> 2"      "$(qstop "$t" "$w" ko)" 2
rm -rf "$t"

t="$(mktemp -d)"; mkdir -p "$t/bin" "$t/r/src"; printf '#!/bin/sh\nexit 0\n' > "$t/bin/ok"; chmod +x "$t/bin/ok"
git init -q "$t/r"; touch "$t/r/pom.xml"; echo a > "$t/r/src/a"; git -C "$t/r" add .
qexpect "C002-3 erro do git não é 'nada mudou' -> 1"            "$(qstop "$t" "$t/r" ok)" 1
rm -rf "$t"

t="$(qws backend)"; w="$t/.worktrees/backend-chg"
printf '#!/bin/sh\necho durante >> src/a\nexit 0\n' > "$t/bin/mut"; chmod +x "$t/bin/mut"
qexpect "C002-9 árvore muda durante o teste: inconclusivo -> 1" "$(qstop "$t" "$w" mut)" 1
git -C "$w" checkout -q -- src/a
qexpect "C002-4 estado anterior não ficou aprovado -> 2"        "$(qstop "$t" "$w" ko)" 2
printf '#!/bin/sh\nsleep 5\n' > "$t/bin/lento"; chmod +x "$t/bin/lento"
git -C "$w" remote remove origin; echo x >> "$w/src/a"
qexpect "C002-8 sem origin: patch aprovado sobre HEAD A -> 0"    "$(qstop "$t" "$w" ok)" 0
echo z > "$w/src/z"; git -C "$w" add src/z; git -C "$w" commit -q -m z
qexpect "C002-8 sem origin: mesmo patch sobre HEAD B roda -> 2"  "$(qstop "$t" "$w" ko)" 2
qexpect "prazo interno estourado não é sucesso -> 1"            "$(QA_GATE_TIMEOUT=1 qstop "$t" "$w" lento)" 1
rm -rf "$t"

# Limites C002-5 e C002-7, verificados contra os repositórios reais.
t="$(qws backend)"; w="$t/.worktrees/backend-chg"
git -C "$w" revert --no-edit HEAD >/dev/null 2>&1   # árvore igual à da base: nada pendente
qexpect "C002-7 fixture: sem alteração pendente -> 0"              "$(qstop "$t" "$w" ko)" 0
mkdir -p "$w/src/main/resources/skills/x"; echo prompt > "$w/src/main/resources/skills/x/SKILL.md"
qexpect "C002-7 Markdown sob src/ é recurso de execução -> 2"    "$(qstop "$t" "$w" ko)" 2
rm -rf "$w/src/main"; echo nota > "$w/NOTAS.md"; mkdir -p "$w/docs"; echo x > "$w/docs/guia.md"
qexpect "C002-7 Markdown na raiz e em docs/ não roda teste -> 0" "$(qstop "$t" "$w" ko)" 0
rm -rf "$t"

t="$(qws backend front)"
git -C "$t/.worktrees/backend-chg" checkout -q --detach
qexpect "C002-5 cwd em HEAD destacado ainda acha o irmão -> 2"   "$(qstop "$t" "$t/.worktrees/backend-chg" ok false ko)" 2
git -C "$t/.worktrees/backend-chg" checkout -q feat/chg; git -C "$t/.worktrees/front-chg" checkout -q --detach
qexpect "C002-5 irmão em HEAD destacado é verificado -> 2"       "$(qstop "$t" "$t/.worktrees/backend-chg" ok false ko)" 2
rm -rf "$t"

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

# ---- plugin manifest — must be loadable (regression guard for the 1.8.2 fallback bug) ----
echo "plugin manifest — must be valid & loadable:"
python3 "$(dirname "$0")/validate-manifests.py" >/dev/null 2>&1
manifests_rc=$?
qexpect "hooks.json/plugin.json/marketplace.json valid" "$manifests_rc" 0

echo
echo "==== $pass passed, $fail failed ===="
[ "$fail" -eq 0 ]
