"""Sequential live replay for a pre-reviewed queue. Never log state or credentials."""
import argparse
import hashlib
import http.client
import json
import os
from pathlib import Path
import random
import time

LABELS = ["violation", "compliant", "insufficient_evidence"]


def read_queue(path, expected, repeats, limit):
    data = (path / "queue.json").read_bytes()
    if hashlib.sha256(data).hexdigest() != expected:
        raise ValueError("Unreviewed input, refusing to send")
    queue = json.loads(data)
    if not (0 < len(queue)*repeats <= limit <= 500 and 0 < repeats <= 10):
        raise ValueError("Invalid experiment bounds")
    jobs = []
    for key, body in queue.items():
        payload = json.loads(body)
        if (len(body.encode()) > 65536 or hashlib.sha256(body.encode()).hexdigest() != key
                or len(payload["questions"]) != 1
                or payload["model"] not in {"jev-1.13.0", "jev-1.14.0"}):
            raise ValueError("Invalid body")
        jobs.append((key, body.encode(), payload["model"], list(payload["questions"])[0]))
    return jobs


def extract(raw, model, rule):
    data = json.loads(raw)
    if data["model"] != model or list(data["answers"]) != [rule]:
        raise ValueError("Wrong model or rule")
    answer = data["answers"][rule]
    p = answer["probabilities"]
    label, conf, tokens = answer["choice"], answer["confidence"], data["usage"]["input_tokens"]
    if (answer["type"] != "choice" or set(p) != set(LABELS)
            or type(tokens) is not int or not 0 <= tokens <= 65536
            or not all(type(v) in [float, int] and 0 <= v <= 1 for v in [*p.values(), conf])
            or abs(sum(p.values())-1) > 0.001 or p[label] != max(p.values())):
        raise ValueError("Invalid response")
    return dict(model=model, label=label, p=p, confidence=conf, tokens=tokens)


def run(path, sha, repeats, limit, dry):
    jobs = read_queue(path, sha, repeats, limit)
    if dry:
        print("Verified", len(jobs)*repeats, "calls with a hard limit of", limit)
        return
    key = os.environ.pop("TYPESAFE_API_KEY").strip()
    if not key:
        raise ValueError("Missing key")
    rng = random.Random(20261212)
    headers = {"Authorization": "Bearer "+key, "Content-Type": "application/json",
               "Accept": "application/json"}
    total = attempts = 0
    connection = http.client.HTTPSConnection("api.typesafe.ai", timeout=30)
    with (path / "observations.jsonl").open("x") as out:
        for repeat in range(1, repeats+1):
            rng.shuffle(jobs)
            for digest, body, model, rule in jobs:
                backoff = 1
                while True:
                    if attempts >= limit:
                        raise ValueError("Attempt cap reached")
                    attempts += 1
                    start = time.monotonic()
                    connection.request("POST", "/v1/systemone", body, headers)
                    response = connection.getresponse()
                    raw = response.read(1048577)
                    ms = round((time.monotonic() - start)*1000)
                    if response.status in (429, 529) and backoff <= 16 and attempts < limit:
                        print("BACKOFF", attempts, response.status, backoff, flush=True)
                        time.sleep(backoff)
                        backoff *= 2
                        continue
                    if response.status != 200 or len(raw) > 1048576:
                        raise ValueError(("Unexpected response", attempts, response.status))
                    row = dict(digest=digest, repeat=repeat, attempt=attempts, ms=ms,
                               **extract(raw, model, rule))
                    line = json.dumps(row, separators=(",", ":"))
                    print(line, file=out, flush=True)
                    print("OBS", line, flush=True)
                    total += row["tokens"]
                    break
    connection.close()
    print("COMPLETE", len(jobs)*repeats, "requests", attempts, "attempts", total, "tokens")


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("path", type=Path)
    p.add_argument("sha")
    p.add_argument("repeats", type=int)
    p.add_argument("limit", type=int)
    p.add_argument("--dry", action="store_true")
    run(**vars(p.parse_args()))
