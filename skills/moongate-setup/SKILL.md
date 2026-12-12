---
name: moongate-setup
description: >-
  Set up or revise Moongate review policies and their offline regression cases.
  Use when a maintainer asks to install Moongate, translate repository guidance
  into review rules, test a proposed policy, or diagnose missed changes, false
  alarms, stale recordings or unstable decisions.
---

# Moongate setup

Help the maintainer decide which rules are worth using. Keep new rules advisory.
A policy, its reviewed examples and the model's recorded answers are three
separate inputs. The CI runner evaluates fixed questions. It never authors them.

## Choose a testable rule

Read the relevant contributor guidance and nested project instructions, then
inspect the source layout and existing tests, linters and workflows. Prefer an
existing deterministic check when it answers the question. A diff cannot
establish a process requirement such as whether someone ran a command.

For each useful question, identify the behavior that would violate the rule
and the evidence a reviewer needs to decide. Cite its source. Preserve unrelated
rules and IDs in `.moongate.json`. Follow the [policy schema](references/moongate.schema.json).

- Use narrow root-relative globs and exclusions. Companion files are exact
  paths. Include a whole file only when a change cannot be judged without it.
- Write distinct criteria for `violation`, `compliant` and `insufficient_evidence`.
  Phrase the finding as a specific next action for the maintainer.
- Pin a model for outcome tests. Leave cutoffs alone until there are examples
  to justify an experiment. Preserve existing severity unless changing it is
  part of the request.

## Build a small regression suite

Use a trusted Moongate CLI with `case`, `record` and `replay`. In a trusted
Moongate checkout the equivalent command is `node dist/moongate.js`.
Run from the repository under review with the required Git history available.

1. Find a known mistake, its fix, a clean lookalike or an unrelated change in
   committed history. Prefer examples whose expected behavior is established by
   tests, fixes or maintainer review. Identify which examples are constructed.
   If no violation exists, report that detection remains untested.
2. Run `moongate validate` and `moongate plan --base BASE --head HEAD`.
   Compare the selected paths and full context with the actual Git diff and the
   rule's purpose. Check missed files and unintended exposure. Keep source-bearing
   `--include-requests` output local.
3. Draft the [case suite](references/cases.schema.json) with
   `moongate case --id NAME --base BASE --head HEAD`. To extend a suite, use
   `--from .moongate.cases.json`. Review stdout before replacing the input.
   Verify the proposed scope independently. Use `"expect": {}` when no rule
   should run. An omitted `outcome` tests scope alone.
4. Supply `--label RULE=violation`, `--label RULE=compliant` or
   `--label RULE=review` for independently established expected decisions.
   The last label means a person should decide. Never derive expectations from
   model answers. If a judgment is uncertain, show the proposed label and the
   reason for a maintainer to review. Use `require_coverage` to require specific
   kinds of examples for every rule. Only ask for kinds the suite can establish.
5. Run `moongate replay`. Use `--against HEAD --require-expectations` for a
   working-tree policy edit when the same configuration path exists at HEAD.
   To compare two files, use `--baseline ORIGINAL --config CANDIDATE`.
   Use `--format markdown` for a shareable summary with the full log.
   Inspect policy changes, scope mismatches, missing answers, mistakes that
   passed, clean changes interrupted and decisions that changed across runs.

## Handle new evidence deliberately

`moongate record` without a cap is an offline preview. Add
`--reuse .moongate.answers.json` when recordings exist. Report what would be
sent, including other questions in a batch, and how many requests are needed.
A missing recording is an incomplete test. A scope-only suite still provides
value without credentials.

Keep API use, workflow changes and enabling blocking within the user's actual
authorization. A setup request alone needs no secrets or paid calls. When
recording is authorized, honor the approved request or spending limit, use the
environment credential, and add `--max-requests N`. Save stdout to a new file.
Validate it with `moongate replay --answers PATH`. A failed collection can emit
partial answers that can be resumed with `--reuse PATH`. Keep all runs, including
disagreements. The [answer schema](references/answers.schema.json) describes
the generated data.

For CI, prefer the keyless Action in `mode: replay` with full history and
read-only permissions. Keep any requested live review separate and trusted.
Explain gaps in the examples, operational failures and the effect of a proposed
policy change. Check proposed thresholds on fresh cases before recommending
them. A passing sample alone cannot justify enabling blocking.
