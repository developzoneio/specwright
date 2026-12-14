# ADR 0042: carrier before parameter - find what receivers already get; impact map states facts

- Status: proposed
- Date: 2026-12-14
- Source spec: none yet (field report, below)
- Relates to: ADR 0040 (precedent by concept, whose `departs from` field and ranking this reuses);
  ADR 0018 (gate brief artifact); ADR 0022 (outline-first plan)
- Supersedes: none

## Context

Run 1 of the replay behind ADR 0040 finished. The core design matched the shipped code: the same
class name and folder, the same per-bet-type flag, the same learning and stamping points. The one
large difference was how per-group state reaches the code that writes it.

- **Shipped**: the group updater owns the state and passes it through the constructor of the
  group snapshot, the object that already carries per-group context to every writer. 38 source
  files, +267/-22.
- **Run 1**: a new parameter on two shared updater interfaces, threaded through 3-4 private
  methods in 14 updaters and owned by 5 aggregates; one updater takes it unused. 43 source files,
  +389/-193, of which 213 changed lines are only the threading; 21 test files touched against 8.

The cause is visible in the artifacts, one step at a time:

1. **The explorer drew a design conclusion.** The impact map said the snapshot "is rebuilt every
   batch, so it cannot hold the sticky state". The first half is a fact. The second is a false
   inference: a short-lived carrier can hold a reference to longer-lived state.
   `sd-code-explorer` already says it does not opine, but nothing in the impact-map format stops a
   "so it cannot" clause.
2. **The architect inherited it.** The plan compared only the alternatives the explorer left open
   (DI scope, a pass through the top-level call, a setter, an optional parameter). The existing
   carrier was never listed, so it was never rejected for a reason anyone could check.
3. **Gate 2 showed the cost, not the smell.** The decision said "a new argument of every writer's
   update call ... about 15 existing test files need their calls updated". It ranked as an
   ordinary decision, and the user approved it.

ADR 0040's concept search would not have caught this. The missing precedent is not a domain term
("lockable") but a data path: how per-group context already reaches the writers.

## Decision

**A carrier search, owned by `sd-pattern-discipline`**, beside the concept search. It runs when
new state or context must reach existing code, and always before a plan adds a parameter to a
shared signature (an interface, abstract or virtual member, or a member with 3 or more callers or
implementations). Name the receivers; list what each already gets per call; find the object every
receiver already gets at the same scope; record it as
`file:line - <carrier> - built at <file:line>, reaches the receivers via <path>`. A carrier's own
lifetime is not a reason to reject it: what matters is what it can hold.

**The explorer reports carriers, as facts.** The impact map gains a `### Context carriers` section
(receivers, and what they already get), and the explorer gets an explicit rule: every line states
what the code does, never what a design can, cannot, should or must do.

**The architect lists every carrier as an alternative**, with the reason it is rejected, and reads
any "cannot / must" in the impact map as a claim to check against the cited code. A new parameter
on a shared signature while a carrier exists is a departure from that carrier, written with ADR
0040's fifth `decision:` field: `departs from <carrier>: <reason>`.

**The gate brief ranks a widened signature up.** In the precedent tie-break, a default that adds a
parameter to a shared signature ranks with the departures, whatever precedent it names. The
reviewer WARNs on a new shared-signature parameter when the plan lists no carrier and one reaches
every receiver.

Alternatives rejected:

- **Amend ADR 0040.** Its evidence and its search are about domain terms; this finding is a data
  path, found by a different search with a different trigger. One ADR per cause keeps each
  re-checkable on its own.
- **A validate or lint heuristic for "cannot / should / must" in impact maps.** Impact maps live in
  target projects, where only `/sd:spec validate` runs, and a word list would flag legitimate
  facts ("must be called before X" quoted from a comment). Revisit if the explicit rule is ignored
  in a later run.
- **Rank by the number of call sites or test files a decision touches.** The number is an estimate
  the architect writes in prose; "adds a parameter to a shared signature" is a property of the
  decision that can be checked against the outline's `Files`.
- **Let the implementer find the carrier.** It acts after Gate 2, on one task at a time, and by
  then the parameter is in every task's `Files`.

## Consequences

- A plan that threads a new value through shared signatures must say what it rejected and why,
  and Gate 2 shows that decision near the top with `Precedent: departs from <carrier> - ...`.
- The explorer spends a few more reads per impact map; the section is one line when the spec adds
  no value that existing code reads.
- No command, gate, manifest or lint rule changes: the field, the ranking slot and the skill
  wiring are ADR 0040's.
- Evidence is one field run. Run 2 of the replay (impact map deliberately unchanged) tests whether
  one Gate 2 `refine` recovers the shipped wiring; re-run Gate 2 on this change and compare the
  plan's alternatives, its decision line and the diff size with run 1.
