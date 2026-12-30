#!/usr/bin/env python3
# CRDs from rendered manifests to kubeconform schemas
import json, pathlib, sys, yaml

L = yaml.CSafeLoader
L.add_constructor("tag:yaml.org,2002:value", lambda l, n: l.construct_scalar(n))


def strict(s, root=False):
    if isinstance(s, list):
        for x in s:
            strict(x)
        return
    if not isinstance(s, dict):
        return
    if s.get("x-kubernetes-int-or-string"):
        s.pop("type", None)
        s.pop("anyOf", None)
        s["oneOf"] = [{"type": "string"}, {"type": "integer"}]
    if not root and "properties" in s and "additionalProperties" not in s and not s.get("x-kubernetes-preserve-unknown-fields"):
        s["additionalProperties"] = False
    if s.pop("nullable", False) and isinstance(s.get("type"), str):
        s["type"] = [s["type"], "null"]
    for k, v in s.items():
        if k == "properties":
            for x in v.values():
                strict(x)
        elif k not in ("default", "enum", "example"):
            strict(v)


src, out = map(pathlib.Path, sys.argv[1:3])
for f in src.glob("*.yaml"):
    text = f.read_text()
    if "CustomResourceDefinition" not in text:
        continue
    for d in yaml.load_all(text, Loader=L):
        if not d or d.get("kind") != "CustomResourceDefinition":
            continue
        for v in d["spec"]["versions"]:
            s = v.get("schema", {}).get("openAPIV3Schema")
            if not s:
                continue
            strict(s, root=True)
            p = out / d["spec"]["group"] / f'{d["spec"]["names"]["kind"].lower()}_{v["name"]}.json'
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(json.dumps(s, default=str))
