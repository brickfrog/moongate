# Testing a review policy

Start with the [walkthrough](../README.md). This page covers file formats, scoring and troubleshooting.

## Commands

Run at the root of the Git repository containing the changes. Use a trusted Moongate executable. The native CLI and the bundled JavaScript CLI have the same arguments.

```text
moongate validate [--config FILE] [--format text|json|github]
moongate plan --base REF [--head REF] [--config FILE] [--config-ref REF]
              [--format text|json] [--include-requests]
moongate case --id NAME --base REF [--head REF] [--config FILE] [--config-ref REF]
              [--from CASES] [--label RULE=OUTCOME]...
moongate record [--cases FILE] [--config FILE] [--config-ref REF]
                [--reuse ANSWERS] [--format text|json] [--max-requests N]
moongate replay [--cases FILE] [--answers FILE] [--config FILE] [--config-ref REF]
                [--against REF | --baseline FILE] [--require-expectations]
                [--format text|json|markdown]
```

The default policy is `.moongate.json`. The default head is `HEAD`. A case compares the head with its single merge base with the supplied base. The planner reads committed Git objects. Working-tree edits to policy, cases and recordings are picked up immediately. `--config-ref REF` instead loads the candidate policy from the specified commit. `validate` only needs a local config file.

## Case file

The default file is `.moongate.cases.json`. See the [schema](../skills/moongate-setup/references/cases.schema.json) and [complete suite](../.moongate.cases.json). The following example uses the [output-draining policy](../examples/drain-output/policy.json).

```json
{
  "version": 1,
  "runs": 3,
  "advisory_only": true,
  "require_coverage": ["violation", "compliant"],
  "cases": [
    {
      "id": "introduced",
      "base": "b005fd5e61c218ce9264273b30efe6ef804f6001",
      "head": "1562efaee4e244e58e9a54caf395aeb204f6bd9a",
      "expect": {
        "drain_output": {
          "paths": ["src/host/js/js.mbt"],
          "context": [],
          "outcome": "violation"
        }
      }
    },
    {
      "id": "fixed",
      "base": "8c8a94fc38ffcec2291ac0c1331c071e51dd18a2",
      "head": "08a95c95ef41fd5d05d1141ad99d36b73629ab5d",
      "expect": {
        "drain_output": {
          "paths": ["src/host/js/js.mbt"],
          "outcome": "compliant"
        }
      }
    }
  ]
}
```

`case` prints a complete file to stdout. It takes scope from the current plan and uses only the labels supplied by the author. Review its selection against a known fix, test or requirement. Capturing a broken selector without review would preserve the mistake.

| Field | Meaning |
| --- | --- |
| `id` | Unique single-line name. Use a different name for each change. |
| `base`, `head` | Resolvable Git refs. The generator records full commit IDs. Keep the objects reachable in CI. |
| `expect` | The complete set of rules that should produce a request. An empty object asserts that none should. |
| `paths` | Nonempty list of literal changed paths, including selected rename sides. |
| `context` | Literal whole-file paths. Defaults to an empty list. A patch and whole-file context count separately. |
| `outcome` | Optional human judgment for the entire rule on this change. Choose `violation`, `compliant` or `review`. |
| `runs` | Minimum responses per labeled request. Defaults to 1. All available responses are scored. |
| `advisory_only` | When true, any blocking rule fails policy tests. Defaults to false in existing files. A new generated suite starts with true. |
| `require_coverage` | Optional list of kinds required for **every** candidate rule. Use `scope` for any asserted match, or specify one or more of `violation`, `compliant` and `review`. |

Order within a scope does not matter. Duplicate paths, unknown fields, duplicate JSON keys and repeated case IDs fail validation. The same rule cannot have two labels for the same resolved merge base and head, even under different ref names.

An exploratory comparison can omit `expect`. Add `--require-expectations` to disallow that escape hatch. The Action always requires explicit expectations. The schema describes asserted suites.

## Collect and refresh answers

Only `check` and `record --max-requests N` can call the evaluation service. The cap is per invocation. It counts each attempted HTTP request and gives no dollar guarantee. A batch with several questions costs one request per run. Every question in that batch is sent together, even if only one is labeled. Batches with no labels are skipped.

```sh
moongate record --reuse .moongate.answers.json --format json
```

Inspect `needed` and each batch's rule IDs, paths, context, bytes and `sha256`. Approve a cap only after reviewing those inputs. The recorder validates the candidate, coverage, every case, existing answers and the cap before sending anything. It stops at the first failed request and does not retry.

```sh
# Example refresh with approval for up to three calls
moongate record --reuse .moongate.answers.json --max-requests 3 > answers.next.json
moongate replay --answers answers.next.json
```

With a cap, stdout is always an answers file on success. A failure after some calls succeeded writes recoverable partial answers and exits 2. Resume with `--reuse answers.next.json` and a new output path. The shell opens redirected files before Moongate reads inputs. Using the same path for both can destroy the earlier data.

Without `--reuse` the recorder starts fresh. With it, old digests remain available for baseline comparison, completed runs are kept and only missing repeats are added. `--max-requests 0` verifies a fully reusable suite with no key. To collect additional observations on the same requests, increase `runs` and reuse the file.

### What invalidates an answer?

The [answers file](../skills/moongate-setup/references/answers.schema.json) contains a `version` and `recordings` keyed by the SHA-256 of the exact request body. Each value is a nonempty array of validated answers with a pinned model, optional input token count, choices, probabilities and confidences. Source text, prompts, credentials and arbitrary service metadata are omitted. Treat the file as reviewed test data. Anyone who can edit it can alter the observed decisions.

- The body includes the model, commits, selected evidence, question wording and neighboring questions in the batch. A byte change requires a corresponding recording.
- Thresholds, severity, finding messages, citations and case labels are local. Changing an existing label can reuse the same answers. Adding the first label to a previously unrecorded batch requires observations.
- A changed glob might select the same paths. A changed neighboring question might invalidate an answer even when that rule has the same paths. Compare the request digests to distinguish the two.
- The recorder and replay validate the entire batch. A missing sibling answer, wrong model, inconsistent probability sum or non-maximal choice invalidates the input.

## Interpret the report

Use plain text for the full log, `--format json` for tooling or `--format markdown` for a review summary with the full log in a collapsible section. The GitHub Action writes that summary to the job and keeps the full report in the workflow log if it exceeds the summary limit.

Every run goes through the same decision function used for [live review](live-review.md). A chosen violation or compliant label must reach both cutoffs. A weak answer or `insufficient_evidence` goes to review. The raw choice and final decision can differ. Severity controls live consequences. Replay tests the decision regardless of severity.

| Per-rule metric | What one count means |
| --- | --- |
| `selected` / `scope_matched` | A case produced a complete request for the rule / it matched the exact expected scope. |
| `scored` / `unscored` | A labeled case had all required answers / it could not be scored. |
| `caught` / `violations` | A known violation was caught on every run / the number of scored known violations. |
| `wrong_passes` | A known violation was called compliant at least once. |
| `interrupted` / `clean` | A clean change was sent to review or called a violation at least once / the number of scored clean changes. |
| `false_alarms` | A clean change was called a violation at least once. This is a subset of interruptions. |
| `sent_to_review` / `review` | A requested referral stayed in review on every run / the number of scored requested referrals. |
| `unstable` / `repeated` | A final decision varied across identical requests / the number of scored cases with at least two observations. |
| `insufficient_evidence` | At least one run selected that raw label. |

An expectation fails if **any** recorded run disagrees. Repeats do not increase the number of examples. Score denominators exclude unscored cases. With one run, repeatability is unknown.

The optional threshold diagnostic asks whether any valid cutoff pair fits every scored run. A wrong top choice cannot be converted into the correct decisive label by changing cutoffs. Among required decisive answers, the minimum selected probability and minimum confidence are the strictest possible cutoffs. If a required review would still clear both, no threshold pair can fit these data. A feasible pair describes this sample only. Try it on fresh examples before changing policy.

### Comparing two policies

`--against REF` uses the candidate config path at another commit. `--baseline FILE` uses a local file. The candidate determines the exit status. Missing evidence or answers on the prior side stay visible. The report credits an improvement only when a previously failing outcome now passes on the same labeled change and both sides could be scored.

Machine-readable output includes `cases[].current.scope`, scope `mismatches`, `outcome_mismatches`, per-rule `outcomes` and their runs, `scores` and `policy_mismatches`. Comparisons add `previous_scores`, `policy_changes` and `changed_cases`, plus two views of the decisions.

- `outcome_comparison` counts each labeled rule on a change once. Moving from any disagreement to all correct is an improvement. The reverse is a regression. This comparison is possible even when the two policies ask different questions.
- `run_comparison` pairs individual decisions only when both policies scored the same request digest. Each rule and run is a separate observation. `cases[].run_changes` names the changed decisions, their run numbers and the probability and confidence of the shared answer. A switch between two wrong decisions counts as changed and earns no improvement.

For example, a clean change can go from two clearances and one review to one clearance and two reviews. Both policies fail the example. The second view identifies the newly interrupted run. Repeats are still observations of a single change.

### Troubleshooting

- **Exit 1, evidence mismatch.** Inspect the added and removed patch and context paths. Fix selectors or review an intentional scope update before recording again.
- **Exit 1, decision mismatch.** Check the raw choices, cutoffs and expected label. Preserve the disagreement. If the output should remain advisory, the test has identified a limitation worth tracking.
- **Exit 1, policy mismatch.** Check the required example types and rule severity. A rule that no example selects can still violate these constraints.
- **Exit 2, missing answers.** Compare `sha256` with the saved keys. Check `runs`, model pin and batching. Preview the refresh. Replay never buys a replacement.
- **Exit 2, missing commit.** Fetch full history. If a proposed change will be squashed, choose commits that stay reachable or keep a reproducible fixture.
- **Exit 2, incomplete evidence.** Each serialized request must fit in 65,536 bytes. A rule cannot pass on a truncated fragment. Narrow its scope only if the remaining evidence answers the question, or test smaller committed changes. Binary files and non-regular entries are unsupported.

The policy and case files are each limited to 1 MiB. The answer file is limited to 8 MiB. The recorder conservatively reserves space for complete responses before spending. Split a large suite if its recordings could exceed that budget.
