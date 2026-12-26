---
name: pr
description: "Open the integration Pull Request for the change (no local merge) — CI + branch protection integrate develop"
category: workflow
argument-hint: "<change-id>"
---

Open the integration PR for the change `$ARGUMENTS`. **Never merge `develop` locally** — `develop` is
integrated only via a merged PR on the remote (CI green + branch protection).

**Preconditions:** every implementation task `[x]` — `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/task-queue.py" <tasks.md> --ready`
exits `0` (it prints what is still open and exits `1` otherwise; exit `2` = `tasks.md` unreadable, not
a pass). Items under `## Validação pós-deploy` are not a precondition: they cannot be done before the
merge. Local suite green (`./mvnw clean test` / `npm run lint && build && test:run`); `/menthoros-workflow:qa` with no Critical finding.
DoR valid for the spec as it is now and its records committed:
`python3 "${CLAUDE_PLUGIN_ROOT}/scripts/review-log.py" check --product <workspace>/menthoros-product --change <change-id> --committed` exits `0`. On `1` or `2`, STOP and show the output; only the
user can decide to open the PR anyway (e.g. a change whose DoR predates the record), and the body says so.

1. Find the local branch for this change (`git branch --list '*/<change-id>'` — prefix is the
   dominant Conventional Commits type, e.g. `refactor/<change-id>`) and push it: `git push -u origin <branch>`.
2. Open the PR (GitHub CLI):
   ```
   gh pr create --base develop --head <branch> \
     --title "<change-id>: <resumo>" \
     --body "<resumo + critérios de aceite atendidos + validação executada + link da spec OpenSpec>"
   ```
   If `task-queue.py <tasks.md> --post-deploy` lists anything, add a "Validação pós-deploy pendente"
   section to the body with those items: the PR delivers the engineering, not the validation.
   Copy every `obs:` line printed by `review-log.py check` (waivers, spec edits after the READY) into a
   "Definition of Ready" section of the body: that is where the user sees what the session declared.
   (GitLab: `glab mr create --target-branch develop`.)
3. Report the PR URL. **Do NOT merge here.** The platform integrates after **CI is green**. No approval
   is required today (GitHub does not let an author approve their own PR — see "Branch protection" in
   the root `CLAUDE.md`); never approve as the author. Auto-merge (`gh pr merge --auto --squash`) only
   when the user asks for it.
4. Post-deploy validation, archiving + SPRINTS happen AFTER the merge — run `/menthoros-workflow:done <change-id>` once the PR is merged.

Never `--no-verify`, never push to `develop`/`main` directly, never mix changes. Output language per the repo `CLAUDE.md` (PT-BR).
