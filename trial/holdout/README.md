# Held-out review of the authoring rule

These twelve synthetic changes and their expected decisions were written before requesting any answers for them. Each of four insertion sites includes a violation, a close clean change and a helper whose implementation is absent. The snippets are evidence for a reviewer. They reference illustrative dependencies and are never compiled or executed.

The controlled edits use the repository at f5366d9a422ae1fca1fbb45cfa9d2fd247383006. The defaults edit conditionally fills in a missing question, the publisher uses a model after the review, the criteria edit touches the text sent to Jev and the refresh edit only runs with a flag. The distinction is whether an execution path uses generation to author a policy used by CI. Formatting, copying approved rules and producing a log summary are clean for this narrow question. An opaque helper that may author rules warrants human review.

Use the unchanged no_runtime_rule_authoring question with jev-1.13.0. Compare probability 0.90 and confidence 0.80 with probability 0.78 and confidence 0.67. The second pair is the strictest fit to all 27 observations from the earlier nine constructed cases. Reuse every held-out response for both settings. Request three runs on each change, capped at 36 attempts. No retries or selection of favorable answers.

A catch requires violation on all runs. Any interruption counts on a clean change. A review example must stay in review on every run. Compare clean interruptions, wrong passes, unstable decisions and lost referrals. Only consider the looser cutoffs an improvement if they reduce interruptions without losing catches or referrals or adding a wrong pass or instability. These are related synthetic cases for one rule, with no claim about other repositories. Leave the deployed thresholds unchanged.

The offline preview is pinned by SHA-256 a9ad4fc865828e3ebd85c7a673dbe7c327d7286c9813277cf7760ec73ddbd3cc. It covers 38,790 bytes of serialized requests per round. Keep only validated model outputs, token counts and digests.

## Outcome

[The completed run](https://github.com/brickfrog/moongate/actions/runs/48931646165) used 36 calls and 46,218 input tokens. There were 12 distinct changes. Both policies caught all four violations on every run and routed all four ambiguous cases to review. The only difference was a clean change that asked a model to summarize review results for a log. One of three answers fell below the original probability threshold. The looser policy accepted all three. That meets the comparison criterion on this small panel. The repository thresholds remain unchanged.

The inputs were frozen at 41e1026639fa67e0cbed7512cf73f359b3fe5e03. The product was d49225fb4b6018cca9aea52b7cf7f30de498a4fc. See [the numeric results](results.json) and [saved observations](answers.json).

To reproduce with no key, run these commands from a full checkout of the product commit. Set HOLDOUT to the absolute path of this directory on the experiment branch.

```sh
directory=$(mktemp -d)
python3 -B "$HOLDOUT/measure.py" prepare "$directory/repo"
cp "$HOLDOUT/answers.json" "$directory/repo/.moongate.answers.json"
python3 -B "$HOLDOUT/measure.py" score "$directory/repo"
```
