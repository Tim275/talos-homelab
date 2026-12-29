#!/usr/bin/env python3
"""Run promtool unit tests against the PrometheusRule CRDs.

Extracts every .spec.groups from PrometheusRule CRs into one raw rules file
(.github/tests/alerts/.rules.generated.yaml), then runs `promtool test rules`
on each *_test.yaml in that directory. The test files reference the generated
rules via `rule_files: [.rules.generated.yaml]`.
"""
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import yaml

TESTS_DIR = Path(".github/tests/alerts")
GENERATED = TESTS_DIR / ".rules.generated.yaml"


def extract_rules(root: Path) -> int:
    groups = []
    seen = set()
    for path in root.rglob("*.yaml"):
        if "/charts/" in str(path):
            continue
        try:
            docs = list(yaml.load_all(path.open(), Loader=yaml.CSafeLoader))
        except yaml.YAMLError:
            continue
        for doc in docs:
            if not isinstance(doc, dict) or doc.get("kind") != "PrometheusRule":
                continue
            for grp in doc.get("spec", {}).get("groups", []):
                if grp.get("name") in seen:
                    continue
                seen.add(grp.get("name"))
                groups.append(grp)
    GENERATED.write_text(yaml.safe_dump({"groups": groups}))
    return len(groups)


def untested_critical() -> list[str]:
    """Critical alerts that no test makes fire."""
    fires = set()
    for tf in TESTS_DIR.glob("*_test.yaml"):
        for case in (yaml.safe_load(tf.read_text()) or {}).get("tests") or []:
            for t in case.get("alert_rule_test") or []:
                fires |= {(t["alertname"], a["exp_labels"].get("severity")) for a in t.get("exp_alerts") or []}
            for t in case.get("promql_expr_test") or []:
                for s in t.get("exp_samples") or []:
                    m = re.search(r'alertname="(\w+)".*severity="(\w+)"', s.get("labels") or "")
                    if m and s["value"] > 0 and 'alertstate="firing"' in t["expr"]:
                        fires.add(m.groups())
    groups = yaml.safe_load(GENERATED.read_text())["groups"]
    return sorted(
        r["alert"]
        for g in groups
        for r in g.get("rules") or []
        if "alert" in r and r["labels"]["severity"] == "critical" and (r["alert"], "critical") not in fires
    )


def run_test(tf: Path) -> subprocess.CompletedProcess:
    return subprocess.run(["promtool", "test", "rules", tf.name], capture_output=True, text=True, cwd=TESTS_DIR)


def main(root: str = "kubernetes") -> int:
    n = extract_rules(Path(root))
    print(f"extracted {n} rule groups from {root}")
    test_files = sorted(TESTS_DIR.glob("*_test.yaml"))
    if not test_files:
        print("no *_test.yaml files found")
        return 1
    failures = 0
    with ThreadPoolExecutor() as pool:
        procs = pool.map(run_test, test_files)
    for tf, proc in zip(test_files, procs):
        print(f"--- {tf.name} ---")
        print((proc.stdout + proc.stderr).strip())
        if proc.returncode != 0:
            failures += 1
    untested = untested_critical()
    GENERATED.unlink(missing_ok=True)
    for name in untested:
        print(f"::error::{name} is critical but no test makes it fire")
    print(f"\nSummary: {len(test_files)} test file(s), {failures} failed")
    return 1 if failures or untested else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "kubernetes"))
#
