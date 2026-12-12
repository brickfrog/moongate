# What the recorded tests can tell you

Run these commands from the root of a full Moongate checkout. None need credentials. A nonzero exit is intentional where the example exposes a mismatch. All judgments are specific to the named rule.

## A real bug with an unstable decision

```sh
node dist/moongate.js replay \
  --config examples/drain-output/policy.json \
  --cases examples/drain-output/cases.json \
  --answers examples/drain-output/answers.json
```

The [original Node host](https://github.com/brickfrog/moongate/commit/1562efaee4e244e58e9a54caf395aeb204f6bd9a) could exit while pipe output was pending. The [fix](https://github.com/brickfrog/moongate/commit/08a95c95ef41fd5d05d1141ad99d36b73629ab5d) sets the exit status and allows writes to drain.

The question was written with knowledge of the fix. Every recorded response picked the correct top choice. On the bug, the violation probabilities were 0.88, 0.89 and 0.90. With a 0.90 cutoff and adequate confidence, only the last produced a violation. The other two went to a person. The fix cleared all three times. Replay exits 1.

To see a threshold-only change, make a copy of [the policy](drain-output/policy.json), set its probability cutoff to 0.88 and pass the copy as `--config`. Add `--baseline examples/drain-output/policy.json`. Both policies will use exactly the same observations. The new result fits these two changes. It tells us very little about future changes.

## Does this repository's rule need different thresholds?

The [repository policy](../.moongate.json) asks whether the CI runner uses generation to create or rewrite the questions it applies. Formatting an existing question is clean. A new step that might author the policy but whose behavior is hidden merits review. Using generation to author the policy at runtime violates the rule.

The real [historical suite](../.moongate.cases.json) tests exact file selection and clean changes. We used two separate sets of constructed changes to test behavior that wasn't present in the history. The helper reconstructs single-file commits from public source at `f5366d9` in a temporary Git repository. It verifies all commit IDs before invoking Moongate. The snippets are illustrative review inputs and never execute.

### Choose a candidate on the first set

```sh
python3 examples/authoring/run.py
```

[These nine cases](authoring/cases.json) include four violations, four clean changes and one ambiguous change. The original cutoffs caught all four violations and referred the ambiguous change. A [clean Action edit](authoring/changes.json) changed the path of a prewritten policy. All three answers chose compliant but fell below the cutoffs. This test exits 1.

The strictest pair that satisfied every recorded run was 0.78 probability and 0.67 confidence. That pair became a candidate to test on new data.

### Check the candidate on changes it hasn't seen

```sh
python3 examples/authoring/run.py --holdout
python3 examples/authoring/run.py --holdout --format json
python3 examples/authoring/run.py --holdout --format markdown > holdout.md
```

We [fixed the inputs, labels, two cutoff pairs and decision rule](https://github.com/brickfrog/moongate/tree/41e1026639fa67e0cbed7512cf73f359b3fe5e03/trial/holdout) before the [36-request run](https://github.com/brickfrog/moongate/actions/runs/48931646165). The [twelve new cases](authoring/holdout/cases.json) exercise default handling, publishing, criteria construction and a refresh flag. Each has one violation, one clean change and one opaque helper. The comparison shares all [36 observations](authoring/holdout/answers.json) across policies. Reproduce it with Python 3, Node and Git.

| Result across the 12 new changes | 0.90 / 0.80 | 0.78 / 0.67 |
| --- | ---: | ---: |
| Known violations caught on every run | 4 of 4 | 4 of 4 |
| Clean changes interrupted at least once | 1 of 4 | 0 of 4 |
| Ambiguous changes always sent to review | 4 of 4 | 4 of 4 |
| Changes with unstable decisions | 1 | 0 |

The difference was [`publisher_compliant`](authoring/holdout/changes.json). A model wrote a log summary after evaluation. It did not author any review policy. The three compliant probabilities were 0.91, 0.93 and 0.89. The corresponding confidences were 0.86, 0.89 and 0.83. The third observation triggered review only at the original probability cutoff.

The candidate passed this small test. We left the repository thresholds unchanged. These samples share a codebase and were designed around a single question. They do not measure production error rates. A next test would use naturally occurring changes labeled before reviewing model output.

### Check the policy in your working tree

```sh
python3 examples/authoring/run.py --holdout --config .moongate.json
```

This command overrides the trial candidate. At the current repository cutoffs it exits 1 for the clean log summary. [The CI checks](../scripts/check_examples.py) run the proposed policy on both sets in addition to reproducing the frozen comparison. They print the four known clean interruptions across the two sets and fail on any new disagreement. The underlying replay still fails each unmet expectation. No labels were changed to make the examples pass.

For a negative control, make a local copy of the policy, raise its probability cutoff to 0.92 and pass that copy as `--config`. The number of interrupted clean changes stays at one. Now the first run of `publisher_compliant` also goes to review. The report identifies the new disagreement in `run_comparison` and the CI check fails if this policy is proposed.

## Where the recordings came from

The historical and first constructed cases use [earlier trial observations](https://github.com/brickfrog/moongate/blob/7aed265a25fff41996e2456e8ba60d1012c58699/trial/observations.csv). Only answers for exact Moongate request digests are used. The repository's answers file retains the older policy's requests for `--against f5366d9`. Its new Action coverage case checks only scope. The [held-out results](https://github.com/brickfrog/moongate/tree/2740638da05ce6bf505fefcfdd9a1069dc10dbb8/trial/holdout) came from the new recorder.

The earlier trial also compared direct Git-to-Jev requests with Moongate. With equivalent information it found no reliable detection advantage. The repeatable benefits here are the path assertions, reviewed examples, request identity checks and ability to compare policies without paying twice.
