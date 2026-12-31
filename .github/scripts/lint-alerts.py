#!/usr/bin/env python3
"""Lint PrometheusRule CRDs: promtool syntax + required annotations/labels + location guard.

Required per alert rule:
- annotations.summary
- labels.severity

Location guard: every PrometheusRule must live under ALERTS_TREE. A second rule-world
outside the curated tree accumulated 24 stray alerts (dead metrics, duplicates, a pruned
zombie) before the 2026-07-14 consolidation — this check keeps the inventory single-source.
Deliberate exceptions go into LOCATION_WHITELIST (repo-relative path prefixes).
"""
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

import yaml

REQUIRED_ANNOTATIONS = ["summary"]
REQUIRED_LABELS = ["severity"]
VALID_SEVERITIES = {"critical", "warning", "info"}
# neue Regel: alte streichen oder die Grenze bewusst anheben
MAX_ALERTS = 153
ALERTS_TREE = "kubernetes/infrastructure/monitoring/alerting/"
LOCATION_WHITELIST: tuple[str, ...] = (
    # Recording-Rules + lokale Alerts des Edge-Prometheus — gehoeren zu einer
    # eigenen Instanz mit eigenem Alertmanager (disconnected/air-gap-Faehigkeit),
    # nicht in den zentralen Alert-Baum/das zentrale dead-alert-check-Inventar.
    "kubernetes/infrastructure/monitoring/prometheus-edge/",
)


def iter_prometheus_rules(root: Path):
    for path in root.rglob("*.yaml"):
        if "/charts/" in str(path):
            continue
        try:
            with path.open() as f:
                docs = list(yaml.load_all(f, Loader=yaml.CSafeLoader))
        except yaml.YAMLError:
            continue
        for doc in docs:
            if not isinstance(doc, dict):
                continue
            if doc.get("kind") == "PrometheusRule":
                yield path, doc


def check_promtool_syntax(rule_doc: dict) -> tuple[bool, str]:
    spec = rule_doc.get("spec", {})
    rules_yaml = yaml.safe_dump({"groups": spec.get("groups", [])})
    with tempfile.NamedTemporaryFile("w", suffix=".yaml", delete=False) as tmp:
        tmp.write(rules_yaml)
        tmp_path = tmp.name
    try:
        proc = subprocess.run(
            ["promtool", "check", "rules", tmp_path],
            capture_output=True,
            text=True,
        )
        return proc.returncode == 0, proc.stdout + proc.stderr
    finally:
        os.unlink(tmp_path)


def check_annotations(rule_doc: dict) -> list[str]:
    violations: list[str] = []
    for grp in rule_doc.get("spec", {}).get("groups", []):
        for rule in grp.get("rules", []):
            alert_name = rule.get("alert")
            if not alert_name:
                continue
            ann = rule.get("annotations") or {}
            lbl = rule.get("labels") or {}
            missing: list[str] = []
            for key in REQUIRED_ANNOTATIONS:
                if not ann.get(key):
                    missing.append(f"annotations.{key}")
            for key in REQUIRED_LABELS:
                if not lbl.get(key):
                    missing.append(f"labels.{key}")
            severity = lbl.get("severity")
            if severity and severity not in VALID_SEVERITIES:
                missing.append(
                    f"labels.severity={severity!r} (must be one of {sorted(VALID_SEVERITIES)})"
                )
            # kube_*-Gauges entstehen erst beim Ereignis mit Wert 1, increase/rate bleibt 0
            for metric in re.findall(r"\b(?:increase|i?rate)\s*\(\s*\(*\s*(kube_\w+)", str(rule.get("expr"))):
                if not metric.endswith("_total"):
                    missing.append(f"increase/rate on gauge {metric}")
            if missing:
                violations.append(f"{alert_name}: {', '.join(missing)}")
    return violations


def check_location(path: Path) -> bool:
    posix = path.as_posix()
    if ALERTS_TREE in posix:
        return True
    return any(w in posix for w in LOCATION_WHITELIST)


def main(root: str) -> int:
    root_path = Path(root)
    syntax_failures = 0
    annotation_failures = 0
    location_failures = 0
    files_checked = 0
    alerts = 0

    for path, doc in iter_prometheus_rules(root_path):
        files_checked += 1
        if ALERTS_TREE in path.as_posix():
            alerts += sum("alert" in r for g in doc.get("spec", {}).get("groups") or [] for r in g.get("rules") or [])

        if not check_location(path):
            print(
                f"::error file={path}::PrometheusRule outside the curated alerts tree "
                f"({ALERTS_TREE}) — move it there or whitelist it deliberately"
            )
            location_failures += 1

        ok, output = check_promtool_syntax(doc)
        if not ok:
            print(f"::error file={path}::promtool syntax error")
            print(output)
            syntax_failures += 1

        violations = check_annotations(doc)
        if violations:
            print(f"::error file={path}::missing required annotations/labels")
            for v in violations:
                print(f"  - {v}")
            annotation_failures += 1

    print(f"\nSummary: {files_checked} PrometheusRule files checked, {alerts} alerts (max {MAX_ALERTS})")
    print(f"  syntax failures: {syntax_failures}")
    print(f"  annotation failures: {annotation_failures}")
    print(f"  location failures: {location_failures}")

    if alerts > MAX_ALERTS:
        print(f"::error::{alerts} alerts, limit is {MAX_ALERTS}: remove one or raise MAX_ALERTS on purpose")
        return 1
    if syntax_failures or annotation_failures or location_failures:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "kubernetes"))
#
