# Moongate self-check experiment

These scripts live on the trial branch. The repository's advisory PR workflow is separate.
Inputs come from the public repository at or before f5366d9 and locally constructed fixtures.
The only credential goes to the bounded sender after all request bytes have been checked
against a locally prepared SHA-256 digest. The workflow publishes numeric observations and
fixed labels. Do not upload queue.json, which contains source.

## Decision rule, set before examining live panel answers

- Use jev-1.13.0 and the repository's 0.90 probability and 0.80 confidence cutoffs.
  Insufficient evidence always goes to review. Treat a review as an interruption on clean
  code, never as a detected violation. Count confident incorrect passes independently.
  Unmatched changes and unavailable evidence are separate outcomes.
- The first round represents one deployment. Repeat every distinct request three times,
  shuffled each round, to show routing instability. Share results only for identical
  request bytes within a round. Report flips separately. Repeats do not grow the sample.
- Give plain Git the same paths, 20 lines of context, model, preamble, question and labels.
  When a policy reads companion files, also give Git the same before and after snapshots.
  Compare against that stronger arm when assessing Moongate's added value.
- The 21 historical changes characterize noise and coverage of the deployed rule and
  a path-only change to it. None introduces generative authoring. The nine introduction
  and fix pairs are retrospective probes written with knowledge of each fix. They are
  correlated and cannot establish product value on their own.
- Use fresh, paired changes for the decision. Each must trigger and include the required
  path. Require at least two additional direct catches over equal-information Git, with
  no new confident misses and no extra clean interruptions, sustained across all rounds,
  before claiming that the structured evidence earns its complexity here. This is an
  engineering bar for this pilot, not a population estimate. A context benefit over a
  bare diff is valuable separately. Any evidence for scope review is assessed offline.
- No threshold fitting or prompt tuning on the decision panel. Keep live gates advisory.
  Total allowance for the experiment is 1,400 POST attempts including any retries. No
  long-context mode. At 65,536 input tokens per call and $0.042/M, even that envelope
  is below $3.86. Record actual input tokens and charge estimates separately.

## Reproduction

Run `python3 trial/prepare.py history /tmp/panel` with full Git history and Node.
Use `python3 trial/send.py /tmp/panel DIGEST 3 250 --dry` to verify the bound without
a credential. The queue digest in the trial workflow must match exactly. Removing
`--dry` uses the TypeSafe key and incurs charges. Do not send an unreviewed queue.

## Paired panel frozen before live scoring

Each of 20 changes is committed against two different, unchanged companion files.
A case differs only in the fact that makes the patch correct or incorrect. The five
families concern action input bindings, report property names, documented exit codes,
threshold examples and release workflow claims. There are four pairs per family.
The earlier panel informed the subject matter. No example in this panel was sent
to Jev during development. Use `python3 -B trial/oracles.py` with the pinned compiler
on PATH to verify labels locally. It compiles 24 MoonBit cases, tries eight isolated
input bindings and checks eight workflow conditions without publishing a release.

Prepare using `paired` instead of `history`. A bare diff is identical for both
members of a pair. It cannot tell them apart. An abstention is reasonable here.
The primary comparator is Git plus both snapshots. A second, lean comparator
sends an unchanged companion just once. Each panel has 140 distinct requests,
three rounds, and a hard cap of 430 attempts. Replay the same fixed cases on
jev-1.14.0 as a sensitivity check. Compare raw top labels alongside decisions.
A confident pass on a broken example stays a miss, including in the advisory UI.

## Follow-up, exploratory

This stage uses the earlier results. It cannot replace the paired comparison. The
candidate scopes the rule to production sources, then asks about newly introduced
authoring and clarifies how to treat unrelated edits. Compare its 21 replays to the
old question at the same scope. Test both questions on four positive changes, four
near misses and one ambiguous new helper, at that same scope, with both evidence
formats. These are illustrative patches. They are never executed. A review is the
desired decision on the hidden helper, though a correct raw abstention is stronger.

Assess the candidate as an advisory self-check only if it reduces historical clean
interruptions without losing direct catches or confidently clearing the ambiguous
change. As a separate sensitivity check, send identical unchanged context once in
a structured field on all 40 paired examples. Use the same Jev 1.13 version.
Changing a request can change verdicts, even if its information content is the same.

The follow-up queue has 98 distinct requests. Three rounds are capped at 300
attempts, after 1,081 actual attempts across the preceding runs and smoke test.
Reproduce using `python3 -B trial/prepare.py followup /tmp/followup`. Score any
panel offline with `python3 -B trial/score.py /tmp/panel` after placing the run's
observations.jsonl alongside its cases.json. Unlike the service charges, the
per-arm token totals count one request per applicable case to simulate production
when two cases happen to share the same body.

## Offline adjudication check

`python3 -B trial/verify_replay.py history /tmp/panel` regenerates every plan and
feeds each recorded Moongate response to the shipped JavaScript check command.
It uses a placeholder key and a loopback origin. A fetch stub refuses a request
unless the SHA-256 of the actual wire body matches the saved measurement. Use
`paired` for either model version or `followup` for the final stage. The compact
context variant is an experimental transform outside the product. The Git arms
and that transform are scored separately, never passed off as production checks.

## Result

On the first round, the released evidence format found 10 of 20 issues on the
paired panel. The identical-information Git comparator found 12 and the
single-snapshot version found 11. Both simple comparators passed one broken
change. Moongate passed none, at the cost of more reviews. With Jev 1.14 all
three found 10, and all passed at least one broken change. The proposed benefit
of structured evidence did not meet the predeclared bar. All 40 bare-diff
examples were sent to review, as expected with their deciding fact absent.

At the new scope the original question interrupted six of 11 historical changes.
The candidate interrupted zero and caught all four simulated authoring changes
in every round. Plain Git with the same question matched it. The ambiguous
helper and one clean control still went to review. This is evidence for testing
policy changes, with no demonstrated detection advantage specific to Moongate.

## Reproduce the measurements without a credential

Use a fresh output directory in a full checkout of this branch. The experiments
are complete. Their push workflow has been removed.

```sh
python3 -B trial/rescore.py /tmp/moongate-scores
python3 -B trial/controls.py
python3 -B trial/verify_replay.py history /tmp/moongate-scores/history
python3 -B trial/verify_replay.py paired /tmp/moongate-scores/paired
python3 -B trial/verify_replay.py paired /tmp/moongate-scores/paired14
python3 -B trial/verify_replay.py followup /tmp/moongate-scores/followup
```

The first command rebuilds all four panels, verifies all request bytes against
the original digests, then joins the saved answers to the local labels. Only
digests, categorical answers and numbers are stored in observations.csv. Each
output directory contains cases.json, observations.jsonl, decisions.csv and
summary.json. Review and skip counts are separate from positive detections.
The controls script checks the recorded paths against the actual source
packages, then tries temporary changes to the policy and verifies exit codes.

The [first smoke test](https://github.com/brickfrog/moongate/actions/runs/48922588406)
used 4,464 input tokens. The [history](https://github.com/brickfrog/moongate/actions/runs/48924100711),
[paired 1.13](https://github.com/brickfrog/moongate/actions/runs/48924535512),
[paired 1.14](https://github.com/brickfrog/moongate/actions/runs/48924654552)
and [exploratory](https://github.com/brickfrog/moongate/actions/runs/48924937105)
panels used 1,374 requests. The [final build and self-check](https://github.com/brickfrog/moongate/actions/runs/48926508143)
verified the production commit and used five more requests, saved in live.json.
The reporting change and the larger planner change passed separately. The
combined patch was too large for the one-question budget. A planted violation
produced an advisory warning, a clean control passed and an ambiguous helper
went to review. The entire trial used 3,471,201 input tokens, about $0.146 at
the [published price](https://docs.typesafe.ai/models). This estimate excludes
other account activity.

The [last offline verification](https://github.com/brickfrog/moongate/actions/runs/48927244216)
rebuilt the feature at `669bcac`, including policy change reporting. It reproduced
all four queues, 453 bundled decisions and 28 skips with no TypeSafe credential.
A single historical input can appear under two policies when its bytes match.
All verification workflows were temporary. The normal CI and advisory PR workflows
are the ones on the feature branch.

To compare against the shipped runner, first build the native release using the
compiler pin in the main README, then run `python3 -B trial/parity.py`. It checks
the historical payloads byte for byte, compares both planner targets, and counts
Git subprocesses with a local fetch stub. On PR 14, twenty identical scopes with
different questions gave one API batch both times. Under the shipped path policy,
Git calls fell from 305 to 20. Under the candidate path policy, they fell from
205 to 15.
