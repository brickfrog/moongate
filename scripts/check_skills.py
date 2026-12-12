#!/usr/bin/env python3
"""Validate skill frontmatter and the schemas used by the setup skill.

An unquoted description containing ": " parses as a mapping and the loader
rejects the whole file. That error surfaces when someone installs the skill,
not when we write it, so it is checked here.
"""

import json
import pathlib
import sys

import jsonschema
import yaml


def check_schemas() -> None:
    refs = pathlib.Path("skills/moongate-setup/references")
    for schema_name, root_file, example_file in [
        ("moongate", ".moongate.json", "policy.json"),
        ("cases", ".moongate.cases.json", "cases.json"),
        ("answers", ".moongate.answers.json", "answers.json"),
    ]:
        schema = json.loads((refs / f"{schema_name}.schema.json").read_text())
        jsonschema.Draft202012Validator.check_schema(schema)
        validator = jsonschema.Draft202012Validator(schema)
        for path in [pathlib.Path(root_file), *pathlib.Path("examples").glob(f"*/{example_file}")]:
            validator.validate(json.loads(path.read_text()))


def main() -> int:
    problems = []
    skills = sorted(pathlib.Path("skills").rglob("SKILL.md"))
    if not skills:
        print("no SKILL.md found under skills/")
        return 1
    for path in skills:
        text = path.read_text(encoding="utf-8")
        if not text.startswith("---"):
            problems.append(f"{path}: no frontmatter")
            continue
        block = text.split("---", 2)[1]
        try:
            data = yaml.safe_load(block)
        except yaml.YAMLError as err:
            problems.append(f"{path}: {err}")
            continue
        if not isinstance(data, dict):
            problems.append(f"{path}: frontmatter is not a mapping")
            continue
        for key in ("name", "description"):
            value = data.get(key)
            if not isinstance(value, str) or not value.strip():
                problems.append(f"{path}: missing or empty {key}")
    for problem in problems:
        print(problem)
    check_schemas()
    print(f"checked {len(skills)} skill(s) and the policy, case and answer schemas")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
