# ADR 0040: precedent by concept - search for the idea before the folder, and show it at the gate

- Status: proposed
- Date: 2026-12-14
- Source spec: none yet (field report, below)
- Relates to: ADR 0018 (gate brief artifact); ADR 0022 (outline-first plan); ADR 0023 (lean task
  format, where `Pattern refs` became conditional)
- Supersedes: none

## Context

A user replayed a shipped feature of a .NET project through `/sd:feature` to compare the result
with the code the team had merged. Earlier specwright runs on the same project had produced code
the user called correct but "not like this codebase": invented concept names (Tracker, Observe,
Stamp), many one-line helpers, XML doc on every member. Reading the engine against the run showed
three gaps that let this happen. None is a model failure; each is something the engine never asks
for.

1. **The constitution template has no idiom rules.** §2 holds style, async, error handling and
   naming. Nothing says "use the words the codebase already uses" or "document only where the
   file does". The reviewer checks §2 and so never flags the drift. Adding a five-line idiom
   section to that project's constitution was enough for the next Gate 1 to cite the right
   precedents on its own and to write "no tracker, stamp or projector" into its constitution
   check.
2. **Precedents are searched by folder.** `sd-code-explorer`'s impact map and
   `sd-pattern-discipline` both `Glob` the target directory and sample up to 3 siblings. That shows
   the folder's layout. It does not show how the codebase already solves the idea: in the replay,
   the class the feature needed lived in a folder whose siblings had nothing like it, while the
   two places that already did the same thing (another API's sticky "lockable" state and the
   method that puts it on the finished data) were in other folders. A folder search cannot find
   them, and the impact map runs only after Gate 1 anyway.
3. **The gate brief hides departures from precedent.** At Gate 1 the architect cited
   `MatchOdds.Lockable`, a plain `bool` whose `Merge` copies the value, as its model, and then
   recommended a nullable `bool?` with an asymmetric merge rule. Its stated reason ("a plain bool
   would break absent-means-no-change") was false for that code path. The brief line showed the
   recommendation and the reason, but not that it departed from the precedent the spec itself
   named. A reviewer who has not opened the precedent cannot see the departure.

## Decision

**A concept search, owned by `sd-pattern-discipline`.** Name 2-4 domain terms of the behavior the
change adds, from the spec or ticket; `Grep` them across the source root; read at most 3 hits;
record `file:line - symbol - what to take from it`, or `none found (searched: <terms>)`. A
precedent found this way decides naming and shape; the folder sibling still decides placement and
layout. Budget: one `Grep` round, 3 files.

**The architect runs it at spec creation.** The feature template gains `## Precedents` between Why
and What. Every default in What that a precedent settles follows it or says why not, and a
departure the ticket cannot justify becomes an Open question. The search moves before Gate 1
because Gate 1 approves the behavior defaults, and those are where precedent matters most.

**The explorer runs it for the impact map.** It starts from the spec's `## Precedents`, checks the
paths, and searches for any idea the section misses. Its "Nearest similar implementations" is now
the concept result, any folder. `sd-code-explorer` loads `sd-pattern-discipline` for this.

**The gate brief shows the precedent.** A `GATE_BRIEF` `decision:` line may end with a fifth field,
`follows <name>` or `departs from <name>: <reason>`. The brief renders it as
`Precedent: follows <name>.` or `Precedent: departs from <name> - <reason>.`, by symbol or file,
never by `path:line` (the user-facing text rule). Within the same impact, a departing default ranks
above the others, ahead of reversibility.

**The constitution template gains §2.5 Codebase idiom**: precedent by concept, existing vocabulary
(with a placeholder for the project's examples), flat over clever, documentation follows the file,
reuse before writing. The reviewer's §2 check names it, and `sd-pattern-discipline` adds a WARN
for a new symbol that departs from the spec's `## Precedents` without a stated reason.

Alternatives rejected:

- **Make `Pattern refs` mandatory on every task.** It would add refs to edit-only tasks, where the
  file is already the precedent, and it acts at Gate 2, after the behavior defaults are approved.
- **A separate "precedent" gate or check.** The gate count is a contract; the precedent belongs on
  the decision it bears on, not in a new stop.
- **Let the implementer search by concept.** It runs on `haiku` and acts last; a missing precedent
  must be visible to the user before any code is written.
- **Fill §2.5 from the setup scan.** `/sd:setup` detects facts and never infers rules. The section
  ships with generic rules and one vocabulary placeholder for the user.

## Consequences

- Gate 1 of a feature shows, per decision, whether the default follows the codebase. A departure
  is ranked up and carries its reason, so a wrong reason can be checked against one named symbol.
- The architect spends one `Grep` round and up to 3 reads more per feature spec.
- `GATE_BRIEF` blocks without the fifth field stay valid. Specs created before this change have no
  `## Precedents` section; nothing checks for it, and the explorer falls back to its own search.
- Existing projects do not get §2.5 automatically: `/sd:setup` never overwrites a constitution.
  They add it by hand, through their own mutation protocol.
- Known gap: only the feature template has `## Precedents`. Bug and refactor specs keep the
  folder-first search until a field run shows the same drift there.
- Evidence is one field run. Re-check after the next few feature specs: the departure line should
  appear when a default departs, and the impact map's precedents should come from more than one
  folder.
