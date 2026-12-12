<p align="center">
  <img src="docs/logo.png" alt="Moongate" width="180">
</p>

<h1 align="center">Moongate</h1>

**Would this review rule have caught the bug? Would it have interrupted the fix?**

Moongate tests review policies on real Git changes. You decide what a reviewer should see and how each change should be handled. Moongate checks the evidence, replays recorded [TypeSafe Jev](https://typesafe.ai) answers, and shows what a proposed policy would change.

Run these tests in CI without an API key. Keep [live review](docs/live-review.md) advisory.

## Try it with no key

Run these commands from a full Git clone of Moongate with Node installed. The compiled CLI is included. The examples need the commit history, which a source archive omits.

```sh
node dist/moongate.js replay
node dist/moongate.js replay --against f5366d9
node dist/moongate.js replay --against f5366d9 --format markdown > policy-report.md
```

The first command tests 22 committed changes. The second compares the current policy with the earlier one. The third saves that comparison as a Markdown report. On [PR 20](https://github.com/brickfrog/moongate/pull/20/files), the old rule selected three test files and missed the Action entry point. The comparison lists the exact paths added and removed. It also shows how many clean changes each policy sent to review.

Eleven changes have recorded decisions, all clean. That leaves a gap in detection coverage. Two separate Python examples use constructed changes in a temporary Git repository. They read only committed data and saved answers.

```sh
# Compare two cutoff pairs on 12 held-out changes, three runs each.
python3 examples/authoring/run.py --holdout

# Intentionally exits 1. The original sample includes a clean change sent to review.
python3 examples/authoring/run.py
```

[See how the experiment was designed](examples/README.md), or try a [real bug and its fix](examples/drain-output/cases.json). The next command intentionally exits 1.

```sh
node dist/moongate.js replay \
  --config examples/drain-output/policy.json \
  --cases examples/drain-output/cases.json \
  --answers examples/drain-output/answers.json
```

```text
drain_output expected violation, got review / review / violation (unstable)
  run 1: violation p=0.88, confidence=0.82 -> review. The answer needs review (probability below 0.9).
  run 2: violation p=0.89, confidence=0.83 -> review. The answer needs review (probability below 0.9).
```

Jev picked the right label on every run. Two answers fell below the probability cutoff. The policy caught the bug once out of three, and the fix passed every time.

## Test a rule in your repository

Run Moongate from the repository root. In these examples `moongate` means the native executable or `node /absolute/path/to/moongate/dist/moongate.js` from a trusted checkout.

| File | Maintainer's decision |
| --- | --- |
| [`.moongate.json`](.moongate.json) | Which questions to ask, what files to include, and which answers to send to a person |
| [`.moongate.cases.json`](.moongate.cases.json) | Which committed changes to test, the exact expected evidence and optional human judgments |
| [`.moongate.answers.json`](.moongate.answers.json) | Which collected observations to review and preserve for offline replay |

### 1. Choose a narrow question

Start with a rule that a deterministic check cannot settle. Cite the requirement, specify which changes it applies to and describe what would make the evidence inconclusive. See the [example policy](examples/drain-output/policy.json), [configuration schema](skills/moongate-setup/references/moongate.schema.json) and [setup skill](skills/moongate-setup/SKILL.md).

```sh
moongate validate
moongate plan --base BASE --head HEAD
```

Substitute actual Git refs for `BASE` and `HEAD`. Compare the plan with the diff. Check the selected patches, unmatched paths, full companion files and request sizes. `plan --format json --include-requests` includes the complete source-bearing payload. Keep that export private.

### 2. Write a case before asking Jev

```sh
moongate case --id known_bug --base BASE --head HEAD \
  --label my_rule=violation > cases.next.json
```

Review the generated paths independently. If they match the evidence the reviewer needs, save the file as `.moongate.cases.json`. To append another change, supply `--from .moongate.cases.json` and redirect to a **different** file. Include a fix, a clean lookalike, an ambiguous change or a change that should never trigger the rule.

- Omit `--label` for an offline scope test. An empty `"expect": {}` asserts that no request should be made.
- Label a matched rule `violation`, `compliant` or `review` to test its final decision. Repeat `--label` for multiple rules.
- The generator pins full commit IDs and sets `advisory_only`. Keep it enabled to reject any blocking rule in the candidate policy, even if no case exercises it.
- To require every rule to have both a known mistake and a clean example, add `"require_coverage": ["violation", "compliant"]` to the top level of the suite.

### 3. Record only when needed

Scope tests can go straight to `moongate replay`. For labeled cases, choose a pinned model and set `runs` in the cases file. Three runs are useful for spotting disagreement. Review the sending plan before authorizing any requests.

```sh
moongate record
# For a refresh, preserve existing answers and preview only missing work.
moongate record --reuse .moongate.answers.json
```

Both commands are offline. A live recording requires `TYPESAFE_API_KEY` in the environment and an explicit request cap. For example, if you approve up to three calls for a first recording, run the following.

```sh
moongate record --max-requests 3 > answers.next.json
moongate replay --answers answers.next.json
```

The cap counts requests, not dollars. A scope mismatch or an insufficient cap stops the entire batch before the first call. To refresh, add the same `--reuse` flag used in the preview. Never redirect over an input. A failed collection can emit partial answers for resuming. Preserve unfavorable results when reviewing the file for inclusion as `.moongate.answers.json`.

### 4. Compare policies offline

```sh
moongate replay
moongate replay --against HEAD --require-expectations
moongate replay --baseline .moongate.json --config proposed.json --format json
```

`--against` reads the same config path at a Git ref. `--baseline` compares with a local file. Both policies see the same changes and use the same pool of recorded answers. Changing a threshold or severity can reuse recordings. Changing the question, model, evidence or other questions in the batch can require fresh answers. Replay never calls Jev.

| Replay exit | Meaning |
| --- | --- |
| 0 | All assertions passed, or an exploratory comparison completed |
| 1 | Scope, expected decisions, required coverage or the advisory-only constraint failed |
| 2 | Input or evidence is invalid, missing or incomplete, including too few matching answers |

A known violation counts as caught only when **every** run catches it. One interruption on a clean change counts. One change repeated three times is still one example. [Read the scoring rules and failure guide](docs/policy-tests.md).

## Run keyless CI

Commit the reviewed files. This workflow uses Moongate `v0.2.0` with read-only repository access. To follow verified updates within the current major version, use `brickfrog/moongate@v0`. Grant no service secrets to this job.

```yaml
name: Review policy tests
on: [pull_request]
permissions:
  contents: read
jobs:
  policy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09
        with:
          fetch-depth: 0
          persist-credentials: false
      - uses: brickfrog/moongate@v0.2.0
        with:
          mode: replay
```

After the policy exists on the base branch, add `against: ${{ github.event.pull_request.base.sha }}` to compare it with proposed edits. For two policy files in one checkout, use `baseline` for the original and `config` for the candidate. The Action requires explicit scope assertions and writes a job summary. This repository [runs the Action on itself](.github/workflows/ci.yml).

Treat changes to cases and answers as changes to the tests. A digest associates an observation with exact request bytes. It cannot prove who recorded the answer, establish that a label is correct, or guarantee how a future request will be answered.

## More

- [Case and recording formats, cutoffs, limits and troubleshooting](docs/policy-tests.md)
- [Optional live review, credentials and GitHub check runs](docs/live-review.md)
- [Design and development](DESIGN.md)
- [Apache 2.0 license](LICENSE)
