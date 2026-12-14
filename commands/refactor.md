---
description: Coverage-gated refactor workflow. Spec -> impact -> coverage -> plan -> batched execute -> holistic review. 6 hard gates.
argument-hint: <slug> [smell-type]
---

# /sd:refactor

Drives a behavior-preserving restructure. Refuses to touch code until coverage on affected files meets threshold. Each step keeps all tests green. Result under `.specs/REF-<slug>-<YYYYMMDD>/`.

**Arguments**:
- `$1` (required): slug, e.g. `extract-pricing-service`.
- `$2` (optional): smell type. One of `extract-method`, `extract-class`, `rename`, `inline`, `move`, `replace-conditional`, `reduce-coupling`, `other`.

Spec ID = `REF-<slug>-<YYYYMMDD>`.

---

## HARD RULES (read before every phase)

1. **Never refactor without adequate test coverage.** Default threshold: 80% line coverage on affected files. Configurable via `quality.refactorCoverageThreshold` in `project-config.json`.
2. **Each step keeps all tests green.** A red test is a stop condition - revert or fix before continuing.
3. **No opportunistic feature work.** Refactor = restructure. New behavior goes in a separate FEAT-* spec.
4. **Public API preserved unless the spec states otherwise.** If consumers exist, they must continue to work.

---

## State machine (resume behavior)

| Detected state | Action |
|---|---|
| Folder not found | Start at Phase 1 |
| `00-spec.md` status `draft` | Resume Phase 1 |
| status `approved`, no `03-decisions.md` | Resume Phase 2 |
| Impact mapped, coverage not measured | Resume Phase 3 |
| Coverage above threshold, no `02-tasks.md` | Resume Phase 4 |
| Tasks present with unchecked items | Resume Phase 5 |
| All tasks checked, no holistic review | Resume Phase 6 |
| status `done` | Refuse |

"Checked" and "unchecked" mean the task's check-off marker as defined in the "Check-off marker"
section of the **sd-atomic-task-format** skill - the one definition; do not invent a marker. Task
rows are evaluated only while status is `in-progress`: a `done` or `archived` spec resolves from its
frontmatter first and is never resumed from its task markers.

---

## Phase 0 - Bootstrap

1. Read `~/.claude/skills/sd/sd-bootstrap-guard/SKILL.md` and apply it before anything else here -
   it owns the Layer-2 reads and all of their messages (commands cannot load skills via
   frontmatter, so it is read at runtime). If that file is unreadable, STOP: "specwright install
   incomplete - bootstrap guard skill not found under `~/.claude/skills/sd/`. Re-run the installer."
2. Compute UTC date for spec ID.
3. Read coverage threshold from project-config or default to 80%.
4. Read `~/.claude/skills/sd/sd-model-escalation/SKILL.md`, then `refactor.md` beside it - not
   the skill's other files. They own the model escalation policy applied at Phase 2 step 0,
   Phase 4 step 0 and Phase 5 step 2; this file names only rule IDs and trigger inputs. If either
   file is unreadable, STOP: "specwright install incomplete - model escalation skill not found under
   `~/.claude/skills/sd/`. Re-run the installer."
5. Read `~/.claude/skills/sd/sd-gate-brief/SKILL.md`. It owns the gate brief artifact
   (`gate-briefs.md`), what each gate shows (its `/sd:refactor` part), the `details` option and the
   wording of every line the user reads, phase narration included. If that file is unreadable,
   STOP: "specwright install incomplete - gate brief skill not found under `~/.claude/skills/sd/`.
   Re-run the installer."
6. Detect state. Print resume plan.

---

## Phase 1 - Spec

1. Invoke `sd-spec-architect` with:
   - `TASK = create`
   - `TEMPLATE = refactor.template.md`
   - `SPEC_ID = REF-<slug>-<YYYYMMDD>`
   - `SMELL = <$2 or 'other'>`
2. Architect fills Smell/Driver, Current state (high level), Target state, **Invariants - MUST preserve** (concrete, checkable), Out of scope.
3. Architect leaves "Impact surface" TBD - Phase 2 fills it.

### ⛔ Gate 1 - Spec approval

STOP. The main thread writes the Gate 1 brief to `.specs/REF-<slug>-<YYYYMMDD>/gate-briefs.md`
from the architect's `GATE_BRIEF` block and the invariants in `00-spec.md`, per
**sd-gate-brief**, then shows it verbatim. Ask:

> Approve refactor spec REF-<slug>? (yes / refine <feedback> / details <target> / abort)

- `yes` -> status=`approved`, append to index, proceed.
- `refine <feedback>` -> loop with architect.
- `details <target>` -> print what the target names per **sd-gate-brief**, then ask again.
- `abort` -> status=`archived`, exit.

---

## Phase 2 - Impact

0. **Model escalation check.** Apply rule `ESC-REF-02` of **sd-model-escalation** (read in
   Phase 0). Trigger input: `mcp.gitnexus.enabled` of project-config.
1. Invoke `sd-code-explorer` (model: default, or as resolved by step 0) with:
   - `TASK = impact-map`
   - `SPEC = .specs/REF-<slug>-<YYYYMMDD>/00-spec.md`
   - `OUTPUT_TARGET = .specs/REF-<slug>-<YYYYMMDD>/03-decisions.md`
2. Explorer enumerates: direct callers, transitive callers (2-3 hop), test coverage scan of affected paths, DI / config grep, public API surface, risk assessment.
3. Every finding cites file:line.
4. Main thread appends the explorer's returned analysis to
   `.specs/REF-<slug>-<YYYYMMDD>/03-decisions.md` (create the file if missing; never overwrite
   existing content).

No gate here - read-only.

---

## Phase 3 - Coverage gate

1. Run coverage via `commands.coverage`. Filter to files listed in "Impact surface" and "Current state - Primary file".
2. Write the measured percentages to `00-spec.md` under "Test coverage prerequisite":
   - Current measured: `<N%>`
   - Gap: `<threshold - measured>`

### ⛔ Gate 2 - Coverage threshold met

STOP. This gate is HARD. Compare measured vs threshold, then the main thread writes the Gate 2
brief to `.specs/REF-<slug>-<YYYYMMDD>/gate-briefs.md` from the measurement Phase 3 wrote to
`00-spec.md`, per **sd-gate-brief**, and shows it verbatim. The brief takes one of two faces.

**Face A - measured >= threshold.** Ask:

> Coverage meets the bar for REF-<slug>. Continue to planning? (yes / details <target> / abort)

**Face B - measured < threshold.** Refactor is blocked. Ask:

> Coverage on affected files is <measured>%, below the <threshold>% bar. (add tests / exception <reason> / details <target> / abort)

- `yes` (Face A) -> proceed to Phase 4.
- `add tests` (Face B, recommended) -> enter the characterization sub-loop below.
- `exception <reason>` (Face B) -> lower the threshold for this spec as an explicit constitution
  exception: document the reduction and the reason in `05-retro.md`, log it as a constitution
  exception, then proceed to Phase 4.
- `details <target>` -> print what the target names per **sd-gate-brief**, then ask again.
- `abort` -> status=`archived`, exit.

Characterization sub-loop:
1. Identify uncovered branches via coverage report.
2. Invoke `sd-implementer` with `TASK_DETAILS = <characterization test task for the uncovered area>`, `SPEC_REF = .specs/REF-<slug>-<YYYYMMDD>/00-spec.md`, `WORKFLOW_TYPE = refactor`, `INVARIANTS = <invariants list from spec>` per uncovered area.
3. Each new test must FAIL FAST if current behavior changes - characterization tests pin the CURRENT behavior, correct or not.
4. Re-measure coverage and update "Test coverage prerequisite" in `00-spec.md`, then present
   Gate 3.

### ⛔ Gate 3 - Post-test coverage check

STOP. After characterization tests are added, re-run coverage. The main thread writes the Gate 3
brief to `.specs/REF-<slug>-<YYYYMMDD>/gate-briefs.md` from the new measurement and the tests the
implementer added, per **sd-gate-brief**, and shows it verbatim. The brief takes one of two faces.

**Face A - coverage now >= threshold.** Ask:

> Coverage now meets the bar for REF-<slug>. Continue to planning? (yes / details <target> / abort)

**Face B - still below.** Ask:

> Coverage on affected files is still <measured>%, below the <threshold>% bar. (add tests / exception <reason> / details <target> / abort)

- `yes` (Face A) -> proceed to Phase 4.
- `add tests` (Face B) -> loop through the characterization sub-loop, then this gate again.
- `exception <reason>` (Face B) -> as at Gate 2: document it in `05-retro.md` with the reason, log
  it as a constitution exception, proceed to Phase 4.
- `details <target>` -> print what the target names per **sd-gate-brief**, then ask again.
- `abort` -> status=`archived`, exit.

---

## Phase 4 - Plan parallel-safe tasks

0. **Model escalation check.** Apply rule `ESC-REF-04` of **sd-model-escalation** (read in
   Phase 0). Trigger inputs: the distinct files named by the Phase 2 impact analysis in
   `.specs/REF-<slug>-<YYYYMMDD>/03-decisions.md`, and the `paths.layers` entries of project-config
   those files fall under.
1. Invoke `sd-spec-architect` (model: default, or as resolved by step 0) with:
   - `TASK = plan`
   - `SPEC = .specs/REF-<slug>-<YYYYMMDD>/00-spec.md`
   - `IMPACT = .specs/REF-<slug>-<YYYYMMDD>/03-decisions.md`
   - `MODE = refactor`
2. Architect writes `01-plan.md` (sequencing) and `02-tasks.md`. Each task follows the
   **sd-atomic-task-format** skill (5 core fields, `Conflicts with` required in refactor mode,
   plus `Pattern refs`/`Estimated complexity`/`Reversibility` where its defaults say to write
   them, plus the skill's "Refactor mode" `Parallel batch` field - do not re-specify the format
   here). Tasks sharing a batch number must have disjoint file sets and no `Depends on` /
   `Conflicts with` relationship.

### Plan revision (`refine` at Gate 4)

Runs on `refine <feedback>` at Gate 4 (SW-135, ADR 0039). The plan on disk is revised with the
feedback, never written again from scratch.

1. Invoke `sd-spec-architect` (model: default, or as resolved by Phase 4 step 0, applied again for this
   call) with:
   - `TASK = plan`
   - `SPEC = .specs/REF-<slug>-<YYYYMMDD>/00-spec.md`
   - `IMPACT = .specs/REF-<slug>-<YYYYMMDD>/03-decisions.md`
   - `MODE = refactor`
   - `PLAN_FEEDBACK = <the user's feedback, verbatim>`
2. When it returns `needs-input` with a **spec-change** flag, it wrote nothing: the feedback cannot
   be carried out under the spec as it is. Apply that change and no other - never hand the plan
   feedback itself to this call, which would turn it into a spec edit:
   invoke `sd-spec-architect` with `TASK = refine`, `SPEC = .specs/REF-<slug>-<YYYYMMDD>/00-spec.md`,
   `FEEDBACK = <the spec change the architect named>`. Then run step 1 again with the same feedback.
   Once only: if the flag comes back, stop revising and name the spec change it still asks for in
   one line before the gate is presented.
3. Present Gate 4 again as a new brief section. The batch rule of Phase 4 step 2 still holds.

### ⛔ Gate 4 - Plan approval

STOP. The main thread writes the Gate 4 brief to `.specs/REF-<slug>-<YYYYMMDD>/gate-briefs.md`
from the architect's `GATE_BRIEF` block, with each task's batch from its `Parallel batch` field,
per **sd-gate-brief**, then shows it verbatim. Ask:

> Approve plan with <N> batches? (yes / refine <feedback> / details <target> / abort)

- `yes` -> status=`in-progress`, update index, proceed.
- `refine <feedback>` -> run **Plan revision** above with the feedback.
- `details <target>` -> print what the target names per **sd-gate-brief**, then ask again.
- `abort` -> status=`archived`, exit.

---

## Phase 5 - Execute batched

For each batch (up to 3 tasks in parallel):

1. **Pre-batch**: run full test suite. Must be green. If red, abort batch and surface failure - the baseline must be clean.
2. For each task in the batch:
   - **Model escalation check.** Before this task's first implementer call, apply rules
     `ESC-REF-05` and `ESC-REF-05b` of **sd-model-escalation** (read in Phase 0). Trigger inputs:
     the task block's `Estimated complexity` and `Reversibility` fields (absent reads as the
     default, per **sd-atomic-task-format**). The decision also covers this task's re-invocations
     when Gate 5 sends a red batch back for a fix.
   - Invoke `sd-implementer` (model: default, or as resolved above) with:
     - `TASK_DETAILS = <task block>`
     - `SPEC_REF = .specs/REF-<slug>-<YYYYMMDD>/00-spec.md`
     - `IMPACT_REF = .specs/REF-<slug>-<YYYYMMDD>/03-decisions.md`
     - `WORKFLOW_TYPE = refactor`
     - `INVARIANTS = <invariants list from spec>`
   - Implementer's constraint set is tightest in refactor mode: NO new public API, NO new feature, ONLY restructure.
3. **Post-batch**: run full test suite via `commands.test`. Save its output with the Write tool to
   `.specs/REF-<slug>-<YYYYMMDD>/04-artifacts/batches/batch-<b>-tests.txt`, `<b>` being the batch
   number, so the gate can print it verbatim.

### ⛔ Gate 5 - Tests green per batch

STOP after every batch. This gate is HARD. The main thread writes the Gate 5 brief to
`.specs/REF-<slug>-<YYYYMMDD>/gate-briefs.md` from the saved test output, per **sd-gate-brief**,
then shows it verbatim. The brief takes one of two faces.

**Face A - all green.** Ask:

> Batch <b> of <B> is green for REF-<slug>. Continue? (yes / details <target> / abort)

**Face B - any red.** Refuse to proceed. Ask:

> Batch <b> of <B> broke tests for REF-<slug>. (revert / fix / details <target> / abort)

- `yes` (Face A) -> check off the batch's tasks in `02-tasks.md` (set each `Status` line to `done`,
  per the "Check-off marker" section of the **sd-atomic-task-format** skill), proceed to next batch.
- `revert` (Face B) -> revert the batch's changes and re-run it.
- `fix` (Face B) -> route the failure to the implementer, then run the post-batch suite and this
  gate again. The point of batched-with-tests-between is to localize failures.
- `details <target>` -> print what the target names per **sd-gate-brief**, then ask again.
- `abort` -> status=`archived`, exit.

### Gate Re-plan (HARD) - adaptive re-plan on a plan-invalidating discovery

Reachable from Phase 5 (a batch reveals a task's premise is false or an invariant cannot be preserved
as planned) **and** Phase 6 (a holistic-review finding that the plan itself is wrong). Follow the
**sd-replan-loop** skill - the same protocol `/sd:feature` uses, defined there once. In brief:

1. STOP. The main thread writes the Re-plan brief (trigger, affected tasks, proposed delta) to
   `.specs/REF-<slug>-<YYYYMMDD>/gate-briefs.md` per **sd-gate-brief**, then shows it verbatim. Ask:

   > Re-plan REF-<slug>? Discovery: <trigger>. Affects <task IDs>. (approve / revise <feedback> / details <target> / abort task)

   `details <target>` prints what the target names per **sd-gate-brief**, then asks again.

<!-- contract-lint: allow CL102 - scoped re-plan passes REPLAN_SCOPE/REVISION instead of SPEC/IMPACT, per the Scoped re-plan sub-path documented in agents/spec-architect.md -->
2. `approve` -> invoke `sd-spec-architect` with `TASK = plan`, `MODE = refactor`,
   `REPLAN_SCOPE = <affected task IDs>`, `REVISION = R<n>`. It appends the `## Revisions` entry to
   `01-plan.md` (append-only; original plan prose untouched), regenerates ONLY the affected task
   blocks in `02-tasks.md` - preserving each task's `Parallel batch` field - and marks each
   `Revised-by: R<n>`. `revise` -> adjust and re-ask. `abort task` -> normal task abort.
3. Resume Phase 5 at the batch containing the first regenerated task. Re-check batch disjointness if a
   regenerated task's `Files` set changed.

Runs only while the spec is `in-progress`; never re-plans a `done` spec.

---

## Phase 6 - Holistic review

After all batches complete:

0. Run the full test suite via `commands.test`, lint via `commands.lint` and coverage via
   `commands.coverage`, filtered to the same files as Phase 3. Save the coverage output with the
   Write tool to `.specs/REF-<slug>-<YYYYMMDD>/04-artifacts/coverage/after-refactor.txt`. These
   are the measured results Gate 6 shows next to the review; the reviewer compares nothing it did
   not read.
1. Invoke `sd-reviewer` with:
   - `TASK_TYPE = holistic`
   - `SPEC_REF = .specs/REF-<slug>-<YYYYMMDD>/00-spec.md`
   - `INVARIANTS = <invariants list>`
   - `CHANGED_FILES = <all files touched across batches>`
2. Reviewer checks:
   - Invariants preserved (each one explicitly verified).
   - No new constitution exceptions introduced.
   - No public API drift (unless spec stated otherwise).
   - No opportunistic feature additions.
   - Test coverage did not decrease (step 0's measurement against the Phase 3 number).
   It ends its report with a `GATE_BRIEF` block for Gate 6, one `invariant:` line per invariant.

### ⛔ Gate 6 - Holistic review pass

STOP. The main thread logs every 🟡 SUGGEST to `05-retro.md` without asking, then writes the
Gate 6 brief to `.specs/REF-<slug>-<YYYYMMDD>/gate-briefs.md` from the reviewer's `GATE_BRIEF`
block plus the step 0 test, lint and coverage results, per **sd-gate-brief**, and shows it
verbatim. Ask:

> Refactor REF-<slug> ready for close-out? (yes / address findings / details <target> / abort)

- `yes` -> proceed; log each 🟠 WARN to `05-retro.md` as a follow-up.
- `address findings` -> route the findings, WARN included, to the implementer, then Phase 6 again.
- `details <target>` -> print what the target names per **sd-gate-brief**, then ask again.
- `abort` -> status=`archived`, exit.
- Any 🔴 BLOCK that is a **code defect** -> loop to implementer with the finding.
- Any 🔴 BLOCK that reveals the **plan itself was wrong** (e.g. a planned step cannot preserve an
  invariant) -> enter **Gate Re-plan** (Phase 5) with `Phase: review`, recording the wrong step as a
  revision and regenerating the affected tasks rather than hand-patching them.

---

## Phase 7 - Close-out

1. Append to `05-retro.md`, under a `## Close-out` heading (stop-gate reads it as evidence that
   Gate 6 was passed):
   - Tasks completed (count + IDs).
   - Coverage before / after.
   - Invariants verified (table).
   - Surprises (e.g. discovered dead code, unexpected callers).
   - Constitution exceptions (should be none).
2. **Spawned specs**: re-read the "Surprises" entry just written to 05-retro.md - dead code found,
   unexpected callers, invariants that needed propping up, a perf concern this refactor exposed.
   For each one, ask the user to reserve an ID and add a row to `00-spec.md`'s `## Spawned specs`
   table (`Reserved ID | Type | Title | Owner`). This is a prompt, not a gate: nothing deferred, or
   the user declines - leave the table at header + separator and proceed. Do NOT create the child
   specs here, and do NOT add a reserved ID to `.specs/index.md`; an index row exists only once
   the real spec directory does (see `/sd:spec`, "Index <-> folder symmetry").
3. Set status=`done`. Update index.
4. Print a 5-line summary to the user, worded per **sd-gate-brief**.

---

## Rules (hard constraints)

- Change `.specs/index.md` and any spec `status:` field with the Edit tool only - never a shell
  command (`sed -i`, `>`, `tee`, `Set-Content`). spec-gate checks an Edit-tool change (Rules 0,
  0b, 1) and records its `spec_transition`; a shell write skips both (SW-79).
- Gate 2 (Coverage) is HARD. No code edits until threshold met OR explicit exception logged.
- Gate 5 (Tests green per batch) is HARD. A red batch is reverted or fixed - never deferred.
- Implementer in refactor mode has the tightest scope discipline. Any "improvement" beyond restructuring is rejected.
- Public API preservation is verified by reviewer (Phase 6), not assumed.
- **Model escalation follows `sd-model-escalation` only.** Rules `ESC-REF-02` and `ESC-REF-04` are
  applied at Phase 2 step 0 and Phase 4 step 0, and `ESC-REF-05` / `ESC-REF-05b` at Phase 5 step 2;
  the ladder, precedence, `models.escalation` config and the `05-retro.md` line format live in the
  skill and are not restated here. Narrating a fired rule to the user follows **sd-gate-brief**.
- **Gate briefs and user-facing wording follow `sd-gate-brief` only.** Every gate above, Gate
  Re-plan included, writes its brief to `.specs/REF-<slug>-<YYYYMMDD>/gate-briefs.md` before
  showing it. The brief shape and language, the `details` targets and the rule for every line the
  user reads live in the skill and are not restated here.
- Max 3 parallel tasks per batch. More -> tests-between granularity is too coarse.
- Each batch's tests must finish before the next batch starts. No "tests run in background while next batch starts".
- **Gate Re-plan is a conditional gate, not a seventh always-on gate.** It fires only on a
  plan-invalidating discovery (Phase 5) or a plan-is-wrong BLOCK (Phase 6); a run that hits neither
  never sees it. `02-tasks.md` is re-planned only through it (the `sd-replan-loop` skill), never by a
  silent hand-edit, and never on a `done` spec. Revisions are append-only in `01-plan.md`.
