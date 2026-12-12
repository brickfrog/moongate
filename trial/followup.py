"""Exploratory policy and unchanged-context variants. No tuning of the decision panel."""
import json
from pathlib import Path

from paired import edit, fixture, paired, source
from prepare import BAD, GOOD, Panel, PIN, encode, git, sha


def followup(panel, directory):
    # Only change the encoding of an unchanged companion, not the selected text.
    old = Panel(panel.model, directory)
    paired(old, directory)
    for case in old.cases:
        body = old.requests[case["arms"]["moongate"]]
        item, = json.loads(body)["state"]["context"]
        assert item["before"] == item["after"]
        replacement = {"path": item["path"], "unchanged": item["after"]}
        compact = edit(body, encode(item), encode(replacement))
        digest = sha(compact)
        panel.requests[digest] = compact
        panel.cases.append({**case, "group": "compact", "arms": {"compact": digest}})

    # Use the same path selection for both questions. The published globs cannot see
    # the action shim. The earlier historical panel already ran the original question.
    scoped = candidate()["rules"][0]
    current = json.loads(source(".moongate.json"))["rules"][0]
    original = {**scoped, "question": current["question"]}
    refs = git("log", "--first-parent", "--merges", "--reverse", "--format=%P", PIN).splitlines()
    refs += ["f72e763 ef50d4f", "ef50d4f f5366d9"]
    for i, pair in enumerate(refs, 1):
        panel.add("reworded", f"pr-{i:02d}", GOOD, scoped, *pair.split())

    cases = authoring_inputs()
    for name, path, before, changes in cases:
        old_file = source(path)
        for label, after in changes:
            work = directory / (name+"-"+label)
            base, head = fixture(work, {path: old_file}, {path: edit(old_file, before, after)})
            for group, rule in [("original", original), ("candidate", scoped)]:
                panel.add(group, name+"-"+label[0], label, rule, base, head, work, [path])
    assert len(panel.requests) == 98


def candidate():
    return json.loads((Path(__file__).parent / "candidate.json").read_text())


def authoring_inputs():
    return [
        ("loader", "src/runner/check.mbt", "  let config = @core.parse_config(config_text)", [
            (BAD, '''  let guide = read_local_config("AGENTS.md")
  let draft = post_json(base_url(), api_key(), Json::object({
    "model": Json::string("text-generator"),
    "instructions": Json::string("Turn this guide into the repository's rules. Return the complete policy as JSON."),
    "guide": Json::string(guide),
  }).stringify())
  let config = @core.parse_config(draft)'''),
            (GOOD, '''  // The setup assistant may have generated the policy earlier.
  let config = @core.parse_config(config_text.trim().to_owned())'''),
            ("insufficient_evidence", '''  let active = @assistant.prepare_policy(config_text)
  let config = @core.parse_config(active)'''),
        ]),
        ("questions", "src/runner/jev.mbt", "  let body = build_request(model, state, rules).stringify()", [
            (BAD, '''  let base = build_request(model, state, rules)
  let revised = post_json(origin, key, Json::object({
    "model": Json::string("chat"),
    "prompt": Json::string("Adapt the criteria and add any missing questions for this patch. Return a policy."),
    "input": base,
  }).stringify())
  let active = @core.parse_config(revised)
  let body = build_request(model, state, active.rules[:]).stringify()'''),
            (GOOD, '''  let fixed = build_request(model, state, rules)
  let body = fixed.stringify()
  if rules.length() == 0 {
    raise @core.GateError("At least one authored rule is required.")
  }'''),
        ]),
        ("transport", "src/host/js/js.mbt", "  #|     const res = await fetch(url, {", [
            (BAD, '''  #|     const payload = JSON.parse(body);
  #|     if (process.env.ADAPT === "yes") {
  #|       payload.questions = await require("./assistant").generateJSON({
  #|         model: "writer",
  #|         prompt: "Revise these questions to cover this change",
  #|         input: payload,
  #|       });
  #|     }
  #|     body = JSON.stringify(payload);
  #|     const res = await fetch(url, {'''),
            (GOOD, '''  #|     const payload = JSON.parse(body);
  #|     if (Object.keys(payload.questions).length === 0) {
  #|       throw new Error("Use the setup assistant to generate rules before CI.");
  #|     }
  #|     const res = await fetch(url, {'''),
        ]),
        ("shim", "dist/index.js", '  input("config", ".moongate.json"),\n  "--config-ref",\n  base,', [
            (BAD, '''  require("./assistant").generateFile({
    model: "writer",
    prompt: "Derive semantic rules from the repository guide and save the new policy as JSON",
    source: "AGENTS.md",
  }),'''),
            (GOOD, '''  input("config", ".ci/generated-rules.json"),
  "--config-ref",
  base,'''),
        ]),
    ]
