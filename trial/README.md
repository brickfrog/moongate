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
