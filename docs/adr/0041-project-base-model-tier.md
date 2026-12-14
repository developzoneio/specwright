# ADR 0041: project base tier - `models.agents` raises an agent's default model per project

- Status: proposed
- Date: 2026-12-14
- Source spec: none yet (field report, ADR 0040's run)
- Relates to: ADR 0002 (complexity triage, the escalation origin); ADR 0013 (the `model` parameter
  is honored per invocation); ADR 0014 (escalation-line lint)
- Supersedes: none

## Context

`templates/project-config.template.json` has shipped a `models` block with `main`,
`subagent_default`, `subagent_reasoning` and `subagent_execution`. Nothing in the engine reads
them: no command, agent, skill, hook or script. The served tier comes only from agent frontmatter
(`sd-implementer` and `sd-code-explorer` on `haiku`) and the trigger rows of
`sd-model-escalation`. A user who sets `subagent_execution: "sonnet"` believes the implementer runs
on sonnet, and it does not.

The field run behind ADR 0040 made the need concrete. On a codebase whose idiom is strict, the
implementer follows `Pattern refs` but still writes in its own voice. The only lever was
`Estimated complexity: L` on each task, which misstates the task's size to buy a model, and which
the architect sets, not the project.

## Decision

**`models.agents` sets a per-project base tier**: a map from agent name to alias, for example
`{"sd-implementer": "sonnet"}`. Wherever a command says `model: default`, the default is the base
tier, and the main thread passes it as the `model` parameter (ADR 0013's mechanism) on every
invocation in a workflow that reads `sd-model-escalation`.

- **Raise only.** A value at or below the frontmatter tier changes nothing. Lowering would break
  the `From` column of every trigger row and the escalation-line validator built on it (ADR 0014).
  Cost stays capped by `ceiling`.
- **Capped by `ceiling`**, never below the frontmatter tier.
- **Independent of `escalation.enabled`.** Turning escalation off stops the rows, not a tier the
  project asked for on every call.
- **Rows on top.** A row fires only when the base is below its `To`. Because the base only raises
  and the ladder has one rung per row, a row that fires always starts from the frontmatter tier, so
  `escalation:` lines and their validator are unchanged.
- **Logged once per run** as `model-base: <agent> <from> -> <base> (project-config)` with the
  `capped` and `unapplied` suffixes of the escalation lines. The line does not start with
  `escalation:`, so `validate-escalation-lines` ignores it.
- **The four dead keys are removed from the template.** They are left alone in existing projects,
  where they keep doing nothing; `models.agents` absent means frontmatter for every agent.

Alternatives rejected:

- **Wire the old keys** (`subagent_execution` for explorer and implementer, `subagent_reasoning`
  for the rest). Role groups do not match the trigger rows, which are per agent, and `main` names
  the session model, which the engine never selects.
- **Delete the block and change nothing else.** Honest, but leaves projects with a strict idiom no
  lever but misstating task size.
- **Allow lowering.** No field run asked for it, and it needs a second contract for the row
  `From` column.

## Consequences

- A project can run `sd-implementer` on sonnet with one line, and the retro shows that it did.
- `/sd:review` and `/sd:adr` do not read `sd-model-escalation` and still invoke at the frontmatter
  tier. Known gap; wire them if a project asks for a raised reviewer or docs-writer.
- Served-model evidence for the base tier is not yet recorded. Re-run ADR 0013's probe
  (`tests/e2e/probe-model-override.ps1`) with a `models.agents` entry before this ADR is accepted.
