---
name: change
description: "Front of funnel: classify Tamanho/Trilha and create an OpenSpec change (proposal + tasks; on Full: design + coach product-review + the-fool pre-mortem) — the entry point before /menthoros-workflow:implement"
category: workflow
argument-hint: "<idea or change-id>"
---

Entry point of the workflow (FASE 1–2): turn an idea into a ready-to-implement OpenSpec change.
**Do NOT write production code here** — this command produces a spec, never branches or implements.
Follow the repo's `CLAUDE.md` for conventions and output language (PT-BR).

1. **Derive the change-id** from `$ARGUMENTS`: if it is already a kebab-case id, use it; if it is free
   text, derive one (e.g., "endpoint de status do atleta" -> `add-status-endpoint`) and confirm with the user.
2. **Classify size and track** using the criteria in `openspec/config.yaml` / the playbook:
   - **Size** XS->XL (effort + risk + surface area).
   - **Track:** start Fast; escalate to **Full** if it touches more than one repo, changes an API
     contract or DB schema, has design uncertainty, or carries security/multi-tenancy risk.
   - State the size, the track, and the one-line reason.
2b. **Decomposition (architecture lens)** — if Size ≥ M, decide **keep as one change vs split into smaller
   ones** before writing artifacts (skip for XS/S; they are already atomic):
   - **Cut where coupling is minimal** — the shared infra/foundation is the natural seam.
   - **Isolate risk into its own change** — destructive operations, a data gap, or design uncertainty.
   - **Walking skeleton** — the foundation ships with its first action (a foundation alone delivers no value).
   - **Incremental value** — each split change must be independently mergeable and useful.
   - Weigh the **ceremony cost** (N× proposal/PR/QA/done) against the isolation gained.
   - **Anti-patterns (do NOT split like this):** trivially small pieces; "one PR per file"; foundation with
     no action.
   - Output: a recommendation (keep / split) and, if splitting, the change list with **sequence + dependencies**;
     confirm with the user before creating the artifacts.
3. **Create the change** via the project's OpenSpec propose flow (`/opsx:propose <change-id>`, or
   `openspec new change` + artifacts). That flow applies `config.yaml`, so the proposal is generated
   with the `**Tamanho · Trilha**` line and minimal scope. Produce `proposal.md` + `tasks.md`; on
   **Full track** also `design.md` (and `specs/` when capabilities change).
3b. **Traceability (portfólio G5 -> change).** Add these fields to `proposal.md`, one per line, right
   after the `**Tamanho · Trilha**` line:
   ```
   **Iniciativa:** INI-03, INI-07        (or: nenhuma — <justificativa>)
   **Gaps:** GAP-101, GAP-102            (or: nenhum)
   **Decisões:** <refs>                  (optional)
   **Evidências:** <refs>                (optional)
   **Origem:** <change-pai>              (only for a change born from a split)
   ```
   - Ask the user which initiative(s) the change serves; never guess an ID. A maintenance or
     infrastructure change with no initiative is fine: write `nenhuma — <why>`.
   - List only the gaps this change actually covers. On a split (step 2b) each child gets `**Origem:**`
     and its own subset — never copy the parent's whole list into every child.
   - Declaring a gap does not close it: closing is a decision recorded in the G5, not here.
   - Verify (exit 1 = invalid reference, exit 2 = could not verify — neither is a pass):
     ```
     python3 "${CLAUDE_PLUGIN_ROOT}/scripts/check-traceability.py" \
       --openspec <workspace>/menthoros-product/openspec \
       --g5 "<workspace>/menthoros-brain/10-Product/Audits/menthoros-as-is/g5" --require <change-id>
     ```
     Reverse lookup, active and archived: add `--query GAP-101` (or `INI-03`).
3c. **Check the premises now (every track).** List each claim about the current code, a library or a route
   that a decision or an acceptance criterion depends on, including the ones that came from an Engineering
   Handoff, an issue or the user. Open the code at the current HEAD and confirm each one; cite
   `file:line@commit` next to the decision.
   - A premise that can be checked in the code is **never deferred to a task** ("confirm whether X calls Y"
     is not a task) nor left in "Open Questions".
   - "Who is affected" is a premise: cite the route and the role that reaches it.
   - False: fix the decision before finishing the artifacts, and tell the user what the source had wrong.
   - Only what the code cannot answer (production data, runtime behavior, a product decision) goes to
     "Open Questions & Assumptions", with who answers it. If the repo needed is not available, say so there.
4. **Full track — reviews before handoff:**
   - **Product (`product-reviewer`):** review the proposal through the coach lens — does it optimize the
     coach (treinador) routine and preserve coach-in-the-loop? Verdict Go/Refine/Reconsider; fold into the proposal.
   - **Assumptions:** surface the spec's hidden assumptions and validate them with the user; record the
     unresolved ones in the proposal's "Open Questions & Assumptions" section.
   - **Pre-mortem (cross-model, `/codex:adversarial-review`):** if the `codex` plugin is installed, run an
     adversarial pass over the design ("how does this approach fail? what does it assume?") — an independent
     model family, outside the Claude quota. If Codex is unreachable, run the same pass in a fresh
     `spec-reviewer` subagent on Sonnet, told to be adversarial; it is the same family as the author, so
     say so and do not present it as a cross-model pass. The Kimi fallback is retired since 2026-12-28.
     Fold the findings into "Riscos e mitigações". (This replaces the
     never-implemented `the-fool`; the DoR check stays with `spec-reviewer` in `/menthoros-workflow:implement init`.)
5. **Hand off** — report the change path and the next commands:
   `/menthoros-workflow:implement init <change-id>` -> `/menthoros-workflow:implement run <change-id>` (add `--step` on Full) -> `/menthoros-workflow:qa` -> `/menthoros-workflow:pr <change-id>` -> `/menthoros-workflow:done <change-id>`.
   **Review on another machine** (e.g. the Hermes intent review against the handoff): it only sees the
   remote. Before giving the user a prompt that cites a spec commit, run `git fetch` and check that
   `git branch -r --contains <sha>` lists `origin/master`. If it does not, do not give the prompt: say the
   commit is local only and ask the user to push. Take the SHA after the push — a rebase rewrites it.
