// Used only by the one-shot experiment. The Action gets a real base and head.
// Enforce one reviewed request per step, and log only typed measurements.
const { createHash } = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");
const dir = path.join(process.env.RUNNER_TEMP, "proof");
const expected = JSON.parse(fs.readFileSync(path.join(dir, "approved.json"), "utf8"));
const name = process.env.MEASUREMENT;
const send = global.fetch;
let attempted = false;
global.fetch = async (url, opts) => {
  const hash = createHash("sha256").update(opts.body).digest("hex");
  if (attempted || url !== "https://api.typesafe.ai/v1/systemone" ||
      opts.method !== "POST" || opts.redirect !== "manual" || hash !== expected[name]) {
    throw new Error("Unapproved request");
  }
  attempted = true;
  const response = await send(url, opts);
  if (!response.ok) throw new Error("Unexpected status " + response.status);
  const {model, answers, usage} = await response.clone().json();
  const answer = answers.no_runtime_rule_authoring;
  const labels = ["violation", "compliant", "insufficient_evidence"];
  const tokens = usage.input_tokens;
  const p = Object.fromEntries(labels.map((l) => [l, answer.probabilities[l]]));
  if (model !== "jev-1.13.0" || !labels.includes(answer.choice) ||
      !Number.isSafeInteger(tokens) || tokens < 0 || tokens > 65536 ||
      ![answer.confidence, ...Object.values(p)].every((n) => Number.isFinite(n) && n >= 0 && n <= 1)) {
    throw new Error("Unexpected measurement");
  }
  const row = JSON.stringify({name, hash, model, label: answer.choice, confidence: answer.confidence, p, tokens});
  fs.writeFileSync(path.join(dir, name + ".json"), row, {flag: "wx"});
  console.log("LIVE", row);
  return response;
};
