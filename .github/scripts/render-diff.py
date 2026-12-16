#!/usr/bin/env python3
"""Render every overlay a pull request touches, at base and at head, and report what changes.

Usage: render-diff.py <base-sha>   (run from the head checkout)
Writes a markdown report to stdout. Fails when a prod overlay loses a data object
(PVC, StatefulSet volume template, database/queue/vault CR), unless ALLOW_DATA_REMOVAL is set.
"""
import difflib
import os
import subprocess
import sys
import tempfile
from pathlib import Path

import yaml

MAX_LINES = 200
DATA_KINDS = {"PersistentVolumeClaim", "Cluster", "Kafka", "KafkaNodePool", "Elasticsearch", "OpenBaoCluster", "RedisReplication"}


def run(*cmd, cwd=None):
    return subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)


def component(tree: Path, changed: str) -> str | None:
    """Folder that owns overlays/ and contains the changed file."""
    d = (tree / changed).parent
    while d != tree and tree in d.parents:
        if (d / "overlays").is_dir():
            return str(d.relative_to(tree))
        d = d.parent
    return None


def render(tree: Path, overlay: str) -> str | None:
    if not (tree / overlay / "kustomization.yaml").is_file():
        return None
    r = run("kustomize", "build", "--enable-helm", "--load-restrictor", "LoadRestrictionsNone", overlay, cwd=tree)
    return r.stdout if r.returncode == 0 else f"BUILD FAILED\n{r.stderr}"


def data_objects(text: str | None) -> set[str]:
    """Objects whose removal or rename deletes data; StatefulSets count once per volume template."""
    found = set()
    if not text or text.startswith("BUILD FAILED"):
        return found
    for o in yaml.safe_load_all(text):
        if not isinstance(o, dict):
            continue
        kind, meta = o.get("kind"), o.get("metadata") or {}
        name = f"{meta.get('namespace', '')}/{meta.get('name')}"
        if kind == "Cluster" and not str(o.get("apiVersion", "")).startswith("postgresql.cnpg.io"):
            continue
        if kind in DATA_KINDS:
            found.add(f"{kind} {name}")
        elif kind == "StatefulSet":
            for t in (o.get("spec") or {}).get("volumeClaimTemplates") or []:
                found.add(f"StatefulSet {name} volume {t['metadata']['name']}")
    return found


def main(base_sha: str) -> int:
    head = Path.cwd()
    base = Path(tempfile.mkdtemp()) / "base"
    if run("git", "worktree", "add", "--detach", str(base), base_sha).returncode != 0:
        print(f"cannot check out {base_sha}")
        return 1
    changed = run("git", "diff", "--name-only", base_sha, "HEAD", "--", "kubernetes").stdout.split()
    comps = {c for f in changed for t in (head, base) if (c := component(t, f))}
    overlays = sorted({str(p.relative_to(t)) for t in (head, base) for c in comps for p in (t / c / "overlays").glob("*") if p.is_dir()})
    lost = []
    print("### Render diff\n")
    if not overlays:
        print("No overlay is affected by this change.")
    for overlay in overlays:
        old, new = render(base, overlay), render(head, overlay)
        if overlay.endswith("/prod") and not (new or "").startswith("BUILD FAILED"):
            lost += [f"`{overlay}`: {o}" for o in sorted(data_objects(old) - data_objects(new))]
        if old == new:
            print(f"- `{overlay}`: identical")
            continue
        diff = list(difflib.unified_diff((old or "").splitlines(), (new or "").splitlines(), "base", "head", lineterm="", n=2))
        added = sum(1 for l in diff if l.startswith("+") and not l.startswith("+++"))
        removed = sum(1 for l in diff if l.startswith("-") and not l.startswith("---"))
        state = "new" if old is None else "removed" if new is None else f"+{added} -{removed} lines"
        print(f"- `{overlay}`: {state}\n\n<details><summary>diff</summary>\n\n```diff")
        print("\n".join(diff[:MAX_LINES]))
        if len(diff) > MAX_LINES:
            print(f"... {len(diff) - MAX_LINES} more lines")
        print("```\n\n</details>\n")
    run("git", "worktree", "remove", "--force", str(base))
    if lost:
        print("### Data objects removed or renamed in prod\n")
        print("\n".join(f"- {l}" for l in lost))
        if not os.environ.get("ALLOW_DATA_REMOVAL"):
            print("data objects removed in prod:", *lost, sep="\n  ", file=sys.stderr)
            print("\nBlocked: Argo CD would prune these together with their data. Add the label `allow-data-removal` if intended.")
            return 1
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    sys.exit(main(sys.argv[1]))
#
