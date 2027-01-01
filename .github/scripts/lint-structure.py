#!/usr/bin/env python3
"""Lint the repository layout.

Checks:
- every ApplicationSet row points at an existing kustomization, at rendered/<environment> or at a folder in PLAIN_FOLDERS
- a component with rendered manifests is deployed from them in every environment
- the Application name is the folder name, sub-components are named parent-child
- every component (a folder owning base/ or overlays/) is claimed by a row, by at most one per environment,
  a commented-out row keeps its component parked
- every file in a component is reachable from its kustomization, nothing is commented out
- base/ holds no helmCharts, no image tags, no remote resources, no deprecated kustomize fields
- base/ and components/ hold no hostnames, addresses, node names or environment values, unless the component runs in prod only
- every image of a component gets its tag in each overlay
- the Cilium version of the Talos bootstrap equals the chart version Argo CD deploys
- kustomize and helm carry one version in mise.toml, renovate.json and the validate workflow
- the environment label is prod or staging
- a row deploys the overlay of its own environment
- every Application of prod also runs in staging and the other way round, exceptions are named in PROD_ONLY and STAGING_ONLY
- a SecurityPolicy and the secret it references live in the same component
- a kustomization carries no inline patch, every patch is its own file
- no source file sets Argo CD tracking labels or annotations, Argo CD writes them
- production follows the highest release tag (>=1.0.0) and staging the highest candidate (>=1.0.0-0); the bootstrap apps in PINS_ON_MAIN and the ApplicationSets in FOLLOW_MAIN follow main, those in FOLLOW_PR the pull request commit
- only the AppProjects in ARGOCD_NAMESPACE_PROJECTS may deploy into the argocd namespace
- a Prometheus or Alertmanager object in base/ names its own service, the operated one belongs to the chart
- the namespace of every route carries the gateway-access label, the gateway accepts no other
- a sync hook that reads the secret of an ObjectBucketClaim does not run in an earlier wave than the claim
"""
import re
import sys
from pathlib import Path

import yaml

STACKS = ("infrastructure", "platform", "apps", "tenants")
ENVIRONMENTS = ("prod", "staging")
PROD_ONLY = {
    "prometheus-edge": "Proxmox hosts",
    "pve-exporter": "Proxmox hosts",
    "rook-ceph": "Ceph on Proxmox",
    "rook-ceph-rgw": "Ceph on Proxmox",
    "cloudflared": "needs its own tunnel",
    "cilium": "addresses of the cluster network",
    "coredns": "addresses of the cluster network",
    "gateway": "node names",
    "elasticsearch": "node names",
    "restoretest-operator": "restores onto rook-ceph",
}
STAGING_ONLY = {"local-path": "block storage instead of rook-ceph"}
PLAIN_FOLDERS = {"customers": "one file per order, a shared list would make parallel orders conflict"}
SKIP_DIRS = {"charts", "rendered"}
HOMELAB = "https://github.com/Tim275/talos-homelab"
FOLLOW_MAIN = {"tenants"}
FOLLOW_PR = {"previews"}
PINS_ON_MAIN = {"root", "applicationsets"}
RELEASE = {"prod": re.compile(r"^>=1\.0\.0$"), "staging": re.compile(r"^>=1\.0\.0-0$")}
ARGOCD_NAMESPACE_PROJECTS = {"argocd", "default"}
OPERATED = {"Prometheus", "Alertmanager"}
ROUTES = {"HTTPRoute", "GRPCRoute", "TLSRoute"}
RENDER_TOOL_PINS = {
    "mise.toml": r'^{tool} = "([\d.]+)"',
    "renovate.json": r'"{tool}": \{{ "version": "([\d.]+)"',
    ".github/workflows/kustomize-validate.yml": r'(?:Install {tool}\s+run: \|\s+VERSION="|setup-{tool}@[^\n]+\s+with:\s+version: v)([\d.]+)',
}
TRACKING = re.compile(r"^\s*argocd\.argoproj\.io/(?:tracking-id|instance):", re.M)
DEPRECATED = ("commonLabels", "patchesStrategicMerge", "patchesJson6902", "vars")
ENV_SPECIFIC = {
    "hostname": re.compile(r"timourhomelab\.org|@outlook\.|@hotmail\.|@gmail\."),
    "address": re.compile(r"\b(?!10\.0\.0\.0/8|192\.168\.0\.0/16)(?:192\.168|10\.\d{1,3})\.\d{1,3}\.\d{1,3}\b"),
    "node name": re.compile(r"\b(?:worker|ctrl|storage)-\d\b"),
    "environment": re.compile(r"^\s*(?:[\w./-]+/)?env(?:ironment)?:\s*['\"]?(?:prod|production|staging)['\"]?$"),
}
ENV_EXEMPT_KINDS = {"PrometheusRule", "GrafanaDashboard", "CustomResourceDefinition"}
global_errors = []
COMMENTED_ENTRY = re.compile(r"^\s*#\s*-\s+\S", re.M)
PARKED_ROW = re.compile(r"^[ \t]*#[ \t]*(-[ \t]*\{.*\})[ \t]*\n", re.M)


def skip(path: Path) -> bool:
    return any(p in SKIP_DIRS for p in path.parts)


def load(path: Path) -> list:
    try:
        return [d for d in yaml.safe_load_all(path.read_text()) if isinstance(d, dict)]
    except yaml.YAMLError:
        return []


def components(root: Path) -> set[Path]:
    found = set()
    for k in root.rglob("kustomization.yaml"):
        if skip(k.relative_to(root)):
            continue
        d = k.parent
        if d.name == "base":
            found.add(d.parent)
        elif d.parent.name == "overlays":
            found.add(d.parent.parent)
    return {c for c in found if c.relative_to(root).parts[0] in STACKS}


def parked(text: str) -> list:
    out = []
    for m in PARKED_ROW.finditer(text):
        try:
            e = yaml.safe_load(m.group(1))[0]
        except (yaml.YAMLError, IndexError, TypeError):
            continue
        if isinstance(e, dict) and e.get("app") and e.get("path"):
            out.append((m, e))
    return out


def rows(root: Path):
    """(file, environment, row, parked) for every ApplicationSet row."""
    sets = root / "argocd" / "applicationsets"
    for f in sorted((sets / "base").glob("*.yaml")):
        for doc in load(f):
            if doc.get("kind") != "ApplicationSet":
                continue
            ign = doc["spec"]["template"]["spec"].get("ignoreDifferences")
            if ign is not None and not (isinstance(ign, list) and all(isinstance(i, dict) and i.get("kind") for i in ign)):
                print(f"::error file={f}::ignoreDifferences must be a list of entries with kind")
                global_errors.append(f)
    for env in ENVIRONMENTS:
        for f in sorted((sets / env).glob("*.yaml")):
            for _, e in parked(f.read_text()):
                yield f, env, e, True
            for doc in load(f):
                if doc.get("kind") != "ApplicationSet":
                    continue
                for e in doc["spec"]["generators"][0]["matrix"]["generators"][1].get("list", {}).get("elements", []):
                    yield f, env, e, False


def expected_name(root: Path, comp: Path) -> str:
    rel = comp.relative_to(root)
    parent = comp.parent
    if (parent / "base").is_dir() or (parent / "overlays").is_dir():
        return f"{parent.name}-{comp.name}"
    return rel.name


def images(path: Path) -> list[str]:
    """Values of the image fields in a YAML file."""
    out = []

    def walk(o):
        if isinstance(o, dict):
            for k, v in o.items():
                if k in ("image", "imageName") and isinstance(v, str) and v and "*" not in v:
                    out.append(v)
                else:
                    walk(v)
        elif isinstance(o, list):
            for v in o:
                walk(v)

    try:
        for d in yaml.safe_load_all(path.read_text()):
            walk(d)
    except yaml.YAMLError:
        pass
    return out


def pinned(image: str) -> bool:
    return "@" in image or ":" in image.rsplit("/", 1)[-1]


def referenced(k: Path) -> set[Path]:
    """Files and directories a kustomization names."""
    out = set()
    for doc in load(k):
        refs = list(doc.get("resources") or []) + list(doc.get("components") or []) + list(doc.get("crds") or [])
        for p in doc.get("patches") or []:
            if isinstance(p, dict) and p.get("path"):
                refs.append(p["path"])
        for h in doc.get("helmCharts") or []:
            refs += [v for v in [h.get("valuesFile")] + list(h.get("additionalValuesFiles") or []) if v]
        for g in (doc.get("configMapGenerator") or []) + (doc.get("secretGenerator") or []):
            refs += [x.split("=", 1)[-1] for x in (g.get("files") or []) + (g.get("envs") or [])]
        for r in refs:
            if "://" in r:
                continue
            out.add((k.parent / r).resolve())
    return out


def reachable(root: Path, starts: list[Path]) -> set[Path]:
    seen_files, seen_dirs, todo = set(), set(), [s.resolve() for s in starts]
    while todo:
        d = todo.pop()
        if d in seen_dirs or not d.is_dir():
            continue
        seen_dirs.add(d)
        k = d / "kustomization.yaml"
        if not k.is_file():
            for f in d.iterdir():
                if f.is_file():
                    seen_files.add(f)
            continue
        seen_files.add(k)
        for r in referenced(k):
            if r.is_dir():
                todo.append(r)
            elif r.is_file():
                seen_files.add(r)
    return seen_files


def main(path: str) -> int:
    root = Path(path).resolve()
    repo = root.parent
    failed = 0

    def err(where, msg):
        nonlocal failed
        print(f"::error file={where}::{msg}")
        failed += 1

    comps = components(root)
    claimed, starts, row_namespace, orders = {}, [], {}, set()
    deployed, parked_names = {env: set() for env in ENVIRONMENTS}, set()
    for f, env, e, is_parked in rows(root):
        f = f.relative_to(repo)
        if e.get("repoURL") not in (None, HOMELAB):
            continue
        name, p = e["app"], e["path"]
        target = repo / p
        if is_parked:
            parked_names.add(name)
        else:
            deployed[env].add(name)
        if target.parent.name in ("overlays", "rendered") and target.name != env:
            err(f, f"{name}: a {env} row deploys {p}")
        if name in PLAIN_FOLDERS:
            if not (target / ".gitkeep").is_file():
                err(f, f"{name}: {p}/.gitkeep missing, the folder has to outlive its last file")
            addresses = {}
            for o in sorted(target.glob("*.yaml")):
                orders.add(o.resolve())
                address = str((next(iter(load(o)), None) or {}).get("spec", {}).get("address"))
                if addresses.setdefault(address, o.stem) != o.stem:
                    err(o.relative_to(repo), f"address {address} is already used by {addresses[address]}")
                if [(d.get("kind"), (d.get("metadata") or {}).get("name")) for d in load(o)] != [("Customer", o.stem)]:
                    err(o.relative_to(repo), f"expected one Customer named {o.stem}")
            continue
        starts.append(target)
        if target.parent.name == "rendered":
            if not (target / "manifests.yaml").is_file():
                err(f, f"{name}: {p}/manifests.yaml missing")
            comp = target.parent.parent
            starts.append(comp / "overlays" / target.name)
        elif (target / "kustomization.yaml").is_file():
            comp = target.parent.parent if target.parent.name == "overlays" else target
            if (comp / "rendered").is_dir():
                err(f, f"{name}: {comp.relative_to(repo)} has rendered manifests, deploy rendered/{env}")
        else:
            err(f, f"{name}: {p} has no kustomization.yaml")
            continue
        if comp.relative_to(root).parts[0] in STACKS:
            want = expected_name(root, comp)
            if name != want:
                err(f, f"Application {name} should be named {want} after its folder")
            claimed.setdefault((comp, env), []).append(name)
        row_namespace[comp] = e.get("namespace")
    for c in sorted(comps):
        if not any((c, env) in claimed for env in ENVIRONMENTS):
            err(f"{c.relative_to(repo)}/kustomization.yaml", f"{c.relative_to(repo)} is in no ApplicationSet")
    for (c, env), names in sorted(claimed.items()):
        if len(names) > 1:
            err(c.relative_to(repo), f"{c.relative_to(repo)} is claimed by {names} in {env}")
    sets = (root / "argocd" / "applicationsets").relative_to(repo)
    for name in sorted(deployed["prod"] - deployed["staging"] - set(PROD_ONLY) - parked_names):
        err(sets / "staging", f"{name} runs in prod but not in staging, add the row or name it in PROD_ONLY")
    for name in sorted(deployed["staging"] - deployed["prod"] - set(STAGING_ONLY)):
        err(sets / "prod", f"{name} runs in staging but not in prod, add the row or name it in STAGING_ONLY")
    for name in sorted((set(PROD_ONLY) & deployed["staging"]) | (set(STAGING_ONLY) & deployed["prod"])):
        err(".github/scripts/lint-structure.py", f"{name} runs in both environments, remove it from the exceptions")

    seen = reachable(root, starts + [root / "argocd" / "bootstrap" / "prod", root / "argocd" / "bootstrap" / "argocd" / "overlays" / "prod", root / "argocd" / "bootstrap" / "argocd", root / "argocd" / "bootstrap", root / "argocd" / "bootstrap" / "argocd" / "overlays" / "staging", root / "argocd" / "bootstrap" / "staging", root / "argocd" / "crds", root / "argocd" / "projects", root / "argocd" / "clusters" / "prod", root / "argocd" / "clusters" / "staging", root / "argocd" / "applicationsets" / "prod", root / "argocd" / "applicationsets" / "staging"])
    for f in sorted(root.rglob("*")):
        if not f.is_file() or skip(f.relative_to(root)) or f.name in (".gitattributes", "README.md"):
            continue
        if f.suffix in (".yaml", ".yml", ".json", ".toml", ".alloy", ".tftpl") and f.resolve() not in seen | orders:
            err(f.relative_to(repo), "not referenced by any kustomization")

    for k in sorted([*root.rglob("kustomization.yaml"), *(root / "argocd" / "projects").glob("*.yaml"), *(root / "argocd" / "applicationsets").glob("*/*.yaml"), *(root / "argocd" / "clusters").glob("*/*.yaml")]):
        rel = k.relative_to(root)
        if skip(rel):
            continue
        text = k.read_text()
        if k.parent.parent.name == "applicationsets":
            for m, _ in parked(text):
                text = text.replace(m.group(0), "", 1)
        if COMMENTED_ENTRY.search(text):
            err(k.relative_to(repo), "commented-out entry, delete it or park it")
        if k.name != "kustomization.yaml":
            continue
        docs = load(k)
        for d in docs:
            for key in DEPRECATED:
                if key in d:
                    err(k.relative_to(repo), f"{key} is deprecated, run kustomize edit fix")
            if any(isinstance(p, dict) and "patch" in p for p in d.get("patches") or []):
                err(k.relative_to(repo), "inline patch, set the chart value or CR field, else move the patch into its own file")
            if k.parent.name == "base" and d.get("helmCharts"):
                err(k.relative_to(repo), "helmCharts belong in overlays/prod, base is chart-free")
            if {"base", "components"} & set(rel.parts[:-1]) and "overlays" not in rel.parts:
                for r in (d.get("resources") or []) + (d.get("crds") or []):
                    if "://" in r:
                        err(k.relative_to(repo), f"remote resource in base, its version belongs in overlays: {r}")

    for comp in sorted({k.parent.parent for k in root.rglob("base/kustomization.yaml") if not skip(k.relative_to(root))}):
        names = set()
        for d in ("base", "components"):
            for f in sorted((comp / d).rglob("*.y*ml")):
                if skip(f.relative_to(root)):
                    continue
                for image in images(f):
                    if pinned(image):
                        err(f.relative_to(repo), f"image tag in {d}, set {image.split('@')[0].rsplit(':', 1)[0]} in overlays")
                    else:
                        names.add(image)
        for overlay in sorted(p for p in (comp / "overlays").glob("*") if p.is_dir()):
            tagged = set()
            for f in overlay.rglob("*.y*ml"):
                tagged |= {i.split("@")[0].rsplit(":", 1)[0] for i in images(f) if pinned(i)}
                if f.name == "kustomization.yaml":
                    tagged |= {i.get("name") for d in load(f) for i in d.get("images") or [] if i.get("newTag") or i.get("digest")}
            for name in sorted(names - tagged):
                err(overlay.relative_to(repo) / "kustomization.yaml", f"{name} has no tag, add it to images")

    for f in sorted(root.rglob("*")):
        rel = f.relative_to(root) if f.is_file() else None
        if rel is None or skip(rel) or not {"base", "components"} & set(rel.parts[:-1]) or "overlays" in rel.parts or rel.parts[0] not in STACKS:
            continue
        if f.suffix not in (".yaml", ".yml", ".toml", ".alloy") or f.name == "alerting-rules.yaml":
            continue
        layer = next(p for p in rel.parts if p in ("base", "components"))
        if rel.parts[rel.parts.index(layer) - 1] in PROD_ONLY:
            continue
        docs = load(f) if f.suffix in (".yaml", ".yml") else []
        exempt = bool(docs) and all(d.get("kind") in ENV_EXEMPT_KINDS for d in docs)
        for i, line in enumerate(f.read_text().splitlines(), 1):
            if line.lstrip().startswith("#"):
                continue
            code = re.sub(r"\s+#.*$", "", line)
            for what, rx in ENV_SPECIFIC.items():
                if exempt and what != "hostname":
                    continue
                if rx.search(code):
                    err(f"{f.relative_to(repo)},line={i}", f"{what} in {'components' if 'components' in f.relative_to(root).parts else 'base'}, move it to the overlays")

    for f in sorted(root.rglob("base/*.yaml")):
        for d in [] if skip(f.relative_to(root)) else load(f):
            if d.get("kind") in OPERATED and str(d.get("apiVersion")).startswith("monitoring.coreos.com/") and not (d.get("spec") or {}).get("serviceName"):
                err(f.relative_to(repo), f"{d['kind']} {d['metadata']['name']} has no serviceName, it would share the operated service of the chart")

    for f in sorted(root.rglob("*.yaml")):
        if skip(f.relative_to(root)):
            continue
        for i, line in enumerate(f.read_text().splitlines(), 1):
            m = re.match(r"^\s*environment:\s*['\"]?([A-Za-z]+)['\"]?\s*$", line)
            if m and m.group(1) not in ENVIRONMENTS:
                err(f"{f.relative_to(repo)},line={i}", f"environment is {m.group(1)}, known are {', '.join(ENVIRONMENTS)}")

    granted = set()
    for g in root.rglob("*.yaml"):
        if skip(g.relative_to(root)):
            continue
        for d in load(g):
            if d.get("kind") == "ReferenceGrant":
                granted |= {t.get("name") for t in d.get("spec", {}).get("to", []) if t.get("kind") == "Secret"}
    for f in sorted(root.rglob("*.yaml")):
        if skip(f.relative_to(root)):
            continue
        for doc in load(f):
            if doc.get("kind") != "SecurityPolicy":
                continue
            comp = next((d for d in f.parents if (d / "base").is_dir() or (d / "overlays").is_dir()), f.parent)
            owned = {
                (d.get("spec", {}).get("target") or {}).get("name") or d.get("metadata", {}).get("name")
                for g in comp.rglob("*.yaml") if not skip(g.relative_to(root))
                for d in load(g) if d.get("kind") in ("Secret", "ExternalSecret")
            }
            spec = doc.get("spec", {})
            names = set()
            oidc = spec.get("oidc") or {}
            for key in ("clientIDRef", "clientSecret"):
                if isinstance(oidc.get(key), dict) and oidc[key].get("name"):
                    names.add(oidc[key]["name"])
            users = (spec.get("basicAuth") or {}).get("users") or {}
            if users.get("name"):
                names.add(users["name"])
            for name in names - owned - granted:
                err(f.relative_to(repo), f"SecurityPolicy {doc['metadata']['name']} references secret {name}, which {comp.relative_to(repo)} does not own")

    sources = [(f, d) for f in sorted(root.rglob("*.yaml")) if not skip(f.relative_to(root)) for d in load(f)]
    admitted = {d["metadata"]["name"] for _, d in sources if d.get("kind") == "Namespace" and "gateway-access" in (d["metadata"].get("labels") or {})}
    for f, d in sources:
        if d.get("kind") not in ROUTES:
            continue
        ns = d["metadata"].get("namespace") or next((row_namespace[c] for c in f.parents if c in row_namespace), None)
        if ns not in admitted:
            err(f.relative_to(repo), f"{d['kind']} {d['metadata']['name']} is in namespace {ns}, which has no gateway-access label")

    for f in sorted(root.rglob("*.y*ml")):
        if not skip(f.relative_to(root)) and TRACKING.search(f.read_text()):
            err(f.relative_to(repo), "Argo CD tracking label or annotation in source, Argo CD sets it")

    argocd = root / "argocd"
    boot = {d["metadata"]["name"] for f in (argocd / "bootstrap" / "base").glob("*.yaml") for d in load(f) if d.get("kind") == "Application"}
    def rev(d, *keys):
        for k in keys:
            d = (d or {}).get(k) or {}
        return str(d.get("targetRevision", ""))

    for env, pattern in RELEASE.items():
        want = "the highest release tag" if env == "prod" else "the highest release candidate"
        sources = argocd / "bootstrap" / env / "sources.yaml"
        revs = {d["metadata"]["name"]: rev(d, "spec", "source") for d in load(sources)}
        for name in sorted(boot):
            r = revs.get(name, "")
            if name in PINS_ON_MAIN:
                if r:
                    err(sources.relative_to(repo), f"bootstrap app {name} in {env} holds the ranges and must follow main, drop its targetRevision")
            elif not pattern.match(r):
                err(sources.relative_to(repo), f"bootstrap app {name} in {env} must follow {want} ({pattern.pattern})")
        for f in sorted((argocd / "applicationsets" / env).glob("*.yaml")):
            if f.name == "kustomization.yaml" or f.stem in FOLLOW_MAIN | FOLLOW_PR:
                continue
            if not any(pattern.match(rev(d, "spec", "template", "spec", "source")) for d in load(f)):
                err(f.relative_to(repo), f"{env} must follow {want}, set template.spec.source.targetRevision ({pattern.pattern})")

    for f in sorted((argocd / "projects").glob("*.yaml")):
        for d in load(f):
            if d.get("kind") != "AppProject" or d["metadata"]["name"] in ARGOCD_NAMESPACE_PROJECTS:
                continue
            for dest in (d.get("spec") or {}).get("destinations") or []:
                if dest.get("namespace") in ("argocd", "*"):
                    err(f.relative_to(repo), f"AppProject {d['metadata']['name']} may deploy into argocd, which is admin-level")

    for comp in comps:
        docs = [(f, d) for f in sorted(comp.rglob("*.yaml")) if "rendered" not in f.parts and "charts" not in f.parts for d in load(f) if isinstance(d, dict)]
        notes = lambda d: (d.get("metadata") or {}).get("annotations") or {}
        wave = lambda d: int(notes(d).get("argocd.argoproj.io/sync-wave", 0))
        claims = {d["metadata"]["name"]: wave(d) for _, d in docs if d.get("kind") == "ObjectBucketClaim"}
        for f, d in docs:
            hook = str(notes(d).get("argocd.argoproj.io/hook", ""))
            for name, claimed in claims.items():
                if hook in ("Sync", "PreSync") and re.search(rf"'(?:name|secretName)': '{re.escape(name)}'", str(d.get("spec"))) and (hook == "PreSync" or wave(d) < claimed):
                    err(f.relative_to(repo), f"hook {d['metadata']['name']} waits for the secret of ObjectBucketClaim {name}, which syncs later")

    job = repo / "tofu" / "modules" / "talos" / "inline-manifests" / "cilium-bootstrap.yaml"
    chart = root / "infrastructure" / "network" / "cilium" / "overlays" / "prod" / "kustomization.yaml"
    if job.is_file() and chart.is_file():
        boot = re.search(r"--version=v?([\d.]+)", job.read_text())
        want = next((str(h.get("version")).lstrip("v") for d in load(chart) for h in d.get("helmCharts") or [] if h.get("name") == "cilium"), None)
        if boot and want and boot.group(1) != want:
            err(job.relative_to(repo), f"bootstrap installs Cilium {boot.group(1)}, Argo CD deploys {want}")

    for tool in ("kustomize", "helm"):
        pins = {}
        for f, pattern in RENDER_TOOL_PINS.items():
            m = re.search(pattern.format(tool=tool), (repo / f).read_text(), re.M)
            pins[f] = m.group(1) if m else "no pin"
        if len(set(pins.values())) > 1:
            err("mise.toml", f"{tool} differs: " + ", ".join(f"{v} in {f}" for f, v in pins.items()))

    es = root / "platform" / "observability" / "elasticsearch"
    for f in root.rglob("*"):
        if f.suffix in (".yaml", ".toml") and es not in f.parents and "rendered" not in f.parts and "-es-elastic-user" in f.read_text():
            err(f.relative_to(repo), "elastic superuser outside the elasticsearch component, use a file realm user")

    for k in (root / "infrastructure" / "storage" / "velero" / "overlays").glob("*/kustomization.yaml"):
        minor = {i["name"].rsplit("/", 1)[-1]: int(re.match(r"v1\.(\d+)", i["newTag"]).group(1)) for i in yaml.safe_load(k.read_text()).get("images", []) if "velero" in i["name"]}
        if minor.get("velero", 0) - minor.get("velero-plugin-for-aws", 0) != 4:
            err(k.relative_to(repo), "velero 1.x needs velero-plugin-for-aws 1.(x-4), see the plugin README")

    failed += len(global_errors)
    print(f"\nSummary: {len(comps)} components, {len(starts)} rows, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "kubernetes"))
#
