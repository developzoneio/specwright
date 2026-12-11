# ADR 0039: `refine` at a plan gate revises the plan

- Status: accepted
- Date: 2026-12-11
- Source spec: Jira SW-135 (`FIX-plan-refine-feedback`, E12 / SW-87)
- Relates to: ADR 0022 (outline, then expand); ADR 0030 (the S lane); ADR 0037 and ADR 0038
  (the coverage counts and `UNCOVERED`)
- Supersedes: none. Extends ADR 0038: the same Mode 3 / Mode 2 mismatch, fixed there for the
  automated coverage call, is fixed here for the user's own `refine`.

## Context

Four plan gates offer `refine <feedback>`: `/sd:feature` Gate 2 (both faces) and Face S of Gate 1,
`/sd:port` Gate 4 and `/sd:refactor` Gate 4. Each one called `sd-spec-architect` with
`TASK = refine` (Mode 3), which may edit only `00-spec.md`, and then planned again. The second
planning call had no input for the feedback. So feedback such as "split T02" or "put the test in
T01" either became an unwanted spec edit or was lost, and the plan was written again from scratch.
The outcome depended on the model reading past its contract.

## Decision

**Mode 2 gains an optional input, `PLAN_FEEDBACK`.** A plan gate's `refine` calls `TASK = plan` with
the user's feedback, verbatim, and the same `SPEC`, `IMPACT`, `STEP`, `LANE` and `MODE` as the call
that wrote the plan. The architect revises the files on disk: it applies what the feedback asks
and leaves the rest as it is. `/sd:feature`, `/sd:port` and `/sd:refactor` each hold the call in one
`Plan revision` section that their plan gates point to. Spec gates (feature Gate 1, refactor Gate
1, port Gate 2, the bug and perf gates) stay on Mode 3.

**The architect decides whether the spec has to change.** Mode 2 still never edits `00-spec.md`.
When the feedback cannot be carried out under the spec as it is, the architect writes nothing and
returns `STATUS = needs-input` with a **spec-change** flag naming the change. The main thread runs
Mode 3 with that change alone, then calls Mode 2 again with the same feedback. It does so once; a
second flag is named to the user at the gate. The flag keeps this return apart from the decompose
proposal and the no-split flag, which are `needs-input` too, and it carries no `GATE_BRIEF` block.
Feedback that drops the only work covering a criterion counts as a spec change: the coverage call
would otherwise put that work straight back.

**A spec change made this way is shown.** A Gate 2 brief leaves out every decision the approved
spec settles, so an edit made after that approval would go unseen. The main thread lists it first
in the next brief.

**`UNCOVERED` stays a separate input, and the count runs after every revision.** One is a machine
count, the other the user's words, and they never share a call. After a revision, `/sd:feature`
runs the Coverage count and `/sd:port` its step 5 count, as before any presentation of the gate.
`/sd:refactor` counts no criterion coverage, so nothing is re-counted there.

Two alternatives were rejected:

- **The main thread decides between Mode 3 and Mode 2.** It would judge the feedback against a
  spec and a plan it may not have read in this session. The architect reads both anyway.
- **One input for both, replacing `UNCOVERED`.** Their rules conflict: `UNCOVERED` may only widen
  coverage, while feedback may remove a task.

## Consequences

- `refine` at a plan gate changes the plan as asked, and the spec only when it has to change.
- The plan survives a `refine`: rows and prose the feedback does not reach stay as they were.
- The invocations are visible to contract-lint. The old Face B bullet never said "invoke", so
  CL100-CL103 did not check it. Dropping `PLAN_FEEDBACK` from the Mode 2 input list now raises
  CL103 in each of them.
- e2e `26-feature-plan-refine` covers the path at Gate 2 Face A, with a new assertion type,
  `file-body-unchanged`. The spec-change route, Face B, Face S, port and refactor are covered by the
  prompt rules and contract-lint only.
- Not changed: a spec edit at refactor Gate 4 or port Gate 4 does not re-run the HARD gates before
  it (coverage, the fidelity tables). It did not before either.
- Known limit: a session that ends after `Reply: refine` and before the revision lands resumes at
  the gate with the old plan, so the user has to give the feedback again.
