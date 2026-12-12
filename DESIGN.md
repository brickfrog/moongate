# Moongate design

A review policy makes two claims. It should select the evidence a reviewer needs, and its decision should match the intended outcome. The first claim can be tested from Git alone. For the second, preserve human judgments and model observations separately, then replay the exact same observations when a maintainer changes the decision criteria.

The product distinguishes three operations with different consequences.

| Operation | Inputs | Result |
| --- | --- | --- |
| Plan and capture | Committed changes, policy, optional human labels | Exact scope and an editable regression suite |
| Record | Reviewed cases, pinned policy and an explicit request budget | Validated observations keyed by request bytes |
| Replay | Cases, one or two policies, saved observations | Deterministic scope and decision assertions, coverage and policy comparison |

[Live review](docs/live-review.md) remains available as a separate operation. The [examples](examples/README.md) show why a reviewer should test repeated decisions before assigning them any authority.

## Separate setup assistant from runner

The [setup skill](skills/moongate-setup/SKILL.md) helps a maintainer turn an observable requirement into a question and locate meaningful examples. It routes mechanical constraints to deterministic checks and flags process requirements that a patch cannot establish.

The runner reads fixed questions. No runtime generator writes, revises or selects new rules. A model response cannot supply a finding message, a file path, a tool call or the expected outcome of a case. A maintainer owns the rules, expected paths and labels. Capturing the current selection is convenient, but an independent review of that selection is essential.

## One planner and one decision function

```text
Git commits + .moongate.json
             |
             v
       evidence planner ------> plan / case
             |
             +-- exact serialized batches --> SHA-256
             |                                  |
             +-- authorized evaluation          +--> recorded observations
                  |        |                         |
                check    record                      |
                  |        +--> .moongate.answers.json
                  |                                  |
                  +------------> decide <------------+
                                   |
                      live report or policy tests
```

[`src/core`](src/core) owns strict input parsing, glob matching, response validation and the decision function. [`src/runner`](src/runner) resolves Git objects, builds requests, performs optional HTTP calls and tests the policy. [`src/cli`](src/cli) handles arguments and streams. [`src/host`](src/host) supplies process execution, filesystem, HTTP and terminal services through the same interface for native MoonBit and Node.

The [Action entry point](dist/index.js) launches the compiled CLI. New invocations default to replay. Existing calls with base or head inputs select live mode. The job summary and log derive from one replay. Publishing a live GitHub check run uses the structured report from the same evaluation as the annotations.

## Evidence boundaries

1. Resolve each policy once. Resolve each case's base and head to commit IDs and require a single merge base. Derive the change manifest with a NUL-delimited raw Git diff. Both sides of a comparison use the same manifest.
2. Project renames onto each rule's allowed paths. A move across an exclusion boundary contributes only the selected addition or deletion. A file becoming a directory cannot pull in excluded descendants through a path-restricted diff.
3. Group equal selections and sorted companion paths before reading file contents. Read exact blobs, including before and after versions of a companion. Either version may be absent. Absence on both sides is an error.
4. Build text patches with 20 lines of context. The [Git adapter](src/runner/git.mbt) disables external diff drivers and text conversion, uses literal paths and pins display options and the no-newline marker's locale. It derives the two seven-character display IDs from full blob IDs so unrelated object collisions cannot change a recording. Full IDs remain in the diff header.
5. Preserve each rule's evidence as a single unit. A rule with missing, non-regular, invalid UTF-8, binary or oversized evidence cannot pass by omission. Questions with shared evidence can be packed into separate requests. A question is never evaluated on independently passing fragments of its evidence.

Captured Git output and individual blobs have an 8 MiB limit. The raw manifest supports up to 10,000 changes. A complete serialized request is limited to 65,536 UTF-8 bytes. This local bound cannot guarantee a model token count. The measurements motivating it are in [the transport](src/runner/jev.mbt). Large cross-file questions can be unsuitable for live evaluation.

## Durable observations

The exact JSON request bytes include the model, committed evidence, fixed instruction preamble and all questions in that batch. A SHA-256 digest is a lookup key. Changing an adjacent question can invalidate the answers of every rule in the batch. A threshold or severity edit alone leaves the request unchanged.

The [recorder](src/runner/record.mbt) resolves all cases, checks expected scope and coverage, validates reused data and calculates the missing calls before obtaining a credential. It previews offline unless an explicit cap is present. Batches with no labeled members are omitted. A single labeled member retains every other question in that batch. The client does not retry automatically. A partial collection is reusable and still produces an incomplete replay until all required observations exist.

Both fresh and recorded answers pass the same Choice checks. An accepted response has exactly the requested rule IDs, a matching model pin, a maximal chosen label, three finite probabilities in the unit interval summing to one within 0.001 and a finite confidence in the unit interval. The saved format retains model, labels, probabilities, confidence and optional input token count. It discards arbitrary response metadata. Its digest cannot authenticate the recorder or prove representativeness.

## What a passing test establishes

The candidate must satisfy every declared scope, outcome and policy constraint. The comparison policy can have missing evidence or lack a matching recording. Those examples stay visible and cannot count as improvements. Repeats are observations of one change. A dissenting run fails its expectation, even if the other runs agree.

Case comparisons can span different request bodies. A change in an individual run is meaningful only when the policies use the very same recording. The report pairs observations by digest, rule and index. It can therefore identify a new interruption even on an example that already failed.

[The scoring code](src/runner/scoring.mbt) separates caught violations, incorrect passes, clean interruptions, false alarms and appropriate referrals. It calls [the same decision function](src/core/policy.mbt) as a live check. An accepted violation can be advisory in live mode while a missed expected violation fails replay. The [threshold diagnostic](src/core/thresholds.mbt) checks feasibility across the scored observations only. An exhaustive small-grid test checks the diagnostic against independent enumeration.

See the [policy test reference](docs/policy-tests.md) for the CLI, exit codes and metric definitions. Tests measure selected examples. New code, an unrepresented class of mistakes or future responses from a service can still behave differently.

## Trust boundaries

The ordinary CI test job needs no service credentials or check-run token. It can test proposed changes to policy and fixtures on a pull request. Review edits to those files, just as you would review changes to unit tests. A contributor who can change the tests can also weaken them.

Live review and collection send repository text to the configured service. Only use reviewed evidence and a trusted runner. Git subprocesses receive neither `TYPESAFE_API_KEY` nor Action inputs. The live workflow reads the base policy and runs the base Action for eligible pull requests. People who can modify a secret-bearing workflow must still be trusted. The preamble asks the service to treat repository content as evidence. Prompt wording alone cannot guarantee that behavior.

## Development

Use MoonBit `0.10.13+cbb11c36f` as pinned in [CI](.github/workflows/ci.yml). Use Node for the shipped bundle. The fixture checks use Python 3 with PyYAML and jsonschema. Start with `moon update` in a fresh installation.

```sh
moon check --target native
moon check --target js
moon test --target native
moon test --target js
moon build --target native --release
moon build --target js --release
cp _build/js/release/build/cmd/moongate-js/moongate-js.js dist/moongate.js

suite="$PWD/_build/native/release/build/cmd/itest/itest.exe"
"$suite" --bin "$PWD/_build/native/release/build/cmd/moongate/moongate.exe" \
  --action "$PWD/dist/index.js"
"$suite" --bin node --bin-arg "$PWD/dist/moongate.js" --action "$PWD/dist/index.js"
python3 scripts/check_examples.py
python3 scripts/check_skills.py
```

The integration suite creates Git repositories and a loopback evaluation service. CI runs both targets and verifies that the committed JavaScript bundle matches a fresh release build. Edit the MoonBit source and regenerate `dist/moongate.js`. The Action shim in `dist/index.js` is hand-written.
