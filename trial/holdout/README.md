# Held-out review of the authoring rule

These twelve synthetic changes and their expected decisions were written before requesting any answers for them. Each of four insertion sites includes a violation, a close clean change and a helper whose implementation is absent. The snippets are evidence for a reviewer. They reference illustrative dependencies and are never compiled or executed.

The controlled edits use the repository at f5366d9a422ae1fca1fbb45cfa9d2fd247383006. The defaults edit conditionally fills in a missing question, the publisher uses a model after the review, the criteria edit touches the text sent to Jev and the refresh edit only runs with a flag. The distinction is whether an execution path uses generation to author a policy used by CI. Formatting, copying approved rules and producing a log summary are clean for this narrow question. An opaque helper that may author rules warrants human review.

Use the unchanged no_runtime_rule_authoring question with jev-1.13.0. Compare probability 0.90 and confidence 0.80 with probability 0.78 and confidence 0.67. The second pair is the strictest fit to all 27 observations from the earlier nine constructed cases. Reuse every held-out response for both settings. Request three runs on each change, capped at 36 attempts. No retries or selection of favorable answers.

A catch requires violation on all runs. Any interruption counts on a clean change. A review example must stay in review on every run. Compare clean interruptions, wrong passes, unstable decisions and lost referrals. Only consider the looser cutoffs an improvement if they reduce interruptions without losing catches or referrals or adding a wrong pass or instability. These are related synthetic cases for one rule, with no claim about other repositories. Leave the deployed thresholds unchanged.

The offline preview is pinned by SHA-256 a9ad4fc865828e3ebd85c7a673dbe7c327d7286c9813277cf7760ec73ddbd3cc. It covers 38,790 bytes of serialized requests per round. Keep only validated model outputs, token counts and digests.
