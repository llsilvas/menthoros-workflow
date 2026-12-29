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

# ---- git-guard: interpretação por segmento (R10-ENG-001) ----
# Cenário: app/ (principal em develop, branch feat/x), wt/ (worktree de app em feat/y),
# menthoros-product/ (master-only, em master) e out/ (fora de qualquer repo).
# $1=comando (REPO, WT e PROD viram paths) $2=cwd da sessão (main|wt|prod|out) -> exit code.
# O processo do hook roda sempre em out/: o repo alvo vem do "cwd" do JSON ou do próprio comando.
sguard(){
  local t r w p o json rc
  t="$(mktemp -d)"; r="$t/app"; w="$t/wt"; p="$t/menthoros-product"; o="$t/out"; mkdir -p "$r" "$p" "$o"
  for d in "$r" "$p"; do
    git -C "$d" init -q; git -C "$d" config user.email t@t; git -C "$d" config user.name t
    git -C "$d" commit -q --allow-empty -m init
  done
  git -C "$r" branch -m develop; git -C "$r" branch feat/x; git -C "$r" worktree add -q "$w" -b feat/y 2>/dev/null
  mkdir -p "$w/sub"; git -C "$p" branch -m master
  json="$(python3 -c 'import json,sys
c,r,w,p,o,where=sys.argv[1:7]
c=c.replace("REPO",r).replace("WT",w).replace("PROD",p)
print(json.dumps({"tool_input":{"command":c},"cwd":{"main":r,"wt":w,"prod":p,"out":o}[where]}))' "$1" "$r" "$w" "$p" "$o" "$2")"
  ( cd "$o" && printf '%s' "$json" | bash "$HOOKS/git-guard.sh" >/dev/null 2>&1 ); rc=$?
  rm -rf "$t"; echo $rc
}
sexpect(){ local got; got="$(sguard "$2" "$3")"; [ "$got" = "$4" ] && ok "$1" || ko "$1" "$got" "$4"; }

echo "git-guard — bypasses conhecidos: must BLOCK (exit 2):"
sexpect "R10-1 commit -n"                      "git commit -n -m x"                              wt   2
sexpect "commit -nm (cluster)"                 "git commit -nm x"                                wt   2
sexpect "N9 commit --no-verif (abreviado)"     "git commit --no-verif -m x"                      wt   2
sexpect "push --no-verify"                     "git push --no-verify origin feat/y"              wt   2
sexpect "R10-2 push refspec para develop"      "git push origin feat/y:develop"                  wt   2
sexpect "push HEAD:main"                       "git push origin HEAD:main"                       wt   2
sexpect "push refs/heads/develop"              "git push origin feat/y:refs/heads/develop"       wt   2
sexpect "push sem refspec em develop"          "git push"                                        main 2
sexpect "R10-3 force-with-lease develop"       "git push --force-with-lease origin develop"      wt   2
sexpect "R10-4 -c core.hooksPath"              "git -c core.hooksPath=/dev/null commit -m x"     wt   2
sexpect "N1 push +refspec"                     "git push origin +develop"                        wt   2
sexpect "N2 -C push --force develop"           "git -C REPO push --force origin develop"         out  2
sexpect "N3 -C reset --hard"                   "git -C REPO reset --hard HEAD~1"                 out  2
sexpect "N4 subshell cd + commit em develop"   "(cd REPO && git commit -m x)"                    out  2
sexpect "N5 pushd + commit em develop"         "pushd REPO && git commit -m x"                   out  2
sexpect "N6 cd; cd + commit em develop"        "cd WT && cd REPO && git commit -m x"             out  2
sexpect "N7 GIT_DIR/GIT_WORK_TREE inline"      "GIT_DIR=REPO/.git GIT_WORK_TREE=REPO git commit -m x" out 2
sexpect "N8 force-with-lease em master (product)" "git push --force-with-lease"                  prod 2
sexpect "C1 cd + commit em develop"            "cd REPO && git commit -m x"                      out  2
sexpect "C2 -C commit em develop"              "git -C REPO commit -m x"                         out  2
sexpect "push --delete develop"                "git push origin --delete develop"                wt   2
sexpect "push :develop (deleção)"              "git push origin :develop"                        wt   2
sexpect "variável + -C commit em develop"      'D=REPO; git -C "$D" commit -m x'                 out  2
sexpect "bash -c com commit em develop"        "bash -c 'cd REPO && git commit -m x'"            out  2
sexpect "quebra de linha separa comandos"      $'git status\ngit commit -m x'                    main 2
sexpect "reset --hard depois de aspas com ;"   'git commit -m "a; b" && git reset --hard'        wt   2
sexpect "checkout develop && commit"           "git checkout develop && git commit -m x"         wt   2
sexpect "pull sem --ff-only em develop"        "git pull origin develop"                         main 2
sexpect "pull de outra branch em develop"      "git pull --ff-only origin feat/x"                main 2
sexpect "pull de outra branch em master (product)" "git pull origin docs/x"                      prod 2
sexpect "merge em master (product)"            "git merge docs/x"                                prod 2
# achados da revisão independente (C001-1 a C001-8)
sexpect "C001-1 separador entre aspas não corta" 'git commit -m ";" --no-verify'                 wt   2
sexpect "C001-2 <<EOF entre aspas não é heredoc" $'echo \'<<EOF\'\ngit reset --hard\nEOF'         wt   2
sexpect "C001-2 heredoc vazio"                 $'cat <<\'EOF\'\nEOF\ngit reset --hard\nEOF'       wt   2
sexpect "C001-10 fd antes do redirecionamento" "2>/dev/null git reset --hard"                    wt   2
sexpect "C001-10 fd &> antes do comando"       "&>/dev/null git reset --hard"                    wt   2
sexpect "C001-11 delimitador com aspas parciais" $'cat <<E\'OF\'\nEOF\ngit reset --hard'          wt   2
sexpect "C001-11 delimitador com barra"        $'cat <<\\EOF\nEOF\ngit reset --hard'             wt   2
sexpect "C001-12 dry-run negado depois"        "git push --dry-run --no-dry-run --force origin develop" wt 2
sexpect "C001-12 --tags negado em develop"     "git push --tags --no-tags"                       main 2
sexpect "C001-13 fd antes do heredoc"          $'0<<\'EOF\' git commit -F - --no-verify\nmensagem\nEOF' wt 2
sexpect "C001-14 dry-run por último vale"      "git push --no-dry-run --dry-run --force origin develop" wt 0
sexpect "C001-14 --tags por último vale"       "git push --no-tags --tags"                       main 0
sexpect "C001-3 command -- git"                "command -- git commit -m x"                      main 2
sexpect "C001-3 env -i git"                    "env -i git commit -m x"                          main 2
sexpect "C001-3 if/then"                       "if true; then git commit -m x; fi"               main 2
sexpect "C001-3 sudo -u usuário"               "sudo -u dev git commit -m x"                     main 2
sexpect "C001-4 -c anexado (hooksPath)"        "git -ccore.hooksPath=/dev/null commit -m x"      wt   2
sexpect "C001-4 -C anexado"                    "git -CREPO commit -m x"                          out  2
sexpect "C001-5 push --force +: (matching)"    "git push --force origin +:"                      main 2
sexpect "C001-5 push : (matching)"             "git push origin :"                               main 2
sexpect "C001-6 push --del master (product)"   "git push --del origin master"                    prod 2
sexpect "C001-7 --ff-only anulado por --no-ff" "git pull --ff-only --no-ff --no-rebase origin develop" main 2
sexpect "pull --ff-only --rebase em develop"   "git pull --ff-only --rebase origin develop"      main 2
sexpect "C001-8 checkout main && cd sub && commit" "git checkout main && cd sub && git commit -m x" wt 2
sexpect "reset --har (abreviado)"              "git reset --har HEAD~1"                          wt   2

echo "git-guard — falsos positivos conhecidos: must ALLOW (exit 0):"
sexpect "FP1 grep da string --no-verify"       "grep -n -- '--no-verify' hooks/git-guard.sh"     out  0
sexpect "FP2 push -f de branch com main no nome" "git push -f origin feat/main-menu"             wt   0
sexpect "FP3 mensagem de commit cita a flag"   "git commit -m 'docs: nunca usar --no-verify'"    wt   0
sexpect "mensagem de commit cita reset --hard" "git commit -m 'nao rodar git reset --hard'"      wt   0
sexpect "FP4 push + rm -f main.log"            "git push -u origin feat/y && rm -f main.log"     wt   0
sexpect "FP5 push -n (dry-run)"                "git push -n origin feat/y"                       wt   0
sexpect "push --dry-run --force develop"       "git push --dry-run --force origin develop"       wt   0
sexpect "merge -n (no-stat) em feature"        "git merge -n develop"                            wt   0
sexpect "merge-base em develop (leitura)"      "git merge-base HEAD feat/x"                      main 0
sexpect "merge --abort em develop"             "git merge --abort"                               main 0
sexpect "C3 commit em master (product)"        "git commit -m x -- a.md"                         prod 0
sexpect "C4 commit no worktree"                "git commit -m x"                                 wt   0
sexpect "push em master (product)"             "git push origin master"                          prod 0
sexpect "pull em master (product)"             "git pull --no-rebase origin master"              prod 0
sexpect "pull --ff-only em develop"            "git pull --ff-only origin develop"               main 0
sexpect "-C pull --ff-only em develop"         "git -C REPO pull --ff-only origin develop"       out  0
sexpect "force-with-lease em feature"          "git push --force-with-lease origin feat/y"       wt   0
sexpect "echo git commit (não é git)"          "echo git commit -m x"                            main 0
sexpect "aspas com && git reset --hard dentro" 'git commit -m "a && git reset --hard"'           wt   0
sexpect "heredoc com texto de git"             $'cat > /dev/null <<\'EOF\'\ngit reset --hard\nit\'s\nEOF' out 0
sexpect "log --grep da flag"                   "git log --grep=--no-verify"                      main 0
sexpect "commit -m com valor iniciado por -n"  "git commit -m -n"                                wt   0
sexpect "-C com variável desconhecida (leitura)" 'git -C "$NAO_DEFINIDA_X" status'               out  0
sexpect "C001-9 push --tags em develop"        "git push --tags"                                 main 0
sexpect "C001-9 redirecionamento não é refspec" "git push origin HEAD:topic > main"              wt   0
sexpect "2>&1 e pipe depois do git"            "git status 2>&1 | head -3"                       main 0
sexpect "push : em master (product)"           "git push origin :"                               prod 0
sexpect "heredoc python com aspas e git no corpo" $'python3 - <<\'EOF\'\nprint("git reset --hard; it\'s")\nEOF' out 0
sexpect "mensagem via \$(cat <<EOF) cita reset" $'git commit -m "$(cat <<\'EOF\'\nnao usar git reset --hard\nEOF\n)"' wt 0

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
# R10-ENG-016: um .env sem a chave não encerra a busca — a chave do .env de cima é achada (65 = passou
# da checagem de chave e parou por falta de diff; 69 seria "chave não encontrada").
d="$(mktemp -d)"; mkdir -p "$d/repo"; echo 'OUTRA=1' > "$d/repo/.env"; echo 'DEEPSEEK_API_KEY="k"' > "$d/.env"
qexpect "key only in upper .env -> found"   "$(dsreview review --cwd "$d/repo")"           65
qexpect "inner .env without key, no upper -> missing key" "$(rm "$d/.env"; dsreview review --cwd "$d/repo")" 69
# R10-ENG-015: modo spec lê arquivos em vez de diff; sem insumo a saída não é 0.
echo 'DEEPSEEK_API_KEY=k' > "$d/.env"
qexpect "spec without path -> nothing to review"  "$(dsreview spec --cwd "$d/repo")"        65
qexpect "spec with empty dir -> nothing to review" "$(dsreview spec . --cwd "$d/repo")"      65
qexpect "spec flag typo -> usage error"      "$(dsreview spec --nope --cwd "$d/repo")"      64
qexpect "path outside spec mode -> usage error" "$(dsreview review x --cwd "$d/repo")"      64
rm -rf "$d"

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

# ---- roi-ledger — prometido x entregue, lido 30 dias depois (A9) ----
echo "roi-ledger — prometido x entregue:"
rl(){ # $1=dir|arquivo, resto=args -> "<exit>|<stdout em uma linha>"
  local t="$1" out rc; shift
  out="$(python3 "$SCRIPTS/roi-ledger.py" "$t" "$@" 2>/dev/null | tr '\n\t' ';;')"; rc=${PIPESTATUS[0]}
  echo "$rc|$out"
}
rld="$(mktemp -d)"
mkdir -p "$rld/due" "$rld/ok" "$rld/futuro" "$rld/sem"
printf '# Tasks\n## ROI ledger\n- prometido: ganhar tempo\n- metrica: sem metrica mensuravel\n- ler_em: 2026-12-01\n- entregue:\n' > "$rld/due/tasks.md"
printf '# Tasks\n## ROI ledger\n- prometido: cortar timeout\n- metrica: p95\n- ler_em: 2026-11-01\n- entregue: p95 caiu\n' > "$rld/ok/tasks.md"
printf '# Tasks\n## ROI ledger\n- prometido: convite\n- metrica: sem metrica mensuravel\n- ler_em: 2027-01-27\n- entregue:\n' > "$rld/futuro/tasks.md"
printf '# Tasks\n- [ ] 1.1 A\n' > "$rld/sem/tasks.md"
qexpect "dir com uma vencida -> 1"            "$(rl "$rld" --today 2026-12-28 | cut -d'|' -f1)" 1
qexpect "dir lista DUE e OK, ignora futuro"   "$(rl "$rld" --today 2026-12-28 | cut -d'|' -f2)" "DUE;due;2026-12-01;ganhar tempo;OK;ok;2026-11-01;cortar timeout;vencidos sem leitura: 1;"
qexpect "tasks.md vencido -> 1"               "$(rl "$rld/due/tasks.md" --today 2026-12-28 | cut -d'|' -f1)" 1
qexpect "tasks.md com entregue -> 0"          "$(rl "$rld/ok/tasks.md" --today 2026-12-28 | cut -d'|' -f1)" 0
qexpect "tasks.md futuro -> 0 (WAIT)"         "$(rl "$rld/futuro/tasks.md" --today 2026-12-28 | cut -d'|' -f1)" 0
qexpect "tasks.md sem bloco -> 3"             "$(rl "$rld/sem/tasks.md" --today 2026-12-28 | cut -d'|' -f1)" 3
qexpect "arquivo ausente -> 2"                "$(rl /nao/existe/tasks.md | cut -d'|' -f1)" 2
rm -rf "$rld"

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

# ---- review-log — pareceres gravados e veredito preso ao conteúdo da spec (R10-ENG-017/019) ----
echo "review-log — pareceres e veredito do DoR:"
rfix(){ # $1=Full|Fast -> ecoa um menthoros-product com a change `chg` commitada
  local t; t="$(newrepo master)"
  mkdir -p "$t/openspec/changes/chg/specs/cap"
  printf '# P\n\n**Tamanho:** M · **Trilha:** %s (motivo)\n' "$1" > "$t/openspec/changes/chg/proposal.md"
  echo d > "$t/openspec/changes/chg/design.md"; echo s > "$t/openspec/changes/chg/specs/cap/spec.md"
  echo '- [ ] 1.1 A' > "$t/openspec/changes/chg/tasks.md"
  git -C "$t" add . && git -C "$t" commit -q -m spec
  echo "$t"
}
rl(){ # $1=raiz $2=subcomando, resto=args -> exit code
  local t="$1" c="$2"; shift 2
  python3 "$SCRIPTS/review-log.py" "$c" --product "$t" --change chg "$@" >/dev/null 2>&1; echo $?
}
rrec(){ # $1=raiz $2=rodada $3=revisor $4=última linha do parecer -> exit code
  printf 'achado em a.java:1\n\n%s\n' "$4" | python3 "$SCRIPTS/review-log.py" record --product "$1" --change chg \
    --gate dor --round "$2" --reviewer "$3" --file - >/dev/null 2>&1; echo $?
}
rout(){ python3 "$SCRIPTS/review-log.py" check --product "$1" --change chg 2>&1; }
R="VEREDITO: READY"; N="VEREDITO: NOT READY"

t="$(rfix Fast)"
qexpect "sem registro -> 1"                                    "$(rl "$t" check)" 1
qexpect "record grava"                                         "$(rrec "$t" 1 spec-reviewer "$N")" 0
qexpect "CA1 última rodada NOT READY -> 1"                     "$(rl "$t" check)" 1
qexpect "carry sem READY anterior é recusado"                  "$(rl "$t" carry --reason x)" 1
echo v2 >> "$t/openspec/changes/chg/proposal.md"
qexpect "rodada nova com READY do spec-reviewer"               "$(rrec "$t" 2 spec-reviewer "$R")" 0
qexpect "Codex sem parecer nem dispensa -> 1"                  "$(rl "$t" check)" 1
qexpect "record do Codex"                                      "$(rrec "$t" 2 codex "$R")" 0
qexpect "CA2 READY dos dois no conteúdo atual -> 0"            "$(rl "$t" check)" 0
echo '- [x] 1.1 A' > "$t/openspec/changes/chg/tasks.md"
qexpect "CA3 edição só em tasks.md continua válida"            "$(rl "$t" check)" 0
echo x > "$t/openspec/changes/chg/specs/.DS_Store"
qexpect "arquivo que não é .md em specs/ não invalida"         "$(rl "$t" check)" 0
qexpect "CA10 registro não commitado: --committed -> 1"        "$(rl "$t" check --committed)" 1
git -C "$t" add reviews && git -C "$t" commit -q -m reviews
qexpect "CA10 registro commitado: --committed -> 0"            "$(rl "$t" check --committed)" 0
git -C "$t" commit -q --amend -m "outro SHA, mesmo conteúdo"
qexpect "CA5 commit reescrito, mesmo conteúdo -> 0"            "$(rl "$t" check)" 0
cp "$t/openspec/changes/chg/design.md" "$t/d.bak"
for f in proposal.md design.md specs/cap/spec.md; do
  cp "$t/openspec/changes/chg/$f" "$t/f.bak"; echo mudou >> "$t/openspec/changes/chg/$f"
  qexpect "CA4 edição em $f invalida -> 1"                     "$(rl "$t" check)" 1
  cp "$t/f.bak" "$t/openspec/changes/chg/$f"
done
rm "$t/openspec/changes/chg/design.md"
qexpect "CA4 remover design.md invalida -> 1"                  "$(rl "$t" check)" 1
cp "$t/d.bak" "$t/openspec/changes/chg/design.md"
echo typo >> "$t/openspec/changes/chg/design.md"
qexpect "carry exige motivo"                                   "$(rl "$t" carry --reason ' ')" 1
qexpect "carry sobre READY válido"                             "$(rl "$t" carry --reason 'erro de digitação')" 0
qexpect "CA4 com carry -> 0"                                   "$(rl "$t" check)" 0
qexpect "carry lista o arquivo alterado e aparece no check"    "$(rout "$t" | grep -c 'design.md')" 1
echo typo2 >> "$t/openspec/changes/chg/proposal.md"
qexpect "edição depois do carry invalida de novo"              "$(rl "$t" check)" 1
qexpect "carry encadeado"                                      "$(rl "$t" carry --reason 'outro ajuste')" 0
qexpect "carry encadeado -> 0"                                 "$(rl "$t" check)" 0
qexpect "parecer NOT READY sobre o conteúdo levado por carry"  "$(rrec "$t" 3 spec-reviewer "$N")" 0
qexpect "rodada nova vence o carry -> 1"                       "$(rl "$t" check)" 1
rm -rf "$t"

t="$(rfix Full)"
rrec "$t" 1 spec-reviewer "$R" >/dev/null; rrec "$t" 1 codex "$R" >/dev/null
qexpect "CA7 Full com um só parecer na 1ª rodada -> 1"         "$(rl "$t" check)" 1
rrec "$t" 1 spec-reviewer "$N" >/dev/null
qexpect "CA6 dois pareceres, um NOT READY -> 1"                "$(rl "$t" check)" 1
qexpect "record não sobrescreve: três arquivos"                "$(ls "$t/reviews/chg" | wc -l | tr -d ' ')" 3
echo v2 >> "$t/openspec/changes/chg/proposal.md"
qexpect "rodada antiga com outro conteúdo é recusada"          "$(rrec "$t" 1 spec-reviewer "$R")" 1
qexpect "rodada que pula número é recusada"                    "$(rrec "$t" 3 spec-reviewer "$R")" 1
rrec "$t" 2 spec-reviewer "$R" >/dev/null
qexpect "READY do Codex não passa para conteúdo novo -> 1"     "$(rl "$t" check)" 1
qexpect "dispensa exige a frase do fundador"                   "$(rl "$t" waive --reviewer codex --quote '' --reason cota)" 1
qexpect "dispensa do Codex"                                    "$(rl "$t" waive --reviewer codex --quote 'pode dispensar' --reason cota)" 0
qexpect "CA8 Codex dispensado -> 0"                            "$(rl "$t" check)" 0
qexpect "CA8 a dispensa aparece na saída"                      "$(rout "$t" | grep -c 'pode dispensar')" 1
rrec "$t" 2 codex "$N" >/dev/null
qexpect "dispensa anterior não anula NOT READY do Codex -> 1"  "$(rl "$t" check)" 1
rl "$t" waive --reviewer codex --quote 'segue assim' --reason 'achado aceito' >/dev/null
qexpect "dispensa posterior ao NOT READY, mesmo conteúdo -> 0" "$(rl "$t" check)" 0
echo v3 >> "$t/openspec/changes/chg/proposal.md"; rrec "$t" 3 spec-reviewer "$N" >/dev/null
rl "$t" waive --reviewer spec-reviewer --quote 'aceito o risco' --reason r >/dev/null
qexpect "NOT READY dispensado para este conteúdo -> 0"         "$(rl "$t" check)" 0
echo v4 >> "$t/openspec/changes/chg/proposal.md"; rrec "$t" 4 spec-reviewer "$N" >/dev/null
qexpect "dispensa do spec-reviewer não vale para outro conteúdo" "$(rl "$t" check)" 1
rm -rf "$t"

t="$(rfix Fast)"
rrec "$t" 1 spec-reviewer "$R" >/dev/null; rrec "$t" 1 codex "$N" >/dev/null; rrec "$t" 2 spec-reviewer "$R" >/dev/null
qexpect "NOT READY do Codex não some numa rodada sem ele -> 1" "$(rl "$t" check)" 1
rrec "$t" 2 codex "$R" >/dev/null
qexpect "o Codex revê o mesmo conteúdo e aprova -> 0"          "$(rl "$t" check)" 0
rm -rf "$t"

t="$(rfix Fast)"
rrec "$t" 1 spec-reviewer "$R" >/dev/null; rrec "$t" 1 kimi "$R" >/dev/null
qexpect "Kimi vale como modelo cruzado -> 0"                   "$(rl "$t" check)" 0
rrec "$t" 1 kimi "$N" >/dev/null
qexpect "NOT READY do Kimi barra -> 1"                         "$(rl "$t" check)" 1
rm -rf "$t"

t="$(rfix Fast)"
rrec "$t" 1 spec-reviewer "$R" >/dev/null; rrec "$t" 1 sonnet "$R" >/dev/null
qexpect "fallback Sonnet satisfaz o gate do DoR -> 0"          "$(rl "$t" check)" 0
qexpect "fallback Sonnet sai como observação"                  "$(rout "$t" | grep -c 'fallback Sonnet')" 1
rrec "$t" 1 sonnet "$N" >/dev/null
qexpect "NOT READY do fallback Sonnet barra -> 1"              "$(rl "$t" check)" 1
rm -rf "$t"

t="$(rfix Fast)"
qexpect "CA9 parecer sem VEREDITO é recusado"                  "$(rrec "$t" 1 spec-reviewer 'parece bom')" 1
qexpect "CA9 veredito fora da última linha é recusado"         "$(rrec "$t" 1 spec-reviewer "$R
obs")" 1
qexpect "CA9 nada foi gravado"                                 "$([ -e "$t/reviews" ] && echo existe || echo nada)" nada
qexpect "veredito em negrito é aceito"                         "$(rrec "$t" 1 spec-reviewer '**VEREDITO: READY**')" 0
qexpect "revisor com caminho no nome é recusado"               "$(rrec "$t" 1 ../x "$R")" 1
qexpect "change inexistente -> 2" "$(python3 "$SCRIPTS/review-log.py" check --product "$t" --change nada >/dev/null 2>&1; echo $?)" 2
qexpect "change-id com caminho -> 2" "$(python3 "$SCRIPTS/review-log.py" check --product "$t" --change ../chg >/dev/null 2>&1; echo $?)" 2
echo lixo > "$t/reviews/chg/dor-r9-codex.md"
qexpect "CA12 registro ilegível não é sucesso -> 2"            "$(rl "$t" check)" 2
rm "$t/reviews/chg/dor-r9-codex.md"
python3 -c 'print("x"*300000);print("VEREDITO: READY")' > "$t/big"
qexpect "parecer gigante (log inteiro) é recusado"             "$(rl "$t" record --gate dor --round 1 --reviewer codex --file "$t/big")" 1
echo 'Critical: nada' > "$t/qa.md"
qexpect "qa exige o commit do código"                          "$(rl "$t" record --gate qa --round 1 --reviewer code-reviewer --file "$t/qa.md")" 1
qexpect "qa grava sem linha de veredito"                       "$(rl "$t" record --gate qa --round 1 --reviewer code-reviewer --commit abc1234 --file "$t/qa.md")" 0
rl "$t" waive --reviewer codex --quote ok --reason cota >/dev/null
qexpect "registro de qa não interfere no DoR -> 0"             "$(rl "$t" check)" 0
echo '# sem trilha' > "$t/openspec/changes/chg/proposal.md"
rrec "$t" 2 spec-reviewer "$R" >/dev/null
qexpect "trilha não identificada conta como Full -> 1"         "$(rl "$t" check)" 1
rm -rf "$t"

# ---- kimi-review: preflight, isolated copy and final message (fake CLI, no network) ----
d="$(mktemp -d)"; kr="$(newrepo develop)"
printf 'a\n' > "$kr/a.txt"; echo 'S=1' > "$kr/.env"
git -C "$kr" add -A; git -C "$kr" commit -q -m base
git -C "$kr" checkout -q -b feat; printf 'b\n' > "$kr/a.txt"
cat > "$d/kimi" <<'FAKE'
#!/usr/bin/env bash
[ -n "${FAIL:-}" ] && exit 1
[ -n "${PROMPT_OUT:-}" ] && printf '%s' "${!#}" > "$PROMPT_OUT"
seen="env=$(find . -name '.env*' | wc -l | tr -d ' ') code=$(cat code-1/a.txt) diff=$(grep -c '^+b' diff.patch 2>/dev/null) spec=$(ls spec 2>/dev/null)"
printf '{"role":"assistant","content":"rascunho"}\n{"role":"assistant","content":"%s\\nVEREDITO: READY"}\n' "$seen"
FAKE
chmod +x "$d/kimi"; echo p > "$d/proposal.md"
kreview(){ KIMI_BIN="$d/kimi" bash "$SCRIPTS/kimi-review.sh" "$@" 2>/dev/null; }

echo "kimi-review — preflight and isolated copy:"
qexpect "unknown mode -> usage error"       "$(kreview bogus >/dev/null; echo $?)"                     64
qexpect "flag without value -> usage error" "$(kreview review --cwd >/dev/null; echo $?)"              64
qexpect "missing cwd -> not found"          "$(kreview review --cwd "$d/nope" >/dev/null; echo $?)"    66
qexpect "CLI missing -> 69"                 "$(KIMI_BIN="$d/nope" bash "$SCRIPTS/kimi-review.sh" review --cwd "$kr" >/dev/null 2>&1; echo $?)" 69
qexpect "review: uncommitted change, no .env, final message only" "$(kreview review --cwd "$kr")" "env=0 code=b diff=1 spec=
VEREDITO: READY"
qexpect "spec: change files plus code at HEAD" "$(kreview spec "$d/proposal.md" --cwd "$kr")" "env=0 code=a diff= spec=proposal.md
VEREDITO: READY"
rule(){ PROMPT_OUT="$d/prompt" kreview "$@" >/dev/null; grep -c 'NOT READY only when there is at least one Critical or Major' "$d/prompt"; }
qexpect "spec prompt carries the spec-reviewer severity rule" "$(rule spec "$d/proposal.md" --cwd "$kr")" 1
qexpect "review prompt does not"                              "$(rule review --cwd "$kr")" 0
qexpect "Kimi failure -> not reviewed"      "$(FAIL=1 kreview review --cwd "$kr" >/dev/null; echo $?)" 1
qexpect "spec without path -> nothing"      "$(kreview spec --cwd "$kr" >/dev/null; echo $?)"          65
git -C "$kr" checkout -q a.txt
qexpect "no diff -> nothing to review"      "$(kreview review --cwd "$kr" >/dev/null; echo $?)"        65
rm -rf "$d" "$kr"

# ---- plugin manifest — must be loadable (regression guard for the 1.8.2 fallback bug) ----
echo "plugin manifest — must be valid & loadable:"
python3 "$(dirname "$0")/validate-manifests.py" >/dev/null 2>&1
manifests_rc=$?
qexpect "hooks.json/plugin.json/marketplace.json valid" "$manifests_rc" 0

echo
echo "==== $pass passed, $fail failed ===="
[ "$fail" -eq 0 ]
