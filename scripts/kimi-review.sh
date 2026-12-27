#!/usr/bin/env bash
# Cross-model review via Kimi Code CLI — fallback for Codex in /change, /implement init and /qa.
#
# Usage:
#   kimi-review.sh review      --cwd <repo> [--base <ref>] [--max-words <n>]
#   kimi-review.sh adversarial --cwd <repo> [--base <ref>] [--max-words <n>]
#   kimi-review.sh spec <change-dir|file.md>... --cwd <repo> [--cwd <repo2>] [--base <ref>] [--max-words <n>]
#
# Kimi reads a throwaway copy of the tracked files (no .env*, no ignored files), with read-only tools.
# `review`/`adversarial` also get the diff from the merge base, uncommitted tracked changes included.
# `spec` gets the change directory as it is on disk plus the code of each --cwd at <base>.
# Stdout is the final message only, ready for review-log.py. Exit: 64 usage, 65 nothing to review,
# 66 cwd not found, 69 kimi not installed, 1 Kimi failed (auth, quota) or answered nothing.
#
# shortcut: Kimi can still Read any absolute path, so the copy is not a sandbox; move to an OS sandbox
# or a config deny rule if the reviewed content ever stops being our own.
set -uo pipefail

die(){ echo "[kimi-review] $2" >&2; exit "$1"; }
mode="${1:-}"; shift || true
case "$mode" in
  review|adversarial|spec) ;;
  *) die 64 "usage: kimi-review.sh <review|adversarial|spec> [<path>...] --cwd <repo> [--base <ref>] [--max-words <n>]" ;;
esac

base=""; max_words=350; repos=(); paths=()
while [ $# -gt 0 ]; do
  case "$1" in
    --base|--cwd|--max-words)
      [ $# -ge 2 ] || die 64 "$1 needs a value"
      case "$1" in --base) base="$2" ;; --cwd) repos+=("$2") ;; *) max_words="$2" ;; esac
      shift 2 ;;
    -*) die 64 "unknown arg: $1" ;;
    *) [ "$mode" = spec ] || die 64 "unknown arg: $1"; paths+=("$1"); shift ;;
  esac
done
[ ${#repos[@]} -gt 0 ] || repos=(.)
[ "$mode" = spec ] || [ ${#repos[@]} -eq 1 ] || die 64 "$mode takes a single --cwd"
[ "$mode" != spec ] || [ ${#paths[@]} -gt 0 ] || die 65 "no spec path given"

kimi="${KIMI_BIN:-$(command -v kimi || echo "$HOME/.kimi-code/bin/kimi")}"
[ -x "$kimi" ] || die 69 "Kimi CLI not found (install it or set KIMI_BIN)"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/work"

i=0
for repo in "${repos[@]}"; do
  [ -d "$repo" ] || die 66 "cwd not found: $repo"
  git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || die 66 "not a git repository: $repo"
  i=$((i+1))
  dest="$tmp/work/code-$i"
  mkdir "$dest"
  if [ "$mode" = spec ]; then
    ref="$base"
    if [ -z "$ref" ]; then
      ref=HEAD
      git -C "$repo" rev-parse -q --verify origin/develop >/dev/null && ref=origin/develop
    fi
  else
    merge_base="$(git -C "$repo" merge-base "${base:-develop}" HEAD)" || die 65 "base not found: ${base:-develop}"
    git -C "$repo" diff "$merge_base" -- . ':(exclude,glob)**/.env*' > "$tmp/work/diff.patch"
    [ -s "$tmp/work/diff.patch" ] || die 65 "no diff against '${base:-develop}'"
    [ -z "$(git -C "$repo" ls-files --others --exclude-standard)" ] \
      || echo "[kimi-review] untracked files are NOT reviewed; git add them first" >&2
    # stash create monta um commit com as mudanças não commitadas sem tocar na pilha de stash
    ref="$(git -C "$repo" stash create)"; ref="${ref:-HEAD}"
  fi
  git -C "$repo" archive "$ref" | tar -x -C "$dest" || die 65 "could not export '$ref' from $repo"
done

if [ "$mode" = spec ]; then
  mkdir "$tmp/work/spec"
  for p in "${paths[@]}"; do
    [ -e "$p" ] || die 65 "spec path not found: $p"
    cp -R "$p" "$tmp/work/spec/"
  done
fi
find "$tmp/work" -name '.env*' -prune -exec rm -rf {} +

case "$mode" in
  review) task="Second-opinion code review of diff.patch, independent of the Claude reviewers. Report only real, verifiable defects: correctness, security, multi-tenancy leaks, missed edge cases. List them as Critical / Important / Minor with file:line and a one-line fix." ;;
  adversarial) task="Adversarial pre-mortem of diff.patch, independent of the Claude author. Challenge approach and design, not style: what does it assume that might be false, how does it fail in production, what interaction was missed?" ;;
  spec) task="Adversarial review of the change spec under spec/, before any code is written for it. Check its premises against the existing code: which assumption is false or stale, which acceptance criterion is untestable or describes an unreachable flow, what dependency, risk or rollback is missing? List gaps as Critical / Major / Minor citing file and section." ;;
esac
prompt="$task The repository code is under code-*/: read it to confirm each finding and do not report what you did not check. Do not restate the input. Answer in PT-BR, at most $max_words words. The last line must be exactly 'VEREDITO: READY' or 'VEREDITO: NOT READY' (NOT READY only with at least one Critical, Important or Major finding)."

# A régua do DoR é a do spec-reviewer, lida de lá para não haver segunda cópia; sem ela o Kimi inflava.
if [ "$mode" = spec ]; then
  rule="$(awk '/^## /{on=($0=="## Severity and verdict")} on' "$(dirname "$0")/../agents/spec-reviewer.md")"
  [ -n "$rule" ] || die 1 "severity rule not found in agents/spec-reviewer.md: the review did NOT run"
  prompt="$prompt Before claiming that something is missing, quote what the spec says about it. Classify with this rule:

$rule"
fi

printf -- '---\nname: readonly-reviewer\ndescription: revisor somente leitura\ntools:\n  - Read\n  - Grep\n  - Glob\n---\n${base_prompt}\n' > "$tmp/agent.md"

(cd "$tmp/work" && "$kimi" --agent-file "$tmp/agent.md" -m "${KIMI_REVIEW_MODEL:-kimi-code/k3.1-pro}" \
  --output-format stream-json -p "$prompt") > "$tmp/out.jsonl" 2> "$tmp/err.log" \
  || { cat "$tmp/err.log" >&2; die 1 "Kimi failed: the review did NOT run"; }

python3 -I - "$tmp/out.jsonl" <<'PY' || die 1 "Kimi returned no final message: the review did NOT run"
import json, sys
last = ""
for line in open(sys.argv[1], encoding="utf-8"):
    try:
        m = json.loads(line)
    except ValueError:
        continue
    if m.get("role") == "assistant" and isinstance(m.get("content"), str) and m["content"].strip():
        last = m["content"].strip()
if not last:
    sys.exit(1)
print(last)
PY
