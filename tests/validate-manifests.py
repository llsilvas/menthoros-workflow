#!/usr/bin/env python3
"""
Guards against the exact failure class that shipped in 1.8.2: a malformed
hooks.json (or a version drift between plugin.json/marketplace.json) makes
the plugin fail to load. When that happens, Claude Code falls through to any
globally-installed skill with the same name as a command (e.g. a generic
`implement`/`qa` skill from another package) — silently running the wrong
logic instead of erroring. This script is the regression guard for that.

Exit 0 = all checks pass. Exit 1 = a problem was found (message on stderr).
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
errors = []


def err(msg):
    errors.append(msg)


def load_json(path):
    try:
        return json.loads(path.read_text())
    except Exception as e:
        err(f"{path.relative_to(ROOT)}: invalid JSON ({e})")
        return None


# ---- hooks.json: must be wrapped in a top-level "hooks" key ----
hooks_path = ROOT / "hooks" / "hooks.json"
hooks_doc = load_json(hooks_path)
if hooks_doc is not None:
    if "hooks" not in hooks_doc or not isinstance(hooks_doc["hooks"], dict):
        err(f"{hooks_path.relative_to(ROOT)}: missing top-level \"hooks\" object "
            f"(events must be wrapped in {{\"hooks\": {{...}}}}, not placed at the root)")
    else:
        for event, entries in hooks_doc["hooks"].items():
            for entry in entries:
                for h in entry.get("hooks", []):
                    cmd = h.get("command", "")
                    m = re.search(r'"\$\{CLAUDE_PLUGIN_ROOT\}/([^"]+)"', cmd)
                    if m:
                        script = ROOT / m.group(1)
                        if not script.is_file():
                            err(f"hooks.json ({event}): referenced script does not exist: {m.group(1)}")

# ---- plugin.json: valid semver ----
plugin_path = ROOT / ".claude-plugin" / "plugin.json"
plugin_doc = load_json(plugin_path)
plugin_version = None
if plugin_doc is not None:
    plugin_version = plugin_doc.get("version")
    if not plugin_version or not re.fullmatch(r"\d+\.\d+\.\d+", plugin_version):
        err(f"{plugin_path.relative_to(ROOT)}: version missing or not semver: {plugin_version!r}")

# ---- marketplace.json: version must match plugin.json (catches silent drift) ----
market_path = ROOT / ".claude-plugin" / "marketplace.json"
market_doc = load_json(market_path)
if market_doc is not None and plugin_version is not None:
    plugins = market_doc.get("plugins", [])
    entry = next((p for p in plugins if p.get("name") == "menthoros-workflow"), None)
    if entry is None:
        err(f"{market_path.relative_to(ROOT)}: no entry for \"menthoros-workflow\" in plugins[]")
    elif entry.get("version") != plugin_version:
        err(f"{market_path.relative_to(ROOT)}: version {entry.get('version')!r} does not match "
            f"plugin.json's {plugin_version!r}")

# ---- reviewers: review depth must outrank injected brevity/simplicity modes (R10-ENG-013) ----
# Session plugins inject terse-output and "smallest change" instructions into subagents too.
# Without an explicit precedence section a reviewer may trim findings to comply. The section must
# keep naming what cannot be reduced; a heading with an emptied body would defeat it.
PRECEDENCE_HEADING = "## Review depth takes precedence"
PRECEDENCE_TERMS = ["scope", "depth", "coverage", "evidence", "concrete cases", "security",
                    "data-integrity", "adherence to the spec", "relevant finding", "this section wins"]
agent_files = sorted((ROOT / "agents").glob("*.md"))
if not agent_files:
    err("agents/: no agent definitions found")
for agent in agent_files:
    text = agent.read_text()
    rel = agent.relative_to(ROOT)
    if PRECEDENCE_HEADING not in text:
        err(f"{rel}: missing \"{PRECEDENCE_HEADING}\" section")
        continue
    section = " ".join(text.split(PRECEDENCE_HEADING, 1)[1].split("\n## ", 1)[0].split())
    for term in PRECEDENCE_TERMS:
        if term not in section:
            err(f"{rel}: precedence section no longer mentions \"{term}\"")
    # Reviewers stay on Sonnet until a controlled comparison says otherwise (R10-ENG-005).
    if not re.search(r"^model: sonnet$", text, re.M):
        err(f"{rel}: reviewer model must stay `sonnet` (R10-ENG-005)")

# ---- command references must be namespaced (R10-ENG-004) ----
# A bare `/implement` or `/qa` resolves to a homonymous user-level skill, not to this plugin:
# plugin commands only own the short name when nothing else uses it. Docs that tell the user (or
# the model) to run the short form send them to the wrong workflow.
# Not covered on purpose: CHANGELOG.md (history) and hooks/ (messages handled with the hook itself).
BARE_COMMAND = re.compile(r"(?<![\w./-])/(change|implement|qa|pr|done)(?![\w:/-])")
for sample, bare in [
    ("run /qa now", True), ("rode:/qa", True), ("(`/implement init <id>`)", True), ("see /done.", True),
    ("/menthoros-workflow:qa", False), ("/pr-review-toolkit:review-pr", False), ("./qa-gate.sh", False),
    ("commands/qa.md", False), ("proposal/PR/QA/done", False), ("https://x.dev/pr/1", False),
    ("/qa:run", False), ("/implementation", False),
]:
    if bool(BARE_COMMAND.search(sample)) != bare:
        err(f"BARE_COMMAND self-check failed for {sample!r} (expected bare={bare})")
doc_files = sorted((ROOT / "commands").glob("*.md")) + sorted((ROOT / "agents").glob("*.md"))
doc_files += [ROOT / "README.md", plugin_path]
for doc in doc_files:
    for lineno, line in enumerate(doc.read_text().splitlines(), 1):
        for m in BARE_COMMAND.finditer(line):
            err(f"{doc.relative_to(ROOT)}:{lineno}: bare command `{m.group(0)}` — "
                f"write `/menthoros-workflow:{m.group(1)}`")

if errors:
    for e in errors:
        print(f"[validate-manifests] {e}", file=sys.stderr)
    sys.exit(1)
print("[validate-manifests] ok")
sys.exit(0)
