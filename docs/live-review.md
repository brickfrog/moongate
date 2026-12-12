# Optional live review

Use `check` to ask TypeSafe Jev about a new change. Use [policy tests](../README.md) to decide whether you trust the question, its scope and its cutoffs. A live answer can vary on a rerun. Keep it advisory while you collect examples.

## Run locally

Use a trusted executable from the repository root. Set `TYPESAFE_API_KEY` in the environment. Preview the same refs and policy before sending code.

```sh
moongate plan  --base origin/main --head HEAD --config-ref origin/main
moongate check --base origin/main --head HEAD --config-ref origin/main
```

By default the CLI reads `.moongate.json` from the working tree. `--config-ref` reads it from the named commit. Both commands accept `--config PATH`. Choose `--format json` for machine-readable reports. `check` also supports `--format github` for workflow annotations.

## Run on trusted pull requests

Use a separate workflow with a TypeSafe repository secret. The example loads the policy from the base commit and reads the proposed change through Git. It skips fork and Dependabot events. Only use a secret-bearing workflow where you trust the people who can edit that workflow. This example uses the feature commit that contains the offline and live modes.

```yaml
name: Advisory review
on:
  pull_request:
    types: [opened, synchronize, reopened]
permissions:
  contents: read
jobs:
  review:
    if: >-
      github.event.pull_request.head.repo.full_name == github.repository &&
      github.actor != 'dependabot[bot]'
    runs-on: ubuntu-latest
    timeout-minutes: 10
    continue-on-error: true
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09
        with:
          ref: ${{ github.event.pull_request.base.sha }}
          fetch-depth: 0
          persist-credentials: false
      - uses: brickfrog/moongate@d2746cf4dce62e5d8d3a73ad3282fbee2010f3fe
        with:
          mode: check
          base: ${{ github.event.pull_request.base.sha }}
          head: ${{ github.event.pull_request.head.sha }}
          api-key: ${{ secrets.TYPESAFE_API_KEY }}
```

`continue-on-error` keeps this optional job from deciding CI success, including when the service is unavailable. The runner still reports its actual exit status. Existing Action calls with `base` or `head` and no `mode` select `check`. Both refs are required. `repository` selects the working directory and `config` selects the policy path within it. Live mode always uses the base policy.

In this repository the [live workflow](../.github/workflows/semantic.yml) also requires the Actions variable `MOONGATE_LIVE_REVIEW` to equal `true`. The [policy test job](../.github/workflows/ci.yml) has no such dependency.

## Interpret the result

A rule emits one decision for its entire change. A warning begins with `[violation]`, `[needs review]` or `[not evaluated]`. `choice=` shows the raw model answer. Only a violation displays the prewritten finding. A review names the missing evidence or failed cutoffs. The JSON report retains the rule's message and validated answer when available.

| Exit | Live outcome |
| --- | --- |
| 0 | Pass, no matching rules, an advisory violation, a referral to review or unavailable evidence on an advisory rule |
| 1 | An accepted violation on an explicitly blocking rule |
| 2 | Invalid input, Git or transport failure, a model mismatch, or unavailable evidence on a blocking rule |

An unavailable rule never counts as compliant. An operational failure takes precedence over a violation. A blocking rule must declare both thresholds. An inconclusive answer still goes to review. Keep live review advisory unless you have independently justified changing those consequences.

## Publish a check run

The default output goes to the workflow log. To also publish a check run called **Moongate**, grant the job `checks: write` alongside `contents: read` and supply `github-token: ${{ secrets.GITHUB_TOKEN }}`. An installation token from your GitHub App can publish under that app's identity. Neither option supplies the TypeSafe key. The separate check run reuses the same answers without another model request.

The summary includes multi-file changes, review decisions and unavailable evidence. A single-file violation is anchored at line 1 because Jev gives no line number. Annotations are sent in batches of up to 50. The check stays pending until the final batch succeeds. The check maps exit codes 0, 1 and 2 to `success`, `failure` and `action_required`. Publishing errors exit 2.

## What leaves the repository

Live evaluation and an explicitly authorized recording send Git IDs, selected paths and patches, specified before/after context, a model name and the questions grouped into each batch. Unchanged companion files can therefore be sent in full. Treat the repository content as untrusted input. The runner uses a fixed preamble and validates the response, but a model can still be misled by text in a patch.

The transport reads `TYPESAFE_API_KEY` from the environment and strips it and Action inputs from Git subprocesses. `TYPESAFE_BASE_URL` can override the service origin. Use only a trusted origin. The client permits HTTP on numeric loopback addresses for tests.

A fixed model name must match the model in the response. Live mode also supports the moving aliases `jev-latest` and `jev-preview`. Labeled tests require a pin so the answering model can be verified later.
