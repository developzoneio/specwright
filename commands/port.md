---
description: Fidelity-first port workflow. Bridge -> freeze -> survey -> tables -> pin -> plan -> execute batched -> parity -> close. 6 hard gates.
argument-hint: <slug> --from <contract-artifact-or-in-repo-path> --scope <endpoint|module|feature|pattern> [--snapshot contract|contract+source]
---

# /sd:port

Drives a fidelity-first port: reproduces a donor implementation inside this host repo, with every
departure from the donor form recorded as a citable deviation rather than a preference. Result
under `.specs/PORT-<slug>-<YYYYMMDD>/`. Reads `sd-port-fidelity` for the tables, artifacts, and
hunk vocabulary this file wires together - it does not restate them.

**Arguments**: `<slug> --from <contract-artifact-or-in-repo-path> --scope
<endpoint|module|feature|pattern> [--snapshot contract|contract+source]`. Spec ID =
`PORT-<slug>-<YYYYMMDD>`.

---

## HARD RULES (read before every phase)

1. **The donor is the specification.** Every departure is a row in the deviation table, or it is a
   defect (sd-port-fidelity core rule).
2. **The snapshot is evidence, never a copy source, and never edited.** It is quarantined the
   moment it is frozen.
3. **`--scope` is explicit.** Phase 0 asks when it is omitted. Nothing infers it - a wrong
   inference changes the parity mechanism.
4. **Port policy is Layer 2.** This file never states a policy - it reads the host's
   `.specs/constitution.md` and reports what it found, or the documented default.
5. **No opportunistic fix.** A donor defect is reproduced as-is and recorded under `## Spawned
   specs` - never fixed inline unless a group-4 deviation was agreed at Gate 2 before
   implementation began.

---

## State machine (resume behavior)

| Condition | State | Action |
|---|---|---|
| No `.specs/PORT-<slug>-<YYYYMMDD>/` dir | `not-found` | Start Phase 1 |
| `00-spec.md` exists, no `04-artifacts/source/MANIFEST.md` | `spec-drafted` | Resume Phase 2 |
| `MANIFEST.md` present, `Frozen: yes`, tables still carry `<<...>>` tokens | `frozen` | Resume Phase 3 |
| Tables filled, status `draft` | `tables-drafted` | Present Gate 2 |
| status `approved`, no `## Behavior pinning` in `03-decisions.md` | `approved` | Resume Phase 5 |
| Pinned, no `02-tasks.md` | `pinned` | Resume Phase 6 |
| `02-tasks.md` has unchecked tasks | `in-progress` | Resume Phase 7 at next unchecked task |
| All tasks checked, no `04-artifacts/parity/INDEX.md` | `tasks-complete` | Resume Phase 8 |
| Parity clean, status not `done` | `parity-clean` | Resume Phase 9 |
| status `done` | `done` | Print summary, exit |
| status `archived` | `archived` | Print archived notice, exit |

"Checked" and "unchecked" mean the task's check-off marker as defined in the "Check-off marker"
section of the **sd-atomic-task-format** skill - the one definition; do not invent a marker. Task
rows are evaluated only while status is `in-progress`: a `done` or `archived` spec resolves from its
frontmatter first and is never resumed from its task markers.

---

## Phase 0 - Bootstrap (always runs)

1. Read `~/.claude/skills/sd/sd-bootstrap-guard/SKILL.md` and apply it before anything else here -
   it owns the Layer-2 reads and all of their messages (commands cannot load skills via
   frontmatter, so it is read at runtime). If that file is unreadable, STOP: "specwright install
   incomplete - bootstrap guard skill not found under `~/.claude/skills/sd/`. Re-run the installer."
2. **Parse arguments**: `<slug>`; `--from <value>`; `--scope <endpoint|module|feature|pattern>`;
   `--snapshot <contract|contract+source>` (default `contract`).
   - `--scope` absent or not one of the four values -> ask the user to pick one. Never infer it.
   - `--from` absent -> STOP: "`--from` is required: a bridged contract artifact (cross-repo) or an
     in-repo path/symbol (intra-repo)."
   - `--snapshot` present and not one of the two values -> STOP naming the two legal forms.
3. **Select topology from `--from`** - the rest of the pipeline is identical either way:
   - Resolves to a directory or file containing a `contract.md` with frontmatter `type:
     port-extraction` -> topology = `bridged`.
   - Resolves to a path or symbol inside this working tree -> topology = `in-repo`.
   - Neither -> STOP naming both accepted forms.
4. Compute the UTC date and the spec ID `PORT-<slug>-<YYYYMMDD>`.
5. **Read the port policy.** Scan `.specs/constitution.md` for the first heading (any level) whose
   text contains "Port policy" (case-insensitive). Effective policy = that section's body.
6. **State the effective policy in output, always** - including the fallback:
   ```
   Effective port policy: <constitution heading> "<section body, or a one-line summary of it>"
   -- or, when no such section exists --
   Effective port policy: default - structural mirror (sd-port-fidelity core rule); no "Port
   policy" section found in .specs/constitution.md
   Scope: <scope>   Topology: <bridged|in-repo>   Snapshot mode: <contract|contract+source>
   ```
7. Read `~/.claude/skills/sd/sd-model-escalation/SKILL.md`, then `port.md` beside it - not the
   skill's other files. They own the model escalation policy applied at Phase 1 and Phase 6 step
   2; this file names only rule IDs and trigger inputs. If either file is unreadable, STOP: "specwright install incomplete - model escalation skill not
   found under `~/.claude/skills/sd/`. Re-run the installer."
8. Read `~/.claude/skills/sd/sd-gate-brief/SKILL.md`. It owns the gate brief artifact
   (`gate-briefs.md`), what each gate shows (its `/sd:port` part), the `details` option and the
   wording of every user-facing line; this file names only the gates it applies to. If that file
   is unreadable, STOP: "specwright install incomplete - gate brief skill not found under
   `~/.claude/skills/sd/`. Re-run the installer."
9. Detect state from the table above. Print the resume plan.

---

## Phase 1 - Consume the bridged contract, or extract in-repo

### Branch A - topology `bridged`

1. Read the bundle at `--from`. Validate all eight fixed sections of `sd-code-explorer`'s
   port-extract output (Entry surface, Output surface, Member closure, Complement set,
   Collaborators, Non-obvious invariants, Dead paths on this entry point, Precedent conventions). A
   section that is absent, or neither filled nor an explicit `None found (searched: ...)`, is
   incomplete - STOP naming it and telling the user to re-run `/sd:explore --port <entry> --scope
   <scope>` in the donor repo.
2. `Member closure` reported as `None found` is a failure of the extraction itself (the entry point
   could not be resolved), never a legitimately empty closure - STOP if you see it.
3. A `source_commit` reading `dirty (...)` is a WARN, not a STOP - record it as an Open question in
   the spec once created.
4. `--snapshot contract+source` with no `source/` subtree in the bundle -> STOP.
5. Read the bundle's `escalation_line` frontmatter value: the donor-side `/sd:explore --port`
   decision for rule `ESC-PORT-01` of **sd-model-escalation**. Hold it for step 6 under "Both
   branches". `none` -> nothing to carry. Key absent -> WARN "the bundle predates the donor-side model
   escalation record - nothing to carry" and carry nothing.

### Branch B - topology `in-repo`

1. **Model escalation check, then the extraction.** Apply rule `ESC-PORT-01` of
   **sd-model-escalation** (read in Phase 0). Trigger inputs: `GITNEXUS_AVAILABLE` and `SCOPE`
   below. The spec does not exist yet - hold the decision for step 6 under "Both branches".
   Invoke `sd-code-explorer` (model: default, or as resolved above) with:
   - `TASK = port-extract`
   - `ENTRY_POINT = <the --from value>`
   - `SCOPE = <scope from Phase 0>`
   - `GITNEXUS_AVAILABLE = <true|false from project-config.mcp.gitnexus.enabled>`
2. Apply the same eight-section validation as Branch A to the returned output.

### Both branches - create the spec

3. If `ticket.system == "jira"` and `<slug>` matches `ticket.pattern`, fetch the ticket via
   `mcp__atlassian__getJiraIssue`. If MCP unavailable, ask the user for a paste or proceed without
   one.
4. Invoke `sd-spec-architect` with:
   - `TASK = create`
   - `TEMPLATE = port.template.md`
   - `SPEC_ID = PORT-<slug>-<YYYYMMDD>`
   - `SOURCE_REPO = <donor identity from the contract (Branch A), or this repo's identity (Branch B)>`
   - `SOURCE_COMMIT = <source_commit from the contract/extraction>`
   - `DONOR_SCOPE = <scope from Phase 0>`
   - `TICKET_CONTEXT = <fetched or pasted, when applicable>`
5. Architect fills Why / Donor provenance / Behavioral contract (7 fixed rows) / Behavioral
   invariants (from the extraction's Non-obvious invariants section), leaves the three fidelity
   tables' `<<...>>` rows for Phase 4, leaves `AC-1` verbatim. Register in `.specs/index.md` at
   status `draft`.
6. **Write the held `ESC-PORT-01` decision.** Append it to the new spec's `05-retro.md` per
   **sd-model-escalation**'s logging contract: Branch A copies the bundle's `escalation_line`
   verbatim, Branch B writes the decision it made at its step 1. Nothing held -> write nothing.

No gate here - Gate 1 covers the freeze that follows in Phase 2, not the raw extraction.

---

## Phase 2 - Freeze the snapshot

Main-thread file operations only - this command's `Write` tool is not escalated to any subagent.

1. Create `.specs/PORT-<slug>-<YYYYMMDD>/04-artifacts/source/`. Copy the bridged bundle verbatim,
   per `sd-port-fidelity`'s "Byte-exact copies": `contract.md` always; the `source/` tree too
   under `snapshot: contract+source`. For an `in-repo` topology, copy each distinct `Donor path`
   named in Member closure and Complement set once.
2. Per copied file: sha256 (lowercase hex) and byte count, of the original; the copy must hash the
   same.
3. Write `04-artifacts/source/MANIFEST.md` in the exact format `sd-port-fidelity`'s "Snapshot
   manifest format" defines - header fields plus the six-column table, `Member ranges` as
   `<ordinal>: <member> <firstLine>-<lastLine>`, semicolon-separated, contiguous from 1.
4. Append every file under `source/`, plus `MANIFEST.md` itself, as an **individual literal
   string** to `paths.protected` in `.claude/project-config.json`. Exact-string match, never a
   glob - the enumeration is the mechanism. Idempotent: skip entries already present.
5. Fill the spec's `Frozen:` line: `yes - <N> path(s) appended to paths.protected on <YYYY-MM-DD>`.
6. **Snapshot-visibility warning, never an edit.** If the host's build, lint, or coverage
   configuration has no exclusion covering `.specs/`, print a WARN naming each config file found
   and the exclusion it needs. This command warns; it never edits that configuration.

### ⛔ Gate 1 - Donor set frozen (HARD)

STOP. The main thread writes the Gate 1 brief to `.specs/PORT-<slug>-<YYYYMMDD>/gate-briefs.md` from
`MANIFEST.md` (file and member counts, its own sha256), the `paths.protected` entries appended,
the effective port policy and the warnings of Phases 0 to 2, per **sd-gate-brief**, then shows it
verbatim. Ask:

> Donor set frozen for PORT-<slug>: <N> file(s), <M> member range(s). Proceed on this frozen set? (yes / re-capture <reason> / details <target> / abort)

- `yes` -> permitted only when every copied file hashes the same as its original; then proceed to
  Phase 3.
- `re-capture <reason>` -> delete `04-artifacts/source/`, remove exactly the `paths.protected`
  entries this phase appended, return to Phase 1. The next pass is a new brief section.
- `details <target>` -> print what the target names per **sd-gate-brief**, then ask again.
- `abort` -> stop the workflow. Leave the spec at status `draft`; re-invoking resumes here.

This gate is HARD. Nothing downstream reads a donor file outside the frozen set, and no later
phase re-captures silently - re-capture is a decision made here, deliberately, or not at all.

---

## Phase 3 - Host survey

1. Invoke `sd-code-explorer` with:
   - `TASK = impact-map`
   - `SPEC = .specs/PORT-<slug>-<YYYYMMDD>/00-spec.md`
   - `OUTPUT_TARGET = .specs/PORT-<slug>-<YYYYMMDD>/03-decisions.md`
2. Its "Precedents & conventions" section is the host precedent sampling this phase needs. Main
   thread appends the returned analysis to `03-decisions.md` (create the file if missing; never
   overwrite existing content).
3. **Systematic host-constitution scan** (main thread, pattern-based - not a read-through). For
   each numbered constitution rule that states a mechanically checkable pattern (naming, layer
   direction, a forbidden construct, error handling, async style), derive a grep pattern from the
   rule text and run it over `04-artifacts/source/`. Append to `03-decisions.md`:

   ```markdown
   ## Host-constitution scan

   | Rule | Pattern used | Snapshot path:line | Donor form | Proposed host form |
   |---|---|---|---|---|
   ```

   Every applicable rule appears with its result, including `no hits` - the scan's coverage must be
   auditable. A rule with no mechanically checkable pattern is listed as `not mechanically checkable
   - manual review at Gate 2`. Each hit row pre-populates a group-2 deviation row for Phase 4,
   citing the `§N.M` the rule carries.

No gate here - the survey is informational. The user reviews it via the tables at Gate 2.

---

## Phase 4 - Author the three fidelity tables

1. Invoke `sd-spec-architect` with:
   - `TASK = refine`
   - `SPEC = .specs/PORT-<slug>-<YYYYMMDD>/00-spec.md`
   - `FEEDBACK = <fill the three fidelity tables - see below>`

   The feedback text: fill the Path mapping table, Member manifest, and Deviation table per
   `sd-port-fidelity`'s completeness conditions, sourced from `04-artifacts/source/MANIFEST.md` and
   the Host-constitution scan rows in `03-decisions.md`. Cite snapshot paths, never donor-repo
   paths. Every scan row becomes a group-2 deviation row or is explained under Open questions. Fill
   `AC-2` onward; leave `AC-1` verbatim.
2. **Main thread counts the three completeness conditions mechanically** - it counts and matches,
   it never judges a reason (sd-port-fidelity's own discipline). Compute `unmapped` = (manifest
   members with no Member-manifest row) + (Member-manifest rows whose `Host path` has no path-
   mapping row) + (non-`ported` rows naming a `Deviation ID` absent from the deviation table).
3. Run `/sd:spec validate PORT-<slug>-<YYYYMMDD>`. The `SL080`-`SL083` rules must report zero
   BLOCK. It runs as a workflow step, so it prints no report of its own (see `/sd:spec`,
   "Output").

### ⛔ Gate 2 - Fidelity tables complete, zero unmapped (HARD)

STOP. The main thread writes the Gate 2 brief to `.specs/PORT-<slug>-<YYYYMMDD>/gate-briefs.md` from the
three tables, the counts of step 2 and the `/sd:spec validate` verdict, per **sd-gate-brief**,
then shows it verbatim. Ask:

> PORT-<slug>: <P> path rows, <M>/<T> members mapped, <D> deviation rows, <U> unmapped. Approve the fidelity tables? (yes / refine <feedback> / details <target> / abort)

- `yes` -> permitted only when `<U>` is 0, every author-fill `<<...>>` token is gone, and
  `/sd:spec validate` reports zero BLOCK. Set status=`approved` in `00-spec.md` and
  `.specs/index.md`; proceed to Phase 5.
- `refine <feedback>` -> loop through step 1. The next pass is a new brief section.
- `details <target>` -> print what the target names per **sd-gate-brief**, then ask again.
- `abort` -> stop the workflow. Leave the spec at status `draft`.

This gate is HARD. An incomplete table is refused by count, without a discussion of intent.

---

## Phase 5 - Pin behavior before host code exists

**Mechanism by scope** - record the choice and its reason under a new `## Behavior pinning`
section in `03-decisions.md`:

- `endpoint` -> a **contract test suite** runnable against both donor and host. Assertions
  reference only the Entry surface and Output surface rows of the Behavioral contract table; the
  target address/transport is supplied by a single parameter.
- `module` -> **characterization tests** over an interface-typed construction seam. The subject is
  constructed through exactly one factory method typed to the interface, so re-pointing
  donor -> host changes that one method and nothing else; assertion bodies stay **byte-identical**,
  proven by diffing the two test files and showing the diff touches only the factory method.
- `feature` -> whichever of the above the surface allows. State the choice and why; prefer the
  contract suite when both are possible.
- `pattern` -> **skipped.** Record `Phase 5 skipped - scope is pattern; there is no donor instance
  to pin against.` The gate below still runs and records the skip; the empty-diff proof still runs.

1. Write the pinning tests under `paths.tests`. Name every file written on a `Pinning files:` line
   of the `## Behavior pinning` section (`Pinning files: none` when skipped). Phase 8 treats them
   per `sd-port-fidelity`'s "Pinning files" section.
2. Invoke `sd-implementer` with:
   - `TASK_DETAILS = <the pinning-test task block>`
   - `SPEC_REF = .specs/PORT-<slug>-<YYYYMMDD>/00-spec.md`
   - `IMPACT_REF = .specs/PORT-<slug>-<YYYYMMDD>/03-decisions.md`
   - `WORKFLOW_TYPE = port`
3. Run the pinned tests via `commands.test`. Save the output with the Write tool to
   `.specs/PORT-<slug>-<YYYYMMDD>/04-artifacts/pinning/pinned-tests.txt`, so the gate can print it verbatim.
4. **Prove the host production tree is unmodified.** Run `git diff --quiet --` over every path in
   `paths.src` and every `paths.layers[].path`, then `git status --porcelain --` over the same set
   to catch untracked additions. Both must return empty. Save each command and its output (or
   `(empty)`) with the Write tool to `.specs/PORT-<slug>-<YYYYMMDD>/04-artifacts/pinning/tree-check.txt`.
5. Once the tests are green, copy each pinning file, per `sd-port-fidelity`'s "Byte-exact
   copies", to
   `.specs/PORT-<slug>-<YYYYMMDD>/04-artifacts/pinning/as-pinned/<path, / replaced by __>`. A
   `re-pin` pass overwrites the copies. Record `Pinned copies: <n> of <n> byte-identical` in the
   `## Behavior pinning` section, `<n>` being the files whose copy hashes the same as the original.

### ⛔ Gate 3 - Behavior pinned and green (HARD)

STOP. The main thread writes the Gate 3 brief to `.specs/PORT-<slug>-<YYYYMMDD>/gate-briefs.md` from the
`## Behavior pinning` section, `pinned-tests.txt` and `tree-check.txt`, per **sd-gate-brief**,
then shows it verbatim. Ask:

> PORT-<slug> pinned via <mechanism>: tests green, host production tree unmodified. Proceed to planning? (yes / re-pin <feedback> / details <target> / abort)

- `yes` -> permitted only when the pinned tests are green, both tree checks returned empty, AND
  `Pinned copies:` reads `<n> of <n>`. A lossy copy is named in the brief's `Recommended: re-pin`
  reason.
- If either tree check returns output, this gate refuses and lists the dirty paths - a dirty
  production tree makes the Phase 8 parity diff unattributable. Commit or revert those changes
  under their own spec first, then re-run the check.
- `re-pin <feedback>` -> return to step 1. The next pass is a new brief section.
- `details <target>` -> print what the target names per **sd-gate-brief**, then ask again.
- `abort` -> stop the workflow. Leave the spec at status `approved`.

This gate is HARD, including for `scope = pattern` - it presents the recorded skip reason and asks
the same question; the empty-diff proof is never skipped.

---

## Phase 6 - Plan atomic tasks

1. **Port-mode complexity triage**, computed by the main thread - `sd-spec-architect`'s
   self-assessment is feature-only, so do not expect `STATUS = needs-input` from it here.
   - **Metric: the number of deviation-table rows requiring adaptation** - every row in the
     Deviation table, counted once. Threshold: **> 8**, mirroring the feature-plan task threshold's
     shape.
   - **Rationale**, recorded verbatim in `01-plan.md` under `## Complexity triage (port mode)`: the
     existing decompose thresholds count impacted files and distinct production layers. In a port
     the impacted-file count equals the donor's file count by construction, and the layer spread is
     inherited from the donor, so both trip on nearly every port regardless of how much judgment the
     work needs. The quantity that actually scales with judgment is the number of departures from
     the donor form - a 40-file mechanical mirror with two deviations is easier than a 3-file port
     with fifteen. Record metric name, value, threshold, and verdict.
   - Over threshold: present a split at Gate 4, partitioned along disjoint `Host path` rows (each
     child owns a set of path-mapping rows plus the deviation IDs those rows reference), or a
     no-split flag. Under threshold: normal plan, zero added friction.
2. **Model escalation check, then the plan.** Apply rule `ESC-PORT-06` of
   **sd-model-escalation** (read in Phase 0). Trigger input: the port decompose metric computed in
   step 1 (deviation rows requiring adaptation). Invoke `sd-spec-architect` (model: default, or as
   resolved above) with:
   - `TASK = plan`
   - `SPEC = .specs/PORT-<slug>-<YYYYMMDD>/00-spec.md`
   - `IMPACT = .specs/PORT-<slug>-<YYYYMMDD>/03-decisions.md`
3. **Port task-block requirements.** Every block carries the 5 core fields of
   **sd-atomic-task-format** plus `Pattern refs` (always, per port mode); three fields are
   constrained in port mode:
   - **`Pattern refs` points at the snapshot member range**, never prose and never a host sibling.
     Format: `` `04-artifacts/source/<snapshot path>:<first>-<last>` - member <ordinal>
     `<Member>`; reproduce structurally. `` Resolve the range through `MANIFEST.md`'s `Member
     ranges` by `(Snapshot path, Ordinal)` - the Member manifest table carries no line-range column
     of its own.
   - **`Acceptance` carries the licensed-deviation list**, as nested bullets:
     ```
     - Licensed deviations: D03, D07   (or: none)
     - Anything not on that list is reproduced as-is from the cited member range.
     ```
   - **`Covers`** cites `AC-1` plus any `AC-<n>` the task proves.
   - **A whole-port criterion goes on the last task of the last batch.** A criterion about the
     port as a whole, not about one member (the donor left untouched, nothing imports it), has no
     member task of its own. List it in the `Covers` of the last task of the last batch: that
     batch's full-suite run and the Phase 8 parity review are what prove it. That task's
     `Acceptance` names the evidence path: a pinned test that asserts the criterion, or else the
     parity index `.specs/PORT-<slug>-<YYYYMMDD>/04-artifacts/parity/INDEX.md`, which Phase 9 cites
     as it does for `AC-1`. Never add a task with no member range just to carry a criterion.
   - **A pinning-file edit is never a task of its own.** When the Phase 5 mechanism needs one
     (re-pointing a characterization test's construction-seam factory from donor to host), the
     pinning file goes in the `Files` of the last task of the batch whose `Host path` the seam
     constructs, and that task's `Acceptance` gains a nested bullet:
     `- Pinning file <path>: only the construction-seam factory method changes.` A contract
     suite takes its target as a parameter and needs no edit, so it adds nothing to any task.
   - A task block missing the snapshot-range `Pattern refs` or the licensed-deviation list, or a
     task whose `Files` name only pinning files, is a **planning defect**. Do not execute it -
     return to step 2 naming the defective task IDs.
4. **Batching unit** (no new task field): a batch is the set of tasks whose `Files` name the same
   `Host path` from the path-mapping table, executed in `Ordinal` order; batches run in
   path-mapping row order. A pinning file is not a `Host path` and never forms a batch: its edit
   rides in the batch of the host path it pins, so that batch's full-suite run checks the pinned
   suite against the host.
5. **Main thread counts criterion coverage mechanically** (SW-134, ADR 0037) - it counts and
   matches, as Phase 4 step 2 counts `unmapped`, and never judges whether a task really proves a
   criterion. Compute `uncovered` = the `AC-<n>` lines of `00-spec.md` whose ID is listed in no
   task block's `Covers` in `02-tasks.md` (parsing shapes as in `/sd:verify`). When `uncovered` is
   above 0, invoke `sd-spec-architect` once more in plan mode (ADR 0038: `refine` edits only
   `00-spec.md`, and the gap is in the plan) with:
   - `TASK = plan`
   - `SPEC = .specs/PORT-<slug>-<YYYYMMDD>/00-spec.md`
   - `IMPACT = .specs/PORT-<slug>-<YYYYMMDD>/03-decisions.md`
   - `UNCOVERED = <the uncovered criteria, verbatim, with step 3's whole-port rule>`

   Then re-run step 3's planning-defect check and count again. The count that stands goes to
   Gate 4. Any line the user reads about this step names a criterion by what it requires, never by
   its `AC-` ID (**sd-gate-brief**, "User-facing text").

### Plan revision (`refine` at Gate 4)

Runs on `refine <feedback>` at Gate 4 (SW-135, ADR 0039). The plan on disk is revised with the
feedback, never written again from scratch.

1. Invoke `sd-spec-architect` (model: default, or as resolved by Phase 6 step 2, applied again for this
   call) with:
   - `TASK = plan`
   - `SPEC = .specs/PORT-<slug>-<YYYYMMDD>/00-spec.md`
   - `IMPACT = .specs/PORT-<slug>-<YYYYMMDD>/03-decisions.md`
   - `PLAN_FEEDBACK = <the user's feedback, verbatim>` - `UNCOVERED` is never passed in this call.
2. When it returns `needs-input` with a **spec-change** flag, it wrote nothing: the feedback cannot
   be carried out under the spec as it is. Apply that change and no other - never hand the plan
   feedback itself to this call, which would turn it into a spec edit:
   invoke `sd-spec-architect` with `TASK = refine`, `SPEC = .specs/PORT-<slug>-<YYYYMMDD>/00-spec.md`,
   `FEEDBACK = <the spec change the architect named>`. Then run step 1 again with the same feedback.
   Once only: if the flag comes back, stop revising and name the spec change it still asks for in
   one line before the gate is presented.
3. After every revision, run the planning-defect check of Phase 6 step 3 and the coverage count of
   Phase 6 step 5; when the spec changed, recompute the metric of Phase 6 step 1 too. Then present
   Gate 4 again as a new brief section.

### ⛔ Gate 4 - Plan approval

STOP. The main thread writes the Gate 4 brief to `.specs/PORT-<slug>-<YYYYMMDD>/gate-briefs.md` from the
architect's `GATE_BRIEF` block, the port decompose metric of step 1 with its verdict and the
`uncovered` count of step 5, per **sd-gate-brief**, then shows it verbatim. Ask:

> Approve plan for PORT-<slug>? (<N> tasks, <D> deviation rows requiring adaptation, <C> criteria with no task) (yes / refine <feedback> / details <target> / abort)

- `yes` -> permitted only when `<C>` is 0. Set status=`in-progress` in `00-spec.md` and
  `.specs/index.md`; proceed to Phase 7. While `<C>` is above 0, record the reply as refused per
  **sd-gate-brief**, refuse it in one line that names
  each uncovered criterion in plain words, then ask again: the plan is incomplete, and `refine` is
  how it gets a covering task.
- `refine <feedback>` -> run **Plan revision** above with the feedback.
- `details <target>` -> print what the target names per **sd-gate-brief**, then ask again.
- `abort` -> stop the workflow. Leave the spec at status `approved`.

This is the standard plan approval - the same shape as `/sd:feature` Gate 2 Face A. It is not one
of the four no-override gates. Refusing `yes` on an uncovered criterion is a count, like Gate 2's
`unmapped`, not a judgment of the plan.

---

## Phase 7 - Execute batched

Process batches from `02-tasks.md` in path-mapping row order. For each unchecked task in the
current batch:

1. **Pre-flight**: re-read `00-spec.md`, the task block, the cited snapshot member range under
   `04-artifacts/source/`, and the deviation rows the task licenses.
2. Invoke `sd-implementer` with:
   - `TASK_DETAILS = <full task block>`
   - `SPEC_REF = .specs/PORT-<slug>-<YYYYMMDD>/00-spec.md`
   - `IMPACT_REF = .specs/PORT-<slug>-<YYYYMMDD>/03-decisions.md`
   - `WORKFLOW_TYPE = port`
3. Run the task's test via `commands.test`.
4. **Self-check** (main thread, no per-task reviewer - same cost argument as `/sd:feature` Phase
   4): only files in `Files` were touched; the diff touches only what the cited member range
   accounts for, or a licensed deviation row; a pinning file in `Files` differs from its pinned
   copy only in the construction-seam factory method; the test passes.
5. Check off the task in `02-tasks.md` (set its `Status` line to `done`, per the "Check-off
   marker" section of the **sd-atomic-task-format** skill). Log one line to `05-retro.md`:
   `T<NN>: <status> - <note>`.
6. **Post-batch**: after the batch's last task, run the full suite via `commands.test`, the Phase 5
   pinned suite included. Save its output with the Write tool to
   `.specs/PORT-<slug>-<YYYYMMDD>/04-artifacts/batches/batch-<n>-tests.txt`, `<n>` being the batch number, so the gate
   can print it verbatim.

### ⛔ Gate 5 - Batch tests green

STOP after every batch. The main thread writes the Gate 5 brief to
`.specs/PORT-<slug>-<YYYYMMDD>/gate-briefs.md` from the saved batch output, per **sd-gate-brief**, then shows it
verbatim. The brief takes one of two faces.

**Face A - tests and pinned suite green.** Ask:

> Batch <n> of PORT-<slug>: tests green, pinned suite green. (continue / details <target> / abort)

**Face B - anything red.** Refuse to proceed. Ask:

> Batch <n> of PORT-<slug> is red. (revert batch / details <target> / abort)

- `continue` (Face A) -> check off the batch, start the next one.
- `revert batch` (Face B) -> revert the batch, re-plan the offending task, retry. The retried batch
  is a new brief section.
- `details <target>` -> print what the target names per **sd-gate-brief**, then ask again.
- `abort` -> stop the workflow. Leave the spec at status `in-progress`.

A red batch is reverted or fixed, never deferred - batched-with-tests-between exists to localize
the failure.

Move to the next batch. Repeat until every batch is checked off.

---

## Phase 8 - Justified-diff parity review

1. **Main thread generates `04-artifacts/parity/`** per `sd-port-fidelity`'s "Parity artifacts"
   section: one unified diff per non-`omit` path-mapping row (snapshot side first, host side
   second, at least 3 lines of context), file name = `Host path` with `/` replaced by `__`, suffix
   `.diff`; an all-deletion diff for a row whose host file is absent; an all-addition diff for
   every changeset file with no mapping row; a pinning diff for each file on the `Pinning files:`
   line; `INDEX.md` at the parity root, columns `Diff file | Snapshot path | Host path | Mapping
   row`. Regenerated and overwritten every run - nothing under `parity/` is frozen or appended to
   `paths.protected`. A row whose diff could not be produced says so in its `Mapping row` cell
   rather than being dropped.
2. Run `commands.test` and `commands.lint`.
3. Invoke `sd-reviewer` with:
   - `TASK_TYPE = port-parity`
   - `SPEC_REF = .specs/PORT-<slug>-<YYYYMMDD>/00-spec.md`
   - `DIFF_REF = .specs/PORT-<slug>-<YYYYMMDD>/04-artifacts/parity/INDEX.md`
   - `CHANGED_FILES = <all host files changed across every batch, less the pinning files>`
   - `SNAPSHOT_REF = .specs/PORT-<slug>-<YYYYMMDD>/04-artifacts/source/`
4. Save the reviewer's report, without its `GATE_BRIEF` block, with the Write tool to
   `.specs/PORT-<slug>-<YYYYMMDD>/04-artifacts/parity/REPORT.md`. Like the rest of `parity/`, it is overwritten on every
   run. Log its suggestions to `05-retro.md`.

### ⛔ Gate 6 - Justified-diff parity (HARD)

STOP. The main thread writes the Gate 6 brief to `.specs/PORT-<slug>-<YYYYMMDD>/gate-briefs.md` from the
reviewer's `GATE_BRIEF` block and the test and lint results of step 2, per **sd-gate-brief**,
then shows it verbatim: the `justified` count as a single number, each `unjustified` / `missing` /
`extra` / `overreached` finding, member completeness and the files outside the path mapping. A
hunk is named by its host file and the member it touches.

**Case A - zero BLOCK.** Ask:

> PORT-<slug> parity clean: <J> justified hunks, members <n>/<n>, no unmapped file. Proceed to close-out? (yes / re-run parity / details <target> / abort)

**Case B - one or more BLOCK.** The gate refuses close-out. Exactly two resolutions exist. Ask:

> PORT-<slug> parity: <B> BLOCK finding(s). Choose a resolution: (revert-to-snapshot <hunks> / add-deviation <rows> / re-run parity / details <target>)

- `revert-to-snapshot <hunks>` -> route the named hunks to `sd-implementer` to restore the
  snapshot form (for a pinning file, its pinned copy), regenerate `04-artifacts/parity/`,
  re-invoke the reviewer.
- `add-deviation <rows>` -> route to `sd-spec-architect` (`TASK = refine`) to add rows whose group
  and citation hold up, regenerate, re-invoke.
- `re-run parity` -> regenerate and re-invoke with no spec or code change.
- `details <target>` -> print what the target names per **sd-gate-brief**, then ask again.
- Every parity run after the first presents this gate as a new brief section.

This gate is HARD and has no override. Deriving the missing rows from the unexplained hunks is not
a resolution - it makes the diff justify itself.

---

## Phase 9 - Close-out

1. Tick each `AC-<n>` checkbox only against evidence logged to `05-retro.md`. `AC-1`'s evidence is
   the clean parity report - cite `04-artifacts/parity/INDEX.md` and the reviewer verdict. Never
   tick a box just to make a verification check pass.
2. Run `/sd:verify PORT-<slug>-<YYYYMMDD>`. It must report `result: pass`.
   - On FAIL: address the findings, then re-run until it passes. Do NOT proceed on fail.
     - Uncovered criterion (a criterion no task `Covers`, which Phase 6 step 5 should have
       caught): the plan is incomplete, so enter **Gate Re-plan** below with `Phase: verify`,
       scoped to the task that will cover it - per Phase 6 step 3, the last task of the last batch
       for a whole-port criterion. Never edit `02-tasks.md` by hand and never tick the box.
     - Failing tests -> back to Phase 7, at the batch whose host path fails.
     - Unchecked criterion whose evidence is already in hand but not cited (a pinned test, the
       parity report) -> cite it in `05-retro.md` per step 1 and check the box.
     - Unchecked criterion with no evidence yet -> route back to the phase that produces it.
3. Write to `05-retro.md` under `## PR description block`: the deviation table copied verbatim
   (each row is already PR-ready), the Donor + Commit lines from `MANIFEST.md`, the license
   obligation from Donor provenance, and `<n>/<total>` members ported.
4. **Spawned specs**: ensure one row in `00-spec.md`'s `## Spawned specs` per donor defect
   reproduced deliberately (a group-4 deviation is not one - it was already agreed and applied).
   Reserve the IDs and print the follow-up commands (e.g. `/sd:bug <slug>`) for the user to run
   separately; do not create the children from this workflow.
5. **Divergence record**, appended to `05-retro.md` under `## Divergence record`: every deviation
   ID with its group, citation, and the hunks it covered; every donor defect reproduced as-is with
   its reserved follow-up ID; the snapshot commit.
6. Set status=`done` in `00-spec.md` and `.specs/index.md`.
7. Print the closing summary in the shape **sd-gate-brief** gives it (its `/sd:port` part).

### Gate Re-plan (HARD) - an uncovered criterion at close-out

Reachable from Phase 9 step 2 only, when the verify report names an uncovered criterion
(`Phase: verify`). Follow the **sd-replan-loop** skill - the same protocol `/sd:feature` uses,
defined there once. In brief:

1. STOP. The main thread writes the Re-plan brief (trigger, affected tasks, proposed delta) to
   `.specs/PORT-<slug>-<YYYYMMDD>/gate-briefs.md` per **sd-gate-brief**, then shows it verbatim. Ask:

   > Re-plan PORT-<slug>? Discovery: <trigger>. Affects <task IDs>. (approve / revise <feedback> / details <target> / abort task)

   - `approve` -> proceed. `revise` -> adjust the delta and re-ask. `abort task` -> leave the spec
     at status `in-progress` and stop; the criterion stays unchecked.
   - `details <target>` -> print what the target names per **sd-gate-brief**, then ask again.
<!-- contract-lint: allow CL102 - scoped re-plan passes REPLAN_SCOPE/REVISION instead of SPEC/IMPACT, per the Scoped re-plan sub-path documented in agents/spec-architect.md -->
2. Invoke `sd-spec-architect` with `TASK = plan`, `REPLAN_SCOPE = <affected task IDs>`,
   `REVISION = R<n>` (next contiguous number). It appends the `## Revisions` entry to `01-plan.md`
   (append-only; the plan prose and `## Complexity triage (port mode)` are never edited),
   regenerates ONLY the affected task blocks in `02-tasks.md` and marks each `Revised-by: R<n>`. A
   regenerated block meets every Phase 6 step 3 requirement; one that does not is a planning
   defect, returned to the architect the same way.
3. **The parity artifacts are stale.** Remove `.specs/PORT-<slug>-<YYYYMMDD>/04-artifacts/parity/`:
   it describes a changeset that is about to change, and nothing under it is frozen. The state
   machine then reads the spec as `in-progress`, and Phase 8 regenerates the folder.
4. Resume Phase 7 at the batch holding the first regenerated task; the tasks the revision did not
   touch stay checked. That batch, Gate 5, Phase 8 and Gate 6 run again, each a new brief pass,
   then Phase 9.

This gate runs only while the spec is `in-progress` - it never re-plans a `done` spec.

---

## Rules (hard constraints)

- Change `.specs/index.md` and any spec `status:` field with the Edit tool only - never a shell
  command (`sed -i`, `>`, `tee`, `Set-Content`). spec-gate checks an Edit-tool change (Rules 0,
  0b, 1) and records its `spec_transition`; a shell write skips both (SW-79).
- Phase 0 always runs, even on resume.
- Gates 1, 2, 3, and 6 are HARD - no override path. Gates 4 and 5 are ordinary approvals; the
  workflow still declares 6 total gates.
- **Gate Re-plan is a conditional gate, not a seventh always-on gate.** It fires only on an
  uncovered criterion at close-out (Phase 9); a run that never hits one never sees it. It is HARD
  when it fires. A criterion found uncovered at close-out reaches `02-tasks.md` only through it
  (the `sd-replan-loop` skill), never by a hand-edit, and never on a `done` spec.
- `--scope` is never inferred. `--from`'s form (bridged artifact vs in-repo path) selects topology
  only - every phase after Phase 1 is identical regardless of which one was used.
- Port policy is Layer 2. This file never states one; it reads and reports the host's, or the
  documented default (structural mirror).
- The snapshot is immutable evidence once frozen. Re-freezing happens only through Gate 1's
  `re-capture` resolution.
- **Lifecycle**: this workflow drives `draft -> approved -> in-progress -> done` and takes no other
  edge. `abort` at any gate leaves the spec at its current state - it never jumps to `archived`,
  which `/sd:spec status` reaches only from `done`. This is a deliberate divergence from
  `/sd:feature` and `/sd:refactor`, which use a `draft -> archived` shortcut on abort; a port spec
  aborted mid-flight resumes exactly where it left off instead.
- No hardcoded stack command anywhere: tests, build, lint, and coverage come from `commands.test` /
  `commands.build` / `commands.lint` / `commands.coverage`; paths from `paths.src` / `paths.tests` /
  `paths.layers` / `paths.protected`.
- Model references are aliases only (`sonnet`, `haiku`, `opus`, `inherit`) - never a full model ID.
- **Model escalation follows `sd-model-escalation` only.** Rule `ESC-PORT-01` is applied at
  Phase 1 (Branch B; carried from the bundle in Branch A) and `ESC-PORT-06` at Phase 6 step 2. The
  Phase 5 and Phase 7 `sd-implementer` calls run at the default, a decision recorded in the skill;
  the ladder, precedence, `models.escalation` config and the `05-retro.md` line format live in the
  skill and are not restated here. Narrating a fired rule to the user follows **sd-gate-brief**.
- **Gate briefs and user-facing wording follow `sd-gate-brief` only.** Every gate above writes its
  brief to `.specs/PORT-<slug>-<YYYYMMDD>/gate-briefs.md` before showing it. The brief shape and
  language, the `details` targets and the rule for every line the user reads live in the skill and
  are not restated here; the fidelity tables and the hunk vocabulary stay in `sd-port-fidelity`.
- Snapshot visibility: this command warns about host tooling globbing `.specs/` and never edits the
  host's build, lint, or coverage configuration.
- Implementer touches only files declared in the task's `Files` list. Any scope creep -> stop,
  surface to main thread, log to retro.
- Out of scope: `--sync` / re-port drift detection, multi-donor ports.
- All files under `.specs/PORT-<slug>-<YYYYMMDD>/` are written in UTF-8 with no BOM, except
  byte-exact copies, which keep the original's bytes.
