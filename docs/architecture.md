# Architecture

specwright is a thin layer on top of Claude Code that enforces spec-driven development workflows. This document explains the moving parts and why each one exists.

---

## Three-layer architecture

```
+--------------------------------------------------------------------+
|  Layer 1 - USER scope  (~/.claude/, installed once)                |
|                                                                    |
|    commands/sd/    14 workflow definitions                         |
|    agents/sd/      6 subagent prompt files                         |
|    hooks/sd/       7 cross-platform hook scripts                   |
|    templates/sd/   4 setup + 6 spec templates                      |
|    skills/sd/      12 reusable rule packs (agents + commands)      |
|                                                                    |
|  Generic engine. Never changes per project. Updated by re-running  |
|  the installer.                                                    |
+--------------------------------------------------------------------+
                              |
                              | reads at runtime
                              v
+--------------------------------------------------------------------+
|  Layer 2 - PROJECT scope  (<repo>/, per project)                   |
|                                                                    |
|    CLAUDE.md                  Thin orchestrator                    |
|    .specs/constitution.md     Project rules + conventions          |
|    .specs/index.md            Spec registry                        |
|    .specs/<ID>/...            Per-spec folder                      |
|    .claude/project-config.json   Paths, commands, models, MCP      |
|    .claude/settings.json         Hook wiring                       |
|                                                                    |
|  Per-project context. Tells the engine WHAT the project is.        |
+--------------------------------------------------------------------+
                              |
                              | invoked during
                              v
+--------------------------------------------------------------------+
|  Layer 3 - RUNTIME  (Claude Code session)                          |
|                                                                    |
|    main thread  <-->  subagents  <-->  hooks                       |
|         ^                                                          |
|         |                                                          |
|         +-- writes to .specs/<ID>/ as workflow progresses          |
|                                                                    |
|  Live conversation. Reads layer 1 + layer 2; writes to layer 2.    |
+--------------------------------------------------------------------+
```

The split exists so the **engine is generic** (one install handles every project) while **per-project context** lives in version control alongside the code it governs. When a teammate clones a repo, the constitution + spec history travels with the code; they only need to install the engine once.

---

## Commands as workflow definitions

Each command is a markdown file with YAML frontmatter and a phased plan. The plan is read by Claude Code's main thread; it is not executable code. Phases follow a pattern:

```
Phase 0 - Bootstrap         (always: apply sd-bootstrap-guard - CLAUDE.md + constitution + config + index)
Phase 1 - <first concern>   [Gate 1]
Phase 2 - <second concern>  [Gate 2]
...
Phase N - Close-out
```

A **gate** is a checkpoint where the workflow refuses to proceed without explicit user approval. Silence is not approval. Skipping a gate requires logging a constitution exception to the spec's retro.

The 6 workflow commands have these gate counts:

| Workflow | Gates | Why |
|---|---|---|
| `/sd:feature` | 3 | spec, plan, integration + review |
| `/sd:bug` | 5 | symptom, reproduction (HARD), root cause, failing test, regression |
| `/sd:rca` | 3 | evidence, hypotheses, root cause |
| `/sd:refactor` | 6 | spec, coverage, post-test, plan, per-batch tests, holistic review |
| `/sd:perf` | 8 | target, baseline (HARD), hotspot, hypothesis, correctness, keep/revert, regression, final review |
| `/sd:port` | 6 | donor set frozen (HARD), fidelity tables (HARD), behavior pinned (HARD), plan, per-batch tests, justified-diff parity (HARD) |

Gates marked HARD (e.g. bug reproduction, perf baseline) have no override path. The point is to force discipline at the moments when shortcuts are most tempting.

---

## Agents as specialized subagents

Each subagent has a focused role, a minimal tool allowlist, and a model assignment chosen for cost-effectiveness.

| Agent | Model | Tool surface | Role |
|---|---|---|---|
| `sd-spec-architect` | sonnet | Read/Write/Edit + Grep/Glob + Atlassian + Context7 | Authors specs, plans, tasks. Constitution-aware. |
| `sd-code-explorer` | haiku | Read/Grep/Glob + GitNexus | Read-only navigation. Every finding cites `file:line`. |
| `sd-debugger` | sonnet | Read/Grep/Glob/Bash + sequential-thinking + GitNexus + Tavily + Context7 | Hypothesis-tree investigation. Distinguishes proximate vs root cause. |
| `sd-implementer` | haiku | Read/Write/Edit/MultiEdit/Grep/Glob/Bash + Context7 | Executes ONE atomic task with scope discipline, or in `/sd:feature` one group of consecutive same-file tasks (ADR 0031). |
| `sd-reviewer` | sonnet | Read/Grep/Glob + sequential-thinking + GitNexus | Severity-tagged review (🔴 BLOCK / 🟠 WARN / 🟡 SUGGEST / 🟢 PASS). Cannot write. |
| `sd-docs-writer` | sonnet | Read/Write/Glob/Grep + sd-evidence-citation | Authors one MADR-style ADR from a spec's decisions. Writes only the ADR file. |

**Tool allowlists are minimal by design.** The reviewer cannot fix code because it has no write tools. The explorer cannot suggest fixes for the same reason. This is enforced by the engine, not by prose discipline alone.

**Models use portable aliases** (`sonnet`, `haiku`) so they auto-update with the latest Anthropic model. Full model IDs would pin agents to a specific version and require code changes when the model is superseded.

---

## Command -> agent routing

Commands do not do the work themselves - they orchestrate subagents through phased gates. This is the
fan-out each command performs (left to right = invocation order; `(xN)` = once per atomic task / hotspot):

```
/sd:feature   -> spec-architect -> code-explorer -> spec-architect -> implementer (xN) -> reviewer
/sd:bug       -> spec-architect -> debugger (enumerate / verify) -> implementer -> reviewer
/sd:refactor  -> spec-architect -> code-explorer -> implementer (coverage) -> spec-architect -> implementer (xN) -> reviewer
/sd:perf      -> spec-architect -> debugger (hotspot / verify) -> implementer (xN) -> reviewer
/sd:rca       -> spec-architect -> debugger (enumerate / verify)        [no code change - output IS the spec]
/sd:port      -> code-explorer (port-extract, in-repo only) -> spec-architect -> code-explorer -> spec-architect -> implementer (xN) -> reviewer (port-parity)
/sd:explore   -> code-explorer
/sd:review    -> reviewer
/sd:adr       -> docs-writer
/sd:spec      -> (none - pure file ops on .specs/)
/sd:setup     -> (none - scaffolds CLAUDE.md / .specs/ / .claude/)
/sd:release   -> (none - pure file ops; mirrors /sd:spec)
/sd:verify    -> (none - pure file ops; traceability check + gate artifact)
/sd:status    -> (none - pure file ops; read-only report over events.jsonl + index.md)
```

Some commands invoke no subagent at all - `/sd:spec`, `/sd:setup`, `/sd:release`, `/sd:verify` and
`/sd:status` are deterministic file operations the main thread performs directly. The rest share one
backbone: the architect frames the spec, an investigator (explorer or debugger) gathers evidence,
the implementer makes the change one atomic task at a time, and the reviewer gates the result. The
reviewer has no write tools, so the loop cannot auto-fix - findings always route back through a
fresh implementer call.

### Why port parity is a reviewer check, not a `/sd:verify` check

`/sd:verify` and the port parity gate are both close-out gates, so the two whole-artifact checks
the parity gate performs - member completeness and path conformance - had a plausible home in
either. The test is whether a check can be decided from `00-spec.md` and `02-tasks.md` with fixed
regex shapes and nothing else read, which is all `/sd:verify` ever does. Member completeness fails
it: deciding that a manifest member is present means reading host source and recognizing a member
boundary in whatever language the host happens to be written in, and that judgement is precisely
what `/sd:verify` exists in order not to make. Path conformance nearly passes it, but `/sd:verify`
takes no changeset input at all, and granting it one to serve a single set comparison buys a second
non-deterministic surface and splits fidelity findings across two reports. Both checks therefore
live in `sd-reviewer`'s `port-parity` mode, where the diff already is, and `/sd:verify` stays
deterministic.

---

## Agent skills

Skills are markdown rule packs that agents reference from their frontmatter. They live in `~/.claude/skills/sd/<skill-name>/SKILL.md`. The rule body is loaded into the agent's context at runtime alongside the agent prompt itself. Commands cannot load skills via frontmatter, so a command that needs one reads its `SKILL.md` at runtime (marked "runtime read" below).

The split exists for three reasons:

1. **De-duplication.** `sd-evidence-citation` is used by `sd-code-explorer`, `sd-debugger`, `sd-reviewer`, and `sd-docs-writer`. Without skills, the same `file:line` citation rule would be copy-pasted into four agent files and drift over time. With skills, it lives in one place.
2. **Smaller agent bodies.** The reviewer prompt no longer carries the full severity taxonomy inline; it points at `sd-severity-taxonomy`. Body size goes down; lookup discipline stays the same.
3. **Auditability.** A reader can open one `SKILL.md` and see exactly what rules every agent follows for that concern — without grepping across 6 agent files.

| Skill | Used by | Purpose |
|---|---|---|
| `sd-severity-taxonomy` | `sd-reviewer` | Severity levels + per-severity rules + mandatory output markdown. |
| `sd-hypothesis-tree` | `sd-debugger` | Enumerate / verify protocol, the 5 mental models, score formula `(L × I) / C`, proximate-vs-root ladder. |
| `sd-atomic-task-format` | `sd-spec-architect`, `sd-implementer` | The task block (5 core fields, plus `Pattern refs`/`Estimated complexity`/`Reversibility` written only off their defaults - ADR 0023) + canonical enums (`Complexity`, `Reversibility`). |
| `sd-evidence-citation` | `sd-code-explorer`, `sd-debugger`, `sd-reviewer`, `sd-docs-writer` | `file:line` discipline, snippet length, evidence taxonomy, grouping. |
| `sd-spec-templates` | `sd-spec-architect` | Per-template authoring rules; which cross-phase fields to leave empty. |
| `sd-pattern-discipline` | `sd-spec-architect`, `sd-code-explorer`, `sd-implementer`, `sd-reviewer` | Pattern discovery and adherence: concept search across the repository for the spec's `## Precedents` and the impact map, carrier search before a plan widens a shared signature, folder sampling for layout, `Pattern refs` authoring/following, conformance review. |
| `sd-replan-loop` | `sd-spec-architect`; `/sd:feature`, `/sd:refactor`, `/sd:port`, `/sd:spec validate` (runtime read) | Mid-execution re-plan protocol: HARD Gate Re-plan, append-only `## Revisions` log in `01-plan.md`, `Revised-by` task marker. Shared by the three plan+tasks workflows so the revision format is defined once; `/sd:port` reaches it from close-out only (ADR 0037). |
| `sd-retro-lessons` | `scripts/validate-lessons.*`, `scripts/aggregate-lessons.*` (runtime read) | The `lesson` line format, tag vocabulary, and reusability bar for retro lessons. The one skill with no agent consumer - declared in `contractLint.skillConsumers`. |
| `sd-bootstrap-guard` | `/sd:feature`, `/sd:bug`, `/sd:rca`, `/sd:refactor`, `/sd:perf`, `/sd:port`, `/sd:adr` (runtime read) | Phase 0 Layer-2 reads (`CLAUDE.md`, constitution, project-config, index) and their WARN/STOP messages. Single owner; contract-lint `CL009` blocks a command whose Phase 0 restates them. |
| `sd-model-escalation` | `sd-spec-architect`, `sd-implementer`, `sd-debugger`; `/sd:feature`, `/sd:bug`, `/sd:rca`, `/sd:refactor`, `/sd:perf`, `/sd:port`, `/sd:explore` (runtime read) | Model escalation policy: `haiku -> sonnet -> opus` ladder, invariants, trigger rows with stable rule IDs (`ESC-FEAT-02`, `ESC-BUG-03`, ...), precedence over `models.escalation` in project-config, the per-project base tier from `models.agents` (raise only, capped by the ceiling), and the `escalation:` line each fired decision appends to `05-retro.md`. Single owner; commands name a rule ID and its trigger inputs only. `SKILL.md` is the shared core the agents load; each workflow's rows and decision points are in a file of their own beside it, which its command reads with `SKILL.md`, and `rationale.md` records why each row exists (SW-97). Contract-lint `CL601`-`CL605` hold the table, the ladder and each command's wiring to `contractLint.escalationTriggers` (SW-63). |
| `sd-gate-brief` | `sd-spec-architect`, `sd-reviewer`; `/sd:feature`, `/sd:bug` (runtime read) | Gate brief: the append-only `gate-briefs.md` artifact (one section per gate pass, the exact text shown), the per-gate shape (at most 10 lines plus one row per task), top-3 decision ranking with the rest collapsed behind `details`, the `details <target>` printouts (a task ID, `plan`, `risks`), the conversation-language rule (file and chat are the same text), plan-face decisions limited to what the plan adds, the `GATE_BRIEF` return blocks, the no-internal-ID rule for every user-facing line, the closing summary included, printing as reply text (a file write is not a print), and one narrated line per phase, and the per-workflow parts of `/sd:bug` (ADR 0018, SW-89; ADR 0019, SW-102; ADR 0020, SW-99; ADR 0024, SW-96). |
| `sd-port-fidelity` | `sd-spec-architect`, `sd-reviewer` | Cross-project port fidelity: structural mirror default, four-group deviation allowlist, anti-simplification rules, three gate table schemas, parity artifact layout, closed five-class hunk vocabulary plus the two whole-artifact checks. |

Agents declare the skills they apply via a `skills:` list in YAML frontmatter:

```yaml
---
name: sd-debugger
model: sonnet
skills:
  - sd-hypothesis-tree
  - sd-evidence-citation
---
```

A skill is **not** an agent. It cannot be invoked directly, has no tools of its own, and produces no output on its own. It is a context block the agent inherits.

---

## Hooks as context injection, guardrails, and recording

7 hooks ship in cross-platform pairs (PowerShell + bash). Each plays one of three roles:
`session-context` and `prompt-router` inject context, `spec-gate` guards edits (and records),
`handoff-integrity` (opt-in) flags an edit outside the executing task's declared files,
`subagent-retro` reminds about stale retros (and records), `precompact-state` records which
spec a session was driving so `session-context` can re-inject it after a compaction, and
`stop-gate` (opt-in) guards turn close-out against a skipped HARD gate.

### `session-context` (`SessionStart`)

Runs once per session entry point: `startup`, `resume` (which also covers `--continue`), `fork`,
`compact` and `clear` (ADR 0015). Every source gets the same `<session-context>` block:
- The constitution pointer (`spec.constitutionFile`), when the file exists.
- Every spec marked in-progress in `.specs/index.md`, with the row's title and the `status:` from
  that spec's `00-spec.md` frontmatter.

This is the part of the spec context that does not change within a session, so it is paid for
once, not on every prompt. Re-firing on `resume` and `compact` re-primes a session whose earlier
context is stale or was summarized away. The hook is silent when there is neither a constitution,
an in-progress spec, nor an active-spec pointer, so a project with no `.specs/` tree sees nothing.
It never writes and records no metrics. Opt out with `hooks.sessionContext.enabled: false`.

On `compact` only, it adds one more section (SW-68): the spec the session was working on before
the compaction, read from the pointer `precompact-state` left for this `session_id`. The pointer
is ignored when it is older than 30 minutes or names a spec with no `00-spec.md`. Everything else
in that section is derived from disk, not stored:

```text
Active spec before compaction (trigger: manual): FEAT-x [status: in-progress]
  Phase hint: executing - 3/7 tasks done, next T04
  Resume: /sd:feature x - its state machine re-derives the exact phase from .specs/
```

The phase hint is type-agnostic: `draft` is the spec-approval gate; `approved` with a
`02-tasks.md`, or with a `## Outline` in `01-plan.md` (ADR 0022), is the plan-approval gate;
`in-progress` with an outline and no `02-tasks.md` is `plan approved - expanding tasks`; any other
`in-progress` counts the `- **Status**:` check-off markers. Workflows with no task list (bug, perf, rca) get `in progress - no task list`. It is a
hint only: the workflow command's state machine is the authority, which is why the section names
the command to re-invoke.

### `prompt-router` (`UserPromptSubmit`)

Runs on every user prompt. Reads the prompt and the project config, then emits a `<context-router>` block when it detects:
- Workflow keywords (`bug`, `feature`, `refactor`, `perf`, `rca`, `port`).
- Ticket IDs matching the configured pattern (plus any spec folder whose name contains one).

The block is injected into the prompt as additional context, so Claude knows the likely workflow
without the user having to name it. Until SW-67 it also re-listed the in-progress specs on every
prompt; that moved to `session-context`. On a workspace with two in-progress specs the payload
went from 254 to 154 bytes for a keyword prompt and from 289 to 189 bytes for a ticket prompt,
and a prompt with neither keywords nor tickets went from 191 bytes to no output at all (PS and
bash identical).

### `spec-gate` (`PreToolUse`, Edit / Write / MultiEdit / Bash / PowerShell)

Runs before any code-editing tool. Decides:
- Editing the spec index (`.specs/index.md`)? -> a feature row moving to `done` needs a passing
  `/sd:verify` artifact (Rule 0). An edit whose only effect is new rows at `draft`/`approved`
  and/or Status-only moves along a workflow edge is allowed (Rule 0b) - this is how every
  workflow records its own gates. Anything else falls through to the protected-path block.
- Editing a path in `paths.protected`? -> block (constitution, index, license).
- Editing an allow-listed path (.specs/, .claude/, tests/, *.md, *.json, etc.)? -> allow.
- Editing a code file (cs/ts/py/rs/go/etc.) with no in-progress spec? -> block or warn (configurable).
- A `Bash` / `PowerShell` command that visibly writes a protected path or the spec index
  (`sed -i`, `perl -i`, `>` / `>>`, `tee`, `Set-Content`, `Add-Content`, `Out-File`)? -> block in
  every mode (SW-79). Without this, a shell write would sidestep Rules 0, 0b and 1 and leave no
  `spec_transition` event. A copy or move (`cp`, `mv`, `Copy-Item`, `Move-Item` and their
  aliases) is checked on its **destination** only, including `<dir>/<source basename>` for a copy
  into a directory, so copying a protected file elsewhere, or into `.specs/`, stays allowed
  (SW-132). It reads the command text only, so it is a **heuristic, not a
  guarantee**: `cd .specs && sed -i ... index.md`, an interpreter one-liner or a path held in a
  variable gets through. The primary control is each workflow's own "Edit tool only" rule, kept
  in place by contract-lint `CL206`.

This catches the common failure mode where the user (or Claude) jumps straight to editing code without creating a spec first.

Alongside guarding, `spec-gate` also **records**: every gate decision (verify / protected /
code-edit / shell-write), every inferred Gate Complexity split, and every `.specs/index.md` lifecycle transition
it observes is appended as one JSON line to `.specs/_metrics/events.jsonl`. Recording is purely
observational - it never alters a gate decision, only measures it after the fact. See the event
log section below for the schema.

**Block output schema (dual-format).** When `spec-gate` denies a tool call, it emits a single JSON object that carries **both** the new and the legacy schema fields so it works across Claude Code CLI versions:

```json
{
  "decision": "block",
  "reason": "spec-gate: editing code file 'src/foo.cs' but no in-progress spec is recorded ...",
  "hookSpecificOutput": {
    "hookEventName": "PreToolUse",
    "permissionDecision": "deny",
    "permissionDecisionReason": "spec-gate: editing code file 'src/foo.cs' but no in-progress spec is recorded ..."
  }
}
```

- New schema (`hookSpecificOutput.permissionDecision = "deny"`) is read by recent CLI builds.
  `hookEventName` is required: without it the CLI drops the whole block, and the legacy field
  alone does not override a permission rule that already allows the tool (`--allowedTools`,
  `permissions.allow`). The edit then goes through with no denial recorded (SW-80).
- Legacy schema (`decision = "block"`) is read by older CLI builds.
- Both are harmless to the other reader. No version probing required.

### `handoff-integrity` (`PostToolUse`, Edit / Write / MultiEdit)

Opt-in: it does nothing unless `hooks.handoffIntegrity.enabled` is the literal JSON `true`
(ADR 0017). After a write tool succeeds, it checks the file against the task being executed:

1. **Spec.** The newest spec ID in the last 256 KB of `transcript_path` whose folder has a
   `00-spec.md` with status `in-progress` and a `02-tasks.md`. There is no fallback.
2. **Active task = the ready set.** Every unchecked task whose `Depends on` tasks are all checked,
   read with `sd-atomic-task-format`'s check-off rules and field label grammar. Nothing on disk
   names the one task being executed, and a refactor batch runs several at once. The declared
   files are the union of the ready tasks' `Files`.
3. **Match.** An exact path, a directory entry ending in `/`, or a `*`/`?` wildcard,
   case-insensitive. Files under the spec directory (check-offs, retro lines) and files outside
   the project root are never flagged.

A miss prints `{"decision":"block","reason":"..."}` and exits 0. PostToolUse runs after the write,
so the edit stays (ADR 0015). The reason tells the model in the same turn which file, spec and
ready tasks are involved. It then says to revert the edit or to surface a scope mismatch for a
re-plan. `/sd:bug` and `/sd:perf` have no `02-tasks.md`, so their edits are out of its reach.

### `subagent-retro` (`SubagentStop`)

Runs after every subagent invocation. If any in-progress spec has a `05-retro.md` older than `retroStaleMinutes`, emits a `<retro-reminder>` block. Debounced per session via `.claude/.hookstate/`.

`subagent-retro` also **records**: it appends one `subagent_stop` event per in-progress spec to
`.specs/_metrics/events.jsonl`, carrying the same stale/missing-retro count the reminder is based
on. Recording happens regardless of debounce - debounce only suppresses the user-facing reminder,
not the measurement.

### `precompact-state` (`PreCompact`)

Runs before every compaction, `manual` or `auto` (matcher `*`). Specs carry only a coarse
`status:` on disk, so which spec a session was driving lives only in the conversation, and that is
what compaction summarizes away. The hook reads the last 256 KB of `transcript_path`, walks the
spec IDs in it from newest to oldest, and takes the first one that has a `00-spec.md` and is not
`done` or `archived`. If none qualifies, it falls back to the in-progress index row when there is
exactly one. It writes the pointer `{specId, trigger}` to
`.claude/.hookstate/precompact-<session_id>.json` and prunes pointers older than 24 hours.

It records a pointer and nothing else. `session-context` stays the one context builder and
re-injects the spec on `SessionStart` `source: compact`, which fires after the compaction with the
same `session_id` (ADR 0015). Context assembled in two places would drift. There is a second
reason: nothing documents what the CLI does with PreCompact stdout, and the documented re-injection
point is SessionStart. So the hook prints nothing.

Exit 2 on PreCompact **blocks the compaction** (ADR 0015), so this hook exits 0 on every path,
failures included. It is a no-op without a `.specs/` tree and index. Opt out with
`hooks.precompactState.enabled: false`.

### `stop-gate` (`Stop`)

Opt-in: it does nothing unless `hooks.stopGate.enabled` is the literal JSON `true` (ADR 0016).
When the main thread tries to end its turn, it picks the spec the session was driving the same
way `precompact-state` does - the newest spec ID in the last 256 KB of `transcript_path` with a
`00-spec.md`, not `done` or `archived` - but with no index fallback, so a turn that never touched
a spec is never blocked. It then checks that spec against a fixed table of invariants keyed on its
`type:`. Each rule pairs one HARD gate with *later-phase evidence on disk* and *the gate's own
evidence missing*, and fires only when both hold:

| Rule | Fires when |
|---|---|
| bug Gate 2 | status `approved`/`in-progress` or `03-decisions.md` exists, while `## Reproduction` still has `<<...>>` fields or, with a brief, no Gate 2 `Reply:` approves (unless the retro logs a constitution exception) |
| bug Gates 1, 3a, 3, 4, 5 (SW-108) | the status moved on, the root cause is written, the failing-test output is saved or the retro has a `## Close-out` section, while `gate-briefs.md` has no approving `Reply:` for the gate. Gate 3a is checked only when presented; `re-enumerate` and `observe` answer it (ADR 0029) |
| refactor Gates 1-6 (SW-108) | the status moved on, `01-plan.md`/`02-tasks.md` exist, a task is done, a batch or after-refactor output is saved or the retro has a `## Close-out` section, while the brief has no approving reply. Gates 2 and 3 are one coverage decision; `exception <reason>` approves (ADR 0029). Once the brief records Gate 4, Gate 5 needs one approving section per finished batch, counted from done tasks' `Parallel batch` and the saved batch test output (ADR 0035, SW-115) |
| Gate Re-plan, feature, refactor and port (SW-108, SW-134) | `01-plan.md` `## Revisions` records `R<n>`, while no `## Gate Re-plan - R<n>` section has an approving reply (`revise` and `details` do not approve). No Re-plan section at all, or a revision older than the first one, checks nothing (ADR 0029) |
| perf Gate 2 | Phase 3+ evidence exists while the baseline artifact, Results log row 0 or the measured `Current observed` is missing, or, with a brief, no Gate 2 `Reply:` approves |
| rca Gate 2 (SW-51) | the root cause is written or the status moved on, while `## Hypothesis tree` still holds its `<<PHASE-2:` field, or, with a brief, no Gate 2 `Reply:` approves |
| port Gates 1, 2, 3, 6 | later-phase artifacts exist while `MANIFEST.md`/`Frozen: yes`, filled tables, `## Behavior pinning` or `parity/INDEX.md` is missing, or, with a brief, no approving `Reply:` for the gate. Gate 6's evidence is a passing `06-verify.md`, since a failing one starts a close-out re-plan that removes `parity/` (ADR 0037) |
| rca Gates 1, 3; perf Gates 1, 3-8; port Gates 4, 5 (SW-114) | the first artifact the next phase writes exists (the hypothesis tree, a baseline, an attempt's test output or measurement, a `kept` row, `final-tests.txt`, a filled `## Trade-offs accepted`, a done task, `parity/INDEX.md`) while `gate-briefs.md` has no approving `Reply:` for the gate. An answer that only moves the run forward approves (perf `continue`, `revert`); one that must be followed by another pass of the gate does not (`gather more`, `dig deeper`, `investigate`, `re-pin`, `revert batch`, `re-run parity`). perf Gates 3-8 never fire on Gate 2's already-at-goal branch (ADR 0032). Once the brief records Gate 4, port Gate 5 needs one approving section per finished batch, counted from the saved batch test output (ADR 0036, SW-133) |
| feature Gates 1, 2, 3 (SW-100) | the status moved on, a task is done, `02-tasks.md` was expanded from an outline (Gate 2, ADR 0022) or a passing `06-verify.md` exists, while `gate-briefs.md` has no section for the gate, or no `Reply:` line in it approves (a reply other than `details`, `refine`, `abort`, `address`, `approve split`, `no`, or an `unrecognized` / `refused` marker, ADR 0033 / ADR 0038). No brief, or a brief that starts after the gate (a resumed or pre-SW-89 spec), checks nothing (ADR 0021). An S-lane `## Gate 1+2` section is evidence for Gates 1 and 2 at once (ADR 0030) |

A hit prints `{"decision":"block","reason":"..."}` and exits 0 - Stop's own schema, which blocks
exactly like exit 2 (ADR 0015). The reason names the spec, the gate, what is missing and the
later-phase evidence, and tells the model to return to the gate and STOP for the user. The re-fire
carries `stop_hook_active: true` and is always allowed, so a gate the model cannot satisfy never
loops. The table restates what the command files require at each gate: changing a HARD gate's
evidence in `commands/` means changing both hook twins and their fixtures.

### Event log (`.specs/_metrics/events.jsonl`)

`spec-gate` and `subagent-retro` are the hooks that record. Each appends one JSON object per
line (append-only, UTF-8, LF-terminated) to `.specs/_metrics/events.jsonl`, in a fixed key order so
the PowerShell and bash implementations produce byte-comparable lines:

| Field | Present | Values |
|---|---|---|
| `ts` | always | `yyyy-MM-ddTHH:mm:ssZ` - whole-second UTC, the same format used by the `subagent-retro` debounce state file |
| `spec_id` | always | `FEAT-x` / `BUG-x` / ... , or `-` when no spec is in scope |
| `phase` | always | lifecycle status of `spec_id` (`draft` / `approved` / `in-progress` / `done`), or `-` |
| `event` | always | `gate` \| `spec_transition` \| `subagent_stop` |
| `gate` | when `event` is `gate` | `verify` \| `protected` \| `code-edit` \| `complexity` \| `shell-write` (a Bash / PowerShell command denied for writing a protected path or the spec index, SW-79) |
| `decision` | when `event` is `gate` or `spec_transition` | `allow` \| `block` \| `warn` \| `split` (only on `gate:"complexity"`) - on a transition, whether the index edit was ultimately allowed through. Workflow status transitions and new-row registrations are allowed (Rule 0b), as is a verified FEAT `done` close-out; any other direct index edit is blocked by `paths.protected`. |
| `from` | when `event` is `spec_transition` | previous lifecycle status, or `-` if not derivable |
| `ext` | when `gate` is `code-edit` | lowercased file extension, e.g. `.ps1` - never a path |
| `stale` | when `event` is `subagent_stop` | `0` or `1` - a flag, not a count. One event is emitted per in-progress spec per subagent stop; `1` means that spec's `05-retro.md` was stale or missing at that moment. Retro pressure is measured by counting `1`s over time, never by reading a single value as a quantity |

Example lines:

```json
{"ts":"2026-07-21T09:14:02Z","spec_id":"FEAT-spec-metrics","phase":"in-progress","event":"spec_transition","from":"approved","decision":"block"}
{"ts":"2026-07-21T09:31:44Z","spec_id":"FEAT-spec-metrics","phase":"in-progress","event":"gate","gate":"code-edit","decision":"warn","ext":".ps1"}
{"ts":"2026-07-21T09:40:55Z","spec_id":"FEAT-spec-metrics","phase":"in-progress","event":"subagent_stop","stale":1}
{"ts":"2026-08-09T05:12:33Z","spec_id":"FEAT-big","phase":"archived","event":"gate","gate":"complexity","decision":"split"}
```

**`gate:"complexity"` (SW-31) is inference, not observation.** Gate Complexity (ADR
`docs/adr/0002-complexity-triage-decomposition.md`) is decided as model-executed prose inside
`/sd:feature` Phase 3 Gate 2 - no hook sees that decision directly. `spec-gate` instead watches
every `index.md` edit for the structural trace an "approve split" resolution leaves behind
(`commands/feature.md`'s Face B: the parent row moves to `archived` and each child is registered
as `FEAT-<parent>-<slug>`) and emits `decision:"split"` when a newly-`archived` `FEAT-X` row is
seen alongside any `FEAT-X-<slug>` row, in the registry or the same pending edit. This can only
ever detect a **completed split** - Face A (never tripped) and Face B "no-split" (tripped, user
declined) both leave the parent `in-progress` with no distinguishing mark in `index.md`, so trip
rate on its own is not recoverable from this signal alone. See
`docs/adr/0004-threshold-calibration.md` ("Scope declined") for why that gap is left open rather
than closed by having the Gate 2 prose itself write a marker.

It is emitted **only on an edit that was actually allowed through** - never on a `block` exit, at
any of the four rules above. A blocked `index.md` edit never reaches disk, so a detected
parent-archive-plus-child pattern inside a denied edit did not really happen; recording `split`
there would be a false positive. The `/sd:feature` split itself (parent `approved -> archived`
plus child rows registered at `draft`) is a legal Rule 0b transition, so it is allowed and
recorded when the workflow makes it as one edit, or as a parent-archive edit after the child rows
already exist. A split performed through an edit Rule 0b rejects (for example one that also
rewrites a title) is blocked and therefore not counted.

The log is metadata-only by design: no file paths, no code content, no commit messages - only spec
IDs, lifecycle phases, decisions, and file extensions. Controlled by `hooks.metrics` in
`.claude/project-config.json` (`enabled`, default `true`; `path`, default
`.specs/_metrics/events.jsonl`; `maxSizeKb`, default `1024`). Set `hooks.metrics.enabled` to
`false` to stop writing entirely.

**Rotation (`maxSizeKb`).** Before each append, if the live file already meets or exceeds
`maxSizeKb * 1024` bytes, the hook rolls `events.jsonl` to `events.jsonl.1` (single generation - any
previous `.1` is overwritten) and starts a fresh log. Both hooks measure the same raw byte count
(`(Get-Item).Length` / `wc -c`) so PowerShell and bash roll at the same boundary. The default is
`1024` (~1 MB); an absent `maxSizeKb` is also treated as `1024`, so a `project-config.json` written
before this feature stays bounded with no edit. Set `maxSizeKb` to `0` to disable rotation and let
the log grow unbounded; any non-number is treated as invalid and also disables it. Rotation is
**best-effort** and inherits every metrics invariant: the roll never stops the append (a silent stop
would read as "metrics working" while dropping data - worse than growth), a failed roll (locked file
on Windows, read-only dir) is a silent no-op that falls through to the append, and it never alters a
gate decision or the hook's exit code. `events.jsonl.1` is a grace buffer, **not** part of any read
contract: the one consumer of the log, `/sd:status`, reads the **live file only** and merely notes
that a `.1` exists - a `.1` generation may be lost on the next roll, so counting it would report a
window that cannot be reproduced.

Hooks are **defensive**: any failure path exits `0` silently. They never block the user on their own bugs.

---

## Spec artifacts as durable memory

Every workflow writes to a structured folder under `.specs/<ID>/`:

```
.specs/FEAT-INV-2501/
├── 00-spec.md        Why / What / Success criteria / Spawned specs / Constitution check
├── 01-plan.md        Approach/decisions/risks; /sd:feature's task outline (ADR 0022); append-only revisions
├── 02-tasks.md       Atomic tasks (5 core fields, plus Pattern refs etc. off their defaults - ADR 0023)
├── 03-decisions.md   Impact analysis from sd-code-explorer + debugger output
├── 04-artifacts/     Evidence: logs, queries, traces, baselines, ticket snapshots, donor snapshots
├── 05-retro.md       Append-only log: status transitions, surprises, follow-ups
├── 06-verify.md      /sd:verify result; gates the done transition
└── gate-briefs.md    Append-only record of what each /sd:feature and /sd:bug gate showed (ADR 0018)
```

This is not documentation written after the fact. It is the **input contract** every subagent reads. The implementer reads `02-tasks.md` to know what to edit. The reviewer reads `00-spec.md` to know what acceptance criteria to verify. Future engineers (and future Claude sessions) read all of it to understand why the code is shaped this way.

### Artifact ownership

Each file has one producing phase / agent and a defined set of downstream readers. The folder is
append-only memory, not scratch space:

| Artifact | Produced by | When | Read by |
|---|---|---|---|
| `00-spec.md` | `sd-spec-architect` (create); later sections filled in place by the workflow | Phase 1, then incrementally | every later phase + reviewer |
| `01-plan.md` | `sd-spec-architect` (plan; `STEP = outline` for feature) | feature Phase 3a / refactor plan phase | Gate 2, Phase 3b, `sd-implementer` |
| `02-tasks.md` | `sd-spec-architect` (plan; `STEP = expand` for feature) | feature Phase 3b, after Gate 2 / refactor plan phase | `sd-implementer` |
| `03-decisions.md` | `sd-code-explorer` (impact) + `sd-debugger` (hypotheses / verdicts); append-only | impact + investigation phases | `sd-implementer`, `sd-reviewer` |
| `04-artifacts/` | any agent (logs, baselines, repro evidence, ticket snapshots, donor snapshots) | throughout | any agent + future sessions |
| `05-retro.md` | main thread (status transitions); append-only | every gate transition | resume logic + future sessions |
| `gate-briefs.md` | main thread, from the `GATE_BRIEF` blocks of `sd-spec-architect` / `sd-reviewer`; append-only | every `/sd:feature` and `/sd:bug` gate pass, before it is shown | the user, `details` on resume, the e2e harness (file and, since SW-99, the transcript) |

The cross-phase fields inside `00-spec.md` are intentionally left empty at creation
(`<!-- Filled by Phase N -->`) so the workflow enforces sequencing - the architect does not pre-fill a
root cause the debugger has not yet confirmed.

---

## Spec lifecycle

```
                        +--> revive (with reason)
                        |       (only via /sd:spec revive)
                        v
draft -> approved -> in-progress -> done -> archived
                                  ^   |
                                  |   v
                                  +-- auto after N days configurable
```

| State | Meaning | Transition trigger |
|---|---|---|
| `draft` | Spec exists, not yet approved | `sd-spec-architect` creates it |
| `approved` | Reviewed; ready to plan | User explicit approval at Gate 1 |
| `in-progress` | Execution underway | Auto on plan approval (Gate 2) |
| `done` | Closed; retro written; CI green; awaiting release | User explicit approval at close-out |
| `archived` | Shipped in a release, or no active work | Auto after N days, `/sd:spec archive`, or `/sd:release` |

All transitions are logged to `05-retro.md` with timestamp + reason. Illegal transitions are refused by `/sd:spec status`.

---

## Cost-aware model assignment

Heavy reasoning (architecture, investigation, holistic review) uses `sonnet`. Mechanical work (read-only navigation, single atomic-task execution) uses `haiku`. The result is roughly:

| Workflow run | Typical cost | Sonnet calls | Haiku calls |
|---|---|---|---|
| `/sd:feature` (6 atomic tasks) | ~$2.00 - $3.00 | architect (spec + plan) + reviewer per task | explorer + implementer per task |
| `/sd:bug` (with investigation) | ~$1.00 - $2.00 | architect + debugger + reviewer | implementer |
| `/sd:rca` (no code) | ~$0.50 - $1.50 | architect + debugger (enum + verify) | (none) |
| `/sd:refactor` (3 batches) | ~$1.50 - $3.50 | architect + reviewer holistic | explorer + implementer per task |
| `/sd:perf` (3 hypotheses tried) | ~$2.00 - $4.00 | debugger (hotspot A + B per attempt) + reviewer | implementer |
| `/sd:explore` (single call) | ~$0.05 - $0.20 | (none) | explorer |
| `/sd:review` (standalone, 20 files) | ~$0.30 - $0.80 | reviewer | (none) |

These are rough ballparks. Actual cost depends on file sizes, MCP usage, and conversation length. The point is that workflow design - not aggressive prompting alone - keeps cost predictable.

## Hook invocation latency

Model calls are the dollar cost; hooks are the wall-clock cost. `spec-gate` runs on every
`Edit|Write|MultiEdit|Bash|PowerShell` (a shell command with no write marker exits before any
disk read), `handoff-integrity` after every `Edit|Write|MultiEdit` (even when disabled), `prompt-router` on every prompt, `subagent-retro` after every subagent,
`session-context` once per session entry point, `precompact-state` once per compaction,
`stop-gate` once per turn end (even when disabled - the process starts before it reads the
flag), and each
one is a fresh process: interpreter start-up, script parse, then the hook's own work.
The PowerShell twins pay far more start-up than the bash ones.

**Method.** `tests/hooks/measure-latency.ps1` spawns each PowerShell hook as a fresh child process
(`<flavor> -NoProfile -ExecutionPolicy Bypass -File <hook>.ps1`, the shipped wiring) against the
cases in `tests/hooks/fixtures/latency-selection.json`: for each hook, one gate-irrelevant case
(the common case) plus one or two that do real work. Each run gets a fresh copy of the case
workspace; the stopwatch covers process start to exit only. Two warm-up runs per case are
discarded. Every run, warm-up included, must match the case's `expected.json` outcome, or the
script fails rather than timing a hook that died early. Percentiles are nearest-rank, pooled
across a hook's cases. Reproduce with:

```powershell
./tests/hooks/measure-latency.ps1 -Iterations 30          # every flavor installed here
./tests/hooks/measure-latency.ps1 -Flavors powershell     # Windows PowerShell 5.1 only
```

**Measured p95, milliseconds** (2026-09-24, SW-50; CI rows are 20 iterations per case, two runs
each on commits `0ddb2b4` and `01cb099`; "powershell" is Windows PowerShell 5.1):

| Where | Flavor | `spec-gate` | `prompt-router` | `subagent-retro` |
|---|---|---|---|---|
| windows-latest (CI) | powershell | 490 / 510 | 465 / 474 | 522 / 534 |
| windows-latest (CI) | pwsh | 641 / 629 | 604 / 608 | 603 / 650 |
| macos-latest (CI) | pwsh | 575 / 510 | 468 / 471 | 558 / 518 |
| ubuntu-latest (CI) | pwsh | 360 / 509 | 316 / 425 | 375 / 536 |
| Linux container, 4 vCPU | pwsh | 548 | 446 | 578 |

`session-context` (SW-67) shipped after these runs, so it has no column. On one Windows
workstation (2026-09-26, 10 iterations per case) it measured p95 399 ms under powershell and
556 ms under pwsh, in line with `prompt-router`; its CI budget copies `prompt-router`'s.
`precompact-state` (SW-68) came later still. On the same workstation (2026-09-26, 15 iterations
per case) it measured p95 397 ms under powershell and 532 ms under pwsh, and it reuses
`session-context`'s budget. `stop-gate` (SW-69) measured p95 546 ms under powershell and 660 ms under pwsh
(2026-09-27, 15 iterations per case, same workstation) and reuses the same budget. With the
`/sd:feature` rules and their case in the selection (SW-100), it measured p95 543 ms under
powershell and 541 ms under pwsh (2026-10-22, 15 iterations per case, same workstation).
`handoff-integrity` (SW-70) measured p95 575 ms under powershell and 635 ms under pwsh (2026-09-27,
30 iterations per case, same workstation; `spec-gate` in the same run: 689 / 744 ms). Its 5.1
budget is 1200 ms. Enabled, it runs after every write-tool call, in addition to `spec-gate`.

For comparison, the bash `spec-gate` on the same Linux container measured p50 104 ms and p95
119 ms on the `block-protected-path` case (a shell loop timing 30 runs; the bash twins are not
covered by `measure-latency.ps1`).

**What the numbers say.**

- **No hook comes near its timeout.** The worst p95 anywhere is 650 ms, against 5 s
  (`spec-gate`, `handoff-integrity`, `prompt-router`, `session-context`, `precompact-state`, `stop-gate`) and 3 s (`subagent-retro`). An implement phase touching 40 files
  pays roughly 40 x 0.5 s = 20 s of `spec-gate` overhead, which is real but not a timeout risk.
- **pwsh is not faster everywhere.** On windows-latest, Windows PowerShell 5.1 beat pwsh by about
  20% on every hook. On a developer workstation measured earlier in SW-50, it was the reverse:
  `spec-gate` p50 was 1217 ms on 5.1 and 532 ms on pwsh. Start-up cost depends on the machine
  (native-image caches, antivirus scanning of the pwsh install, disk), so
  `templates/settings.template.json`'s `_pwsh_recommended` wiring is an option to measure, not a
  guaranteed win: run the script above with both flavors before switching.
- **Run-to-run noise is large.** The same ubuntu-latest runner type moved `spec-gate` p95 from
  360 to 509 ms between two consecutive runs. Budgets have to absorb that.

**The CI floor.** `specwright.manifest.json`'s `hookLatencyBudgets` declares a p95 budget per
hook and flavor, and the `Hook latency budget` CI step fails any run over it. Each budget is about
twice the worst CI p95 seen for that pair, rounded up to 100 ms: loose enough that shared-runner
noise never forces a raise, tight enough that a hook which doubles its cost fails. No budget may
exceed half the hook's `timeout`; the script checks that before measuring anything. The timeout
decision and its alternatives are in `docs/adr/0012-hook-latency-budget.md`.

---

## MCP integration

specwright is built around a small set of MCP servers most useful for spec-driven work. None are required; agents fall back gracefully.

### Recommended user scope (`~/.claude.json`)

| Server | Purpose | Used by |
|---|---|---|
| `context7` | Up-to-date library docs (avoids stale training-data examples) | spec-architect, implementer, debugger |
| `sequential-thinking` | Structured multi-step reasoning | debugger, reviewer |
| `tavily` | Web search for error signatures and library issues | debugger |
| `playwright` (optional) | E2E reproduction for `/sd:bug` | main thread |

### Recommended project scope (per-project `.mcp.json` or `project-config.json` flags)

| Server | Purpose | Used by |
|---|---|---|
| `atlassian` | Fetch JIRA tickets for `<ID>` arguments + snapshot ticket / related tickets / linked Confluence pages | spec-architect, commands |
| `gitnexus` | Fast symbol search, callers, call graph | code-explorer, debugger, reviewer |
| `database` (project-provided, e.g. `mssql`, `postgres`; SELECT/EXPLAIN only) | Inspect schema and query plans | main thread (debugger uses a read-only CLI client via `Bash`) |

The split exists because user-scope servers are generic (any project benefits from `context7`), while project-scope servers carry project-specific connection strings or credentials.

---

## Why the `sd:` prefix

Every command, agent, and (conceptually) namespaced asset uses the `sd:` prefix:

- `/sd:feature` instead of `/feature`.
- `sd-spec-architect` instead of `spec-architect`.

The prefix exists for three reasons:

1. **Collision avoidance.** A project may have its own `/feature` or `/review` slash command. `sd:` carves out a namespace.
2. **Discoverability.** Typing `/sd:` in Claude Code lists all 14 commands. The namespace is its own table of contents.
3. **Removability.** Uninstalling the engine removes everything under `sd/` subfolders, leaving the rest of `~/.claude/` intact.

---

## Stack-agnosticism in practice

The engine assumes nothing about your stack. Agents read `CLAUDE.md` and `.specs/constitution.md` at runtime; the implementer uses `commands.test` from project-config rather than hardcoding `dotnet test` or `npm test`.

Concrete example: the same `/sd:feature` workflow runs identically on...

**.NET project:**
```
commands.test = "dotnet test --no-build"
commands.lint = "dotnet format --verify-no-changes"
paths.src = "src"
constitution.§1.1 layers = Domain -> Application -> Infrastructure -> WebServer
```

**Node project:**
```
commands.test = "pnpm test"
commands.lint = "pnpm lint"
paths.src = "src"
constitution.§1.1 layers = entities -> use-cases -> adapters -> frameworks
```

The implementer agent reads `CLAUDE.md`, sees the test command, runs it. It sees the layer declaration in the constitution, respects it. The agent's prompt file (`agents/implementer.md`) contains zero hardcoded language names.

When this discipline slips - e.g. an agent writing `dotnet test` because that's what it saw last - it's a bug. File an issue.

---

## When NOT to use specwright

The system is overhead. The overhead pays off when:

- The project will live more than a few weeks.
- More than one engineer (including future-you) needs to understand prior decisions.
- Bugs reoccurring without root-cause documentation has been a real cost.
- Refactors landing without coverage gates has caused regressions.

The overhead does NOT pay off when:

- You're prototyping or doing throwaway work. Use `/sd:explore` if you want navigation, but skip the workflows.
- The project is tiny and read by only you. Plain Claude Code is faster.
- You don't intend to enforce gates. The system is built around discipline; without that intent, the gates feel like friction with no benefit.

Adopt it where it earns its keep. Skip it where it doesn't.
