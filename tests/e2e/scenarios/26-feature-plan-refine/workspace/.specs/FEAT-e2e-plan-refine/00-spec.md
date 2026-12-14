---
id: FEAT-e2e-plan-refine
type: feature
status: approved
jira: none
created: 2026-12-11
complexity: M # set by the fixture author on purpose: no model escalation rule fires on M
linked_specs: []
---

# E2E plan-refine demo spec (outline drafted)

## Why

Seeded fixture spec for tests/e2e/scenarios/26-feature-plan-refine (SW-135). Gate 1 has passed and
the outline is written. The `complexity` value is set by the fixture author on purpose, not
measured.

## What

### SC-1: count all todos

- **Given** a `TodoService` holding two todos
- **When** a caller calls `countTodos()`
- **Then** it returns `2`

### SC-2: count completed todos

- **Given** a `TodoService` holding two todos, one completed
- **When** a caller calls `countDone()`
- **Then** it returns `1`

## Success criteria

- [ ] AC-1: `TodoService.countTodos()` returns the number of todos in the store.
- [ ] AC-2: `TodoService.countDone()` returns the number of completed todos in the store.

## Out of scope

- Any change to the domain or infrastructure layers.

## Constitution check

- Section 1.1 (dependency direction): both methods live in the Application layer and read only
  through the injected store.
