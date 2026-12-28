---
name: done
description: "Post-merge: record post-deploy validation, archive the OpenSpec change, update SPRINTS, clean up the branch"
category: workflow
argument-hint: "<change-id>"
---

Run AFTER the change's PR has been merged into `develop`. Closes the OpenSpec loop. Merged is not
validated: a change with a `## Validação pós-deploy` section is only archived once that section is
resolved. Run `/menthoros-workflow:done <change-id>` again to record a validation later.

1. Find the branch (`git branch --list '*/<change-id>'` locally, or `gh pr list --head` search if already
   deleted locally) and confirm the PR is merged — `gh pr view <branch> --json state -q .state` returns
   `MERGED`. A change that touches more than one repo has one PR per repo: check **every** one. If any
   is not merged, STOP.
1b. **Drift check — before editing Product or Brain.** Read-only (no fetch, no ref moved):
   `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/check-drift.py" --product <workspace>/menthoros-product --brain <workspace>/menthoros-brain --change <change-id>`
   It asks the remote itself (`ls-remote`); the local `origin/master` may be stale and proves nothing.
   One line per finding, `CATEGORY<TAB>repo<TAB>detail`:

   | Category | Means | What to do |
   |---|---|---|
   | `LOCAL_DIVERGENCE` | uncommitted or new file in the repo | Yours from this change: carry on. Not yours: another session is working there — leave it alone and never commit it (explicit paths only) |
   | `UNPUBLISHED` | local commit the remote does not have (author + files listed) | See "Publication" below |
   | `REMOTE_DIVERGENCE` | the remote has commits the local repo lacks | `git pull --ff-only origin master` first. If it refuses, STOP and report — no rebase, no merge, no force |
   | `SYNC_FAILURE` (exit `2`) | the remote did not answer, or the Kanban is unreadable | STOP: the remote state is unknown, not clean. On HTTP 401/403 do not look for another credential |
   | `CARD_ABSENT_EXPECTED` | archived change with no Kanban card | Informational, nothing to fix |
   | `INCONSISTENCY` | OpenSpec and Kanban disagree about the change | Report it and fix it only as part of this `done` (e.g. the card this command is about to move); anything else is the user's call |

   Exit `0` = no drift. Exit `1` is not a failure of this command: it is the list to resolve or report
   before writing.
2. In `menthoros-product`: update `tasks.md` (implemented vs deferred), then read
   `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/task-queue.py" <tasks.md> --summary` (exit `2` = unreadable,
   STOP) and set the change's state — one line `**Estado:** <STATE>` right under the
   `## Validação pós-deploy` heading (a change without that section goes straight to archiving):

   | State | Means | Evidence it needs |
   |---|---|---|
   | `ENGINEERING_COMPLETED` | every PR merged, `impl_pending=0` | step 1 |
   | `DEPLOYMENT_PENDING` | merged, not yet running in the environment the validation names | — |
   | `DEPLOYED` | running there | SHA or version observed **in the environment**, per component |
   | `VALIDATION_PENDING` | `post_pending>0` | — |
   | `VALIDATED` | `post_pending=0`, every item with its record | the records below |
   | `GAP_CLOSURE_PROPOSED` | validated and the proposal declares `**Gaps:**` | proposal sent to the founder |
   | `GAP_CLOSED` | the founder closed the gap in the G5 | the G5 entry — this command never sets it on its own |

   Never promote a state without its evidence: a merged PR is not a deploy, a deploy is not a validation,
   a validation is not a closed gap. `develop` deploys to the test environment and `main` to production
   — name which one.

   **Validation record** — under each item you mark `[x]`, indented:
   ```
   - [x] 3.1 Smoke do endpoint em testes
     - critério: CA1 · ambiente: testes · componente: backend
     - SHA ou versão: <sha observado no ambiente> · data: YYYY-MM-DD
     - resultado: <aprovado | reprovado> · evidência: <link, saída ou caminho>
     - responsável: <quem validou> · limitações: <o que não foi coberto, ou "nenhuma">
   ```
   Mark `[x]` only with a result you observed. A failed validation stays `[ ]` with its record.

   **Deferred validation** — the item stays `[ ]` and the state stays `VALIDATION_PENDING`:
   ```
   - [ ] 3.2 Medir a métrica em produção
     - adiada — motivo: <...> · responsável: <...> · prazo: YYYY-MM-DD
     - critério: <...> · evidência esperada: <...> · referência: <issue, decisão ou nota>
   ```

   Then decide the archive with `task-queue.py <tasks.md> --archivable` — not by reading the file:
   - exit `0` (nothing open, or no post-deploy section): archive — `openspec archive <change-id>` (or
     move to `changes/archive/YYYY-MM/YYYY-MM-DD-<change-id>/`).
   - exit `1`: **do not archive.** Engineering done and validation owed are two facts, and the archive
     is where the second one would be lost: the change stays in `changes/`, and its Kanban card stays in
     **📦 Mergeado — aguardando arquivamento** with the state, the open items and the next deadline in
     its description (no new column). Never write "concluída" for it — write "engenharia concluída ·
     validação pendente". Steps 3–4 still run: branch and worktree cleanup belong to the engineering.
   - exit `2`: `tasks.md` unreadable — STOP.
   A deferred item is still an open item: deferring changes the deadline, not the state. The only ways
   out of `VALIDATION_PENDING` are a recorded result or the user explicitly removing the item from
   `tasks.md` with the reason written in its place.
2b. **ROI ledger — prometido x entregue.** Closed is not proven: record what the change promised so the
   result can be read 30 days later. In `tasks.md`, after `## Validação pós-deploy` (or at the end when
   the change has none), add the block with that exact heading:

   ```
   ## ROI ledger
   - prometido: <uma linha, do Why/What Changes da proposal>
   - metrica: <nome e alvo, ou "sem metrica mensuravel">
   - ler_em: YYYY-MM-DD   (hoje + 30 dias)
   - entregue:
   ```

   Then read the queue:
   `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/roi-ledger.py" <workspace>/menthoros-product/openspec/changes`
   (exit `1` = at least one ledger due). For each `DUE` change, fill `entregue` with the measured value
   **and its source**, or `sem dado — <motivo>`; never estimate. A deferred reading keeps `entregue:`
   empty and moves `ler_em` forward with the reason written next to it. The ledger never blocks
   archiving: it is measured 30 days later, not at merge time.

3. Update the change's line in `openspec/SPRINTS.md` (mark done / move; with validation pending, write
   the state and the deadline instead of marking it done).
4. Clean up locally, **without checkout** (the main directory is already on `develop`, and the `git-guard`
   blocks branch switches there). First `cd` out of the change's worktree — to the main directory — if the
   session is in it. Then:
   - `git -C <principal> pull --ff-only origin develop`
   - `git -C <principal> worktree remove <worktree-path>` (path from `git worktree list`; skip if the
     branch never had a worktree). If it refuses (uncommitted or untracked files), STOP and report them —
     never `--force`: they may be work that did not make it into the PR.
   - `git -C <principal> branch -d <branch>`. If `-d` refuses (a squash merge does not leave the branch
     "merged" for git), the PR was already confirmed `MERGED` in step 1: ask the user before `-D`
     (confirmation gate in the root `CLAUDE.md`).
5. **Publication — Product first, then Brain, each with read-back.** A push publishes **every**
   pending commit of the branch, not only yours, and both repos are shared `master` with no worktree.
   - Run the drift check again. Every `UNPUBLISHED` commit must be one you made in this session. A
     commit you do not recognise belongs to someone else: STOP and ask before pushing — never publish
     a third party's commit without authorization, and never rewrite it away.
   - Commit by explicit path. Then run the drift check **once more, after your commit**: another
     session may have committed in between, and your commit now sits on top of theirs. Only when every
     pending commit is yours, fix the approved SHA (`git rev-parse HEAD`) and push that SHA, not the
     moving branch: `git -C <workspace>/menthoros-product push origin <sha>:refs/heads/master`.
   - Read-back: `git ls-remote origin refs/heads/master` must equal the approved `<sha>`. Exit `0` from
     the push alone is not proof.
   - Only then the Brain (Kanban card), same three steps.
   - If the Product was published and the Brain was not (or the read-back fails), do not undo anything:
     record the partial publication in the report — what is on the remote, what is only local, and why.
6. Report the state, what was archived (or why not), the SPRINTS update, and the published SHA of each
   repo (or the partial publication).

Output language per the repo `CLAUDE.md` (PT-BR).
