# Moongate

> Semantic CI gatekeeper: MoonBit runner, TypeSafe Jev decisions.

---

## 1. Premise

Repository guidelines in `CLAUDE.md`, `AGENTS.md`, or `CONTRIBUTING.md` are passive prose:
- AI agents (Claude Code, Cursor, Copilot) drift and ignore them.
- Human contributors rarely memorise subtle architectural rules.
- Generative LLM review bots emit unstructured prose that cannot reliably gate CI.

**Moongate** turns those guidelines into structured, evaluated rules:
- **Runner**: MoonBit native binary, no generative model, no plugin runtime.
- **Decision engine**: **Jev** (TypeSafe System One) returning a fixed Choice label with a probability distribution and a confidence value.
- **Boundary**: rule *authoring* happens in an interactive assistant skill. CI only *evaluates* committed rules.

Findings are **advisory by default**. A rule blocks CI only when its author marks it `blocking` and states explicit thresholds.

---

## 2. Architecture

```
                    AHEAD-OF-TIME (AOT) SETUP
       CLAUDE.md / AGENTS.md + local repository context
                               |
                  skills/moongate-setup (assistant)
                   - triages deterministic vs semantic
                   - writes Choice rubrics and globs
                   - runs `moongate validate` (no API call)
                               |
                        .moongate.json  (committed)

                     RUNTIME EVALUATION (CI)
                  pull_request event (same-repo only)
                               |
                  moongate check --base <sha> --config-ref <base sha>
                   1. resolves base/head/merge-base commits
                   2. selects committed changes by glob
                   3. builds evidence from exact blob ids
                   4. POST /v1/systemone (batched questions)
                   5. applies thresholds -> annotations + exit code
                               |
                   GitHub Actions annotations / job status
```

---

## 3. Separation of concerns

### A. Setup skill (`skills/moongate-setup`)
- Interactive assistant session. Ordinary file tools only; no API key.
- Triages each instruction: deterministic (route to a linter), observable semantic (encode), process-only (unenforceable by diff), too ambiguous (ask).
- Writes the three Choice criteria, scopes globs against the real tree, keeps ids stable, and runs `moongate validate`.
- Never enables blocking, never calls the API, never edits workflows.

### B. Runner (`moongate`)
- No generative model and no credential other than `TYPESAFE_API_KEY`.
- Reads only committed objects: no working-tree content, no repository code execution, no Git hooks, external diff drivers, or textconv filters.
- Emits GitHub annotations, machine-readable JSON, or text, with exit codes 0 / 1 / 2.
- One source tree, two builds. `src/core`, `src/runner` and `src/cli` are target-neutral; `src/host` declares the services they need (process execution, HTTPS, filesystem, stdout, environment, exit) as a record of functions. `src/host/native` supplies them from `moonbitlang/async`; `src/host/js` supplies them from Node. Imports resolve per package, not per target, so each backend has to be its own package.
- The GitHub Action runs the `--target js` build committed at `dist/moongate.js` (`runs: node24`). Callers need no MoonBit toolchain and no build step; CI fails if the committed bundle differs from a fresh build. The native binary remains the local and non-Actions path.

---

## 4. CLI contract

```text
moongate validate [--config PATH] [--format text|json|github]
moongate plan --base REF [--head REF] [--config PATH] [--config-ref REF] [--format text|json] [--include-requests]
moongate replay [--cases PATH] [--config PATH] [--config-ref REF] [--against REF] [--format text|json]
moongate check --base REF [--head REF] [--config PATH] [--config-ref REF] [--format text|json|github]
moongate --help | --version
```

Defaults: config `.moongate.json`, head `HEAD`, format `text`. `check` must run from the repository root. With `--config-ref`, policy is read from that commit's tree, never the working tree, so a pull request cannot weaken the rules judging it.

Both `plan` and `check` call the same planner. It groups the projected change records and sorted context paths before reading file contents. It serializes each request once for transport. The offline command summarizes the batches without an API key and exits 2 for any unavailable evidence. Only the explicit JSON export includes bodies. The online command applies the severity policy below.

`replay` reads local cases from `.moongate.cases.json` by default. It resolves each policy once and prepares both plans against the same immutable merge base, head and change records. Exact patch and context sets are asserted per rule. Request comparison includes the question, model, grouping and evidence. No source bodies or answers are included in replay reports. Exit 1 signals a scope mismatch, and exit 2 signals invalid input or an incomplete candidate. A previous policy with unavailable evidence can be compared to a working candidate.

For `check`, exit 0 covers advisory results, passes and inapplicable rules. A blocking violation exits 1. Configuration and operational failures exit 2.

---

## 5. Rule contract (`.moongate.json`)

```json
{
  "version": 1,
  "model": "jev-1.13.0",
  "rules": [
    {
      "id": "no_direct_sql_in_handlers",
      "source": "CLAUDE.md:28",
      "severity": "blocking",
      "globs": ["src/routes/**/*.mbt"],
      "exclude": [],
      "context": ["src/db/repo.mbt"],
      "thresholds": { "min_probability": 0.90, "min_confidence": 0.80 },
      "question": {
        "type": "choice",
        "instructions": "Does the change execute raw SQL inside an HTTP route handler instead of using the repository layer?",
        "criteria": {
          "violation": "A route handler runs SQL or opens a database connection directly.",
          "compliant": "Data access is delegated to the repository layer, or no data access changed.",
          "insufficient_evidence": "The change does not show the data-access path."
        }
      },
      "message": "Direct database query in a route handler. Use the repository interface per CLAUDE.md:28."
    }
  ]
}
```

Only `choice` questions exist, with exactly those three criteria. Unknown fields, duplicate JSON keys, duplicate rule ids, malformed globs, and blocking rules without explicit thresholds are rejected by `validate`. Canonical schema: `skills/moongate-setup/references/moongate.schema.json`.

---

## 6. Decision gates

For each applicable rule, with $P$ the probability of the returned label and $C$ its confidence:

1. `violation` with $P \ge$ `min_probability` and $C \ge$ `min_confidence` → **violation** (exit 1 if `blocking`, otherwise advisory exit 0).
2. `compliant` clearing both thresholds → **compliant**.
3. Anything else, including every `insufficient_evidence` answer → **review** (exit 0, warning annotation).

Thresholds are routing knobs for one pinned model, not measured accuracy. An advisory exit 0 does not assert compliance. Confidence is derived from the probability distribution; it is not independent evidence of correctness.

Replaying the byte-identical request the runner builds, ten times against `jev-1.13.0` (2026-09-20), held the label at `violation` 10/10 while probability moved 0.87-0.92 (sd 0.015) and confidence 0.82-0.88 (sd 0.019). The label is stable; the numbers the thresholds compare against are not. That rule's gate is 0.90/0.80, which sits inside the band: 4 of the 10 replays satisfy it and are a `violation`, the other 6 fall short and are a `review`. Identical evidence, opposite verdict, decided by sampling noise. For a blocking rule that is a red build on a plain re-run. Thresholds must therefore sit clear of where a rule lands in practice; a rule that repeatedly lands near its gate is miscalibrated, not marginal. Measure by replaying the runner's own request body - a hand-assembled payload with a different prompt framing lands somewhere else entirely.

Conclusion precedence: `incomplete` (exit 2) > `blocked` (1) > `advisory` (0) > `pass` (0) > `not_applicable` (0).

A rule the runner could not evaluate — unrepresentable evidence, or evidence over the request budget — is judged by its own `severity`, exactly like a rule that was evaluated. A `blocking` rule concludes `incomplete` (exit 2), because it must never pass unproven. An `advisory` rule reports an `error` result with a `detail` string and concludes `advisory` (exit 0): it never had the authority to stop a merge, and "could not look" cannot be graver than "looked and found a violation". Unevaluated is never `compliant` and never counts toward `pass`. Run-level failures — unreadable configuration, missing or ambiguous merge base, a dead transport, a missing credential — stay in the report's `errors` and are unconditionally exit 2.

---

## 6b. Check runs

The action publishes a check run when given a token with `checks:write`, and workflow log annotations otherwise. The structured report reaches the shim through `check --report-json`, which writes a marker-framed JSON report to stderr alongside the annotations on stdout: a second `check` invocation would bill a second set of model calls for output that already exists.

The report is framed by `--- moongate report begin ---` and `--- moongate report end ---`. stderr also carries runner diagnostics and whatever the host runtime prints there, and a Node warning containing braces would otherwise be parsed as the start of the document. The shim extracts between the markers and fails loudly if they are absent, so `2>report.json` alone does not give a parseable file. It takes the first begin marker and the last end marker: rule messages and source citations come from the evaluated config and are echoed into the report, so a first-match end marker could otherwise be spoofed to truncate the document.

`head_sha` comes from the report's resolved head object id, not from the `head` input. The check-runs API rejects a ref name, and a check must pin the commit that was actually evaluated.

The check run's conclusion is derived from the exit code (0 success, 1 failure, 2 action_required), never computed separately. Accepted violations with one selected path use a file-level annotation anchored explicitly at line 1. Other findings, unavailable evidence and referrals appear in the summary. Workflow logs cover all outcomes and use finding text only for violations. A review identifies the failed thresholds or insufficient evidence. The API caps one request at 50 annotations. When more findings exist, the action creates an in-progress check with the first batch and appends the rest through updates. Only the final accepted batch completes the check with the evaluation's conclusion; a failed append leaves the check in progress and fails the job with exit 2.

A failed publication fails the job with exit 2. A verdict nobody can see is worse than a red build.

An installation token from a GitHub App changes the check run's identity, nothing else: the evaluation still runs on the caller's runner, with the caller's TypeSafe key, and fork pull requests remain out of reach. Moving compute off the caller would mean a hosted receiver holding the key centrally, which is a different product with a different bill.

---

## 7. Evidence discipline

- Changes come from `git diff --raw -z` between the single merge base and head; multiple or missing merge bases fail with exit 2.
- A move between a selected path and an unselected path contributes only the selected deletion or addition.
- Patches are generated from the exact recorded blob object ids, so a path filter can never pull in excluded descendants after a file becomes a directory.
- Binary, invalid-UTF-8, symlink, submodule, oversized (>8 MiB) and non-regular selected files stop that rule from being evaluated instead of being silently dropped; the rule's severity decides whether the run fails. A rule can exclude them explicitly.
- Each rule's evidence is one indivisible unit: a cross-file rule is never split into independently passing fragments. A unit over the 65536-byte request budget leaves that rule unevaluated, reported by severity. The budget is measured, not guessed: `jev-1.13.0` accepted a 149053-byte body (32827 input tokens) and rejected 152935 bytes with `max_tokens_exceeded`, and no transport limit appears below 8 MiB. 65536 bytes assumes a pessimistic 2 bytes per token against that ceiling; it is a byte guard, not a token count.
- Only configured evidence leaves the machine: no repository archive, no PR description, no branch names.

---

## 8. Credentials and CI

- The only credential is `TYPESAFE_API_KEY`, read from the environment. No CLI flag, no config field, no alias, no provider fallback. It is stripped from every Git child environment.
- `TYPESAFE_BASE_URL` may point at an API-compatible origin; plain HTTP is accepted only on numeric loopback addresses. TLS verification is never disabled.
- Applicable rules without a credential fail with exit 2. No matching rules means `not_applicable` with exit 0 and no request.
- Fork pull requests and Dependabot are skipped by the workflow conditions, because `${{ secrets.* }}` is empty on forks. Skipped jobs are marked skipped by GitHub; they are never reported as passing evaluations. There is no `pull_request_target`, `workflow_run` bridge, or proxy gateway.
- Same-repository workflow authors are trusted with the secret. Checking out the base commit protects the invoked action, not the workflow file itself.
