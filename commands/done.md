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

   Then:
   - `post_pending=0` (or no section): archive — `openspec archive <change-id>` (or move to
     `changes/archive/YYYY-MM/YYYY-MM-DD-<change-id>/`).
   - `post_pending>0`: **do not archive.** The change stays in `changes/`, and its Kanban card stays in
     **📦 Mergeado — aguardando arquivamento** with the state and the next deadline in its description
     (no new column). Steps 3–4 still run: the engineering is done.
3. Update the change's line in `openspec/SPRINTS.md` (mark done / move; with validation pending, note
   the state instead of marking it done).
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
5. Report the state, what was archived (or why not) and the SPRINTS update.

Output language per the repo `CLAUDE.md` (PT-BR).
