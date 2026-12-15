# sd-pattern-discipline

Pattern discovery and adherence rules for specwright. New code must read as if written by the
team that wrote the surrounding code. Applied by `sd-spec-architect` (the spec's `## Precedents`,
the plan's carrier alternatives and the tasks' `Pattern refs`), `sd-code-explorer` (the impact
map's precedents and context carriers), `sd-implementer`
(following them), and `sd-reviewer` (verifying conformance).

Read the section matching your role. The core rule applies to everyone.

---

## The core rule

Before writing new code, find the precedent. The codebase - not your training data - defines what
"idiomatic" means here. Discovery is always by sampling (Glob / Grep / Read of 1-3 files), never
by stack assumption. If the precedent and your habits disagree, the precedent wins.

Search for the idea before the folder. The files beside the target show how that folder is laid
out; they do not show how the codebase already solves the idea the change adds, which often lives
in another folder (another API, another view, another module). A precedent found by concept
decides naming and shape; a folder sibling decides placement and layout.

---

## Concept search (sd-spec-architect, sd-code-explorer)

Run it before choosing how a new behavior is built: the architect at spec creation, the explorer
for the impact map.

1. **Name the domain terms**: 2-4 nouns and verbs of the behavior the change adds (a field, a
   state, a rule), taken from the spec or the ticket, never invented. A ticket that says "same as
   X" names a term and a place.
2. **`Grep` each term** across the source root (`paths.src` in project-config, or the repository
   when it is unset), case-insensitive, file names only, skipping build output and dependencies.
3. **Pick 1-3 places** that already implement the same idea. Prefer production code to tests, and
   the place the spec or ticket names as the model.
4. **Read each one around the hit** and record `file:line - symbol - what to take from it`: the
   name, the shape (where the state lives, where the value is set, how it is reset) and the rule it
   implements.
5. **Nothing found**: record `none found (searched: <terms>)`, so no later reader repeats it.

Budget: one `Grep` round for the terms and at most 3 files read. Verify every cited path exists.

---

## Carrier search (sd-spec-architect, sd-code-explorer)

A concept search finds how the codebase solves an idea. It does not find how a value reaches the
code that needs it: that precedent is a data path, not a domain term. Run the carrier search
whenever a change makes new state or context reach code that already exists, and always before a
plan adds a parameter to a **shared signature**: an interface, abstract or virtual member, or a
member with 3 or more callers or implementations.

1. **Name the receivers**: the existing methods that must read the new value.
2. **List what each receiver already gets per call**: its parameters, the context or snapshot
   objects among them, and the fields its owner was built with. The explorer's impact map lists
   them under "Context carriers"; start there.
3. **Find the common carrier**: an object every receiver already gets, built at the same scope
   as the new value (per request, per batch, per group). Record
   `file:line - <carrier> - built at <file:line>, reaches the receivers via <path>`.
4. **Judge lifetime by what the carrier can hold, not by how long it lives.** A carrier rebuilt
   every batch can still hold a reference to state that lives longer. Reject a carrier only for a
   reason that holds on this code path, and write the reason down.
5. **Nothing found**: record `none found (receivers: <names>)`.

The plan lists every carrier found as an alternative, with the reason it is rejected. A new
parameter on a shared signature while a carrier exists is a departure from that carrier: its
`decision:` line says `departs from <carrier>: <reason>` (see **sd-gate-brief**). Budget: the
impact map's callers plus at most 3 files read.

---

## Discovering precedents (sd-spec-architect)

For every task that creates a new file or introduces a new public symbol:

- **Concept first** -> start from the spec's `## Precedents` and the impact map's "Nearest similar
  implementations". When the task adds an idea neither covers, run the concept search above.
- **New file** -> `Glob` the target directory (and the nearest sibling directory if the target is
  new or sparse). Pick the 1-3 existing files closest in role to what the task creates. Those are
  the `Pattern refs`.
- **New symbol** (class / function / endpoint / handler / etc.) -> `Grep` for existing symbols of
  the same kind. Observe the naming morphology (prefix, suffix, casing, pluralization) and cite
  one representative example.
- **New utility / helper** -> search for an existing equivalent FIRST (`Grep` the domain noun and
  verb). If found, the ref says "reuse this - do not write a new one". If not found, state what
  was searched so the implementer does not repeat the search.
- **Budget**: max 3 sampled files per target directory. Verify every ref exists (`Glob` or `Read`)
  before citing it - a hallucinated precedent is worse than none.

## Authoring Pattern refs (sd-spec-architect)

- Field format lives in **sd-atomic-task-format**. Each ref is `file:line` plus a one-line
  instruction of WHAT to mirror ("mirror handler structure and registration", "name after this
  precedent", "reuse this helper - do not duplicate").
- Required for any task that creates a new file or introduces a new public symbol.
- `none` is acceptable only for tasks that exclusively edit existing files - there, the file
  itself is the precedent.

---

## Following patterns (sd-implementer)

- Read every file cited in `Pattern refs` BEFORE creating or editing anything. Cap: 3 files.
- **Creating a new file**: mirror the closest ref - file placement, header / import organization,
  member ordering, naming, and where its test file lives.
- **Naming a new symbol**: follow the morphology of the cited precedent, not your default style.
- **Before writing any helper not named in the task**: ONE `Grep` for an existing equivalent.
  Found -> use it. Not found -> write it, and note the search in your summary.
- **Stale refs**: line numbers may have drifted since planning. Treat a ref as file + nearby
  region. If the cited symbol moved, `Grep` its name once. If the file is gone, fall back to the
  nearest sibling file and note the substitution in your summary - do NOT stop for ref drift.
- **Conflict**: if a Pattern ref contradicts the constitution, the constitution wins. Follow the
  constitution and surface the mismatch in your summary.

---

## Verifying conformance (sd-reviewer)

- For each NEW file in the changeset: compare it against the task's `Pattern refs` (or the
  nearest sibling file if the task has none). State explicitly what you compared against (`file`).
- Deviation from an explicit Pattern ref -> WARN, anchored to the task block.
- A new symbol whose name or shape departs from a precedent in the spec's `## Precedents`, where
  the spec states no reason for departing -> WARN, citing the precedent's `file:line`.
- A new parameter on a shared signature (see "Carrier search") where the plan lists no carrier
  alternative and a carrier reaches every receiver -> WARN, citing the carrier's `file:line`.
- Convention drift with no Pattern ref and no constitution anchor -> SUGGEST.
- A new utility duplicating an existing one -> WARN, citing both `file:line`.
- Never BLOCK solely because a task lacks a `Pattern refs` field. The field is required only when
  a task creates a new file or introduces a new public symbol (marked `(new)` / `(new symbol)` on
  the task's `Files` entry, per **sd-atomic-task-format**); a missing one on such a task is a
  spec-authoring defect, not a defect in the code under review - it belongs to `/sd:spec validate`
  as `SL060` (WARN), and older specs predate the requirement entirely. Reviewing the code against
  the nearest sibling file is the right response; failing the review is not.

---

## Anti-patterns

- **Taking the folder sibling as the only precedent for a new idea.** It shows the layout of the
  folder, not how the codebase solves the idea. Run the concept search.
- **Threading a new parameter through a shared signature before checking what the receivers
  already get.** The cost shows up as every implementation and its tests changing for one value.
  Run the carrier search.
- **Inventing a "better" structure than the precedent.** Consistency beats local optimality. If
  the precedent is genuinely bad, surface it - do not silently diverge.
- **Scanning the repo broadly.** 1-3 reference files, sampled and cited. Pattern discovery is a
  bounded read, not an audit.
- **Citing precedents from memory.** Verify the file exists before citing it.
- **Writing a helper without one search for an existing equivalent.** Duplicated utilities are
  how codebases rot.
- **Treating Pattern refs as optional reading.** They are part of the task contract, same as
  `Acceptance`.
