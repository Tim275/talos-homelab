#!/usr/bin/env python3
"""Lint cluster-wide access to Secrets in the rendered manifests.

A ClusterRoleBinding whose role can read every Secret must be named in ALLOWED.
"""
import sys
from pathlib import Path

import yaml

READ = {"get", "list", "watch", "*"}
BUILTIN = {"cluster-admin", "admin", "edit"}

# subject -> why it reads Secrets in every namespace
ALLOWED = {
    "Group:crossplane:masters": "chart binding, no identity carries the group",
    "Group:oidc-grp:cluster-admins": "the administrators",
    "argo-rollouts/argo-rollouts": "analysis and notification secrets of every rollout",
    "argocd/argocd-application-controller": "applies and compares every resource",
    "argocd/argocd-orphan-check": "lists every kind to find leftovers of deleted applications",
    "argocd/argocd-server": "shows and deletes the resources of every application",
    "cert-manager/cert-manager": "writes the certificate secrets",
    "cert-manager/cert-manager-cainjector": "reads CA secrets to inject them into webhooks",
    "cnpg-system/cloudnative-pg": "database credentials and certificates of every cluster",
    "cnpg-system/cnpg-plugin-barman-cloud": "object store credentials of every cluster",
    "crossplane-system/crossplane": "connection secrets of composed resources",
    "elastic-system/elastic-operator": "credentials and certificates of the elastic stack",
    "external-secrets/external-secrets": "writes the synced secrets",
    "external-secrets/external-secrets-cert-controller": "chart default, keeps the webhook certificate",
    "gateway/envoy-gateway": "TLS and OIDC secrets referenced by routes",
    "kafka/strimzi-cluster-operator": "user and cluster certificates",
    "kube-system/cilium-operator": "chart default tls.secretSync, unused here, goes with the next cilium change",
    "monitoring/kube-prometheus-stack-operator": "writes the configuration secrets of prometheus and alertmanager",
    "redis-operator-system/redis-operator": "passwords of every redis instance",
    "reloader/reloader-reloader": "watches secrets to restart their workloads",
    "rook-ceph/objectstorage-provisioner": "bucket credentials",
    "rook-ceph/rook-ceph-rbd-csi-ceph-com-ctrlplugin-sa": "storage class secrets for provisioning",
    "rook-ceph/rook-ceph-rbd-csi-ceph-com-nodeplugin-sa": "storage class secrets for mounting",
    "rook-ceph/rook-ceph-system": "ceph keys and bucket credentials",
    "sail-operator/sail-operator": "installs istio, which reads certificates",
    "sealed-secrets/sealed-secrets-controller": "writes the unsealed secrets",
    "vault-config-operator/vault-config-operator-controller-manager": "credentials it writes into openbao",
    "velero/velero": "backs up and restores every resource",
}


def docs(tree: Path):
    for path in sorted(tree.glob("*.yaml")):
        for doc in yaml.load_all(path.read_text(), Loader=yaml.CBaseLoader):
            if isinstance(doc, dict) and doc.get("kind") in ("ClusterRole", "ClusterRoleBinding"):
                yield doc


def reads_secrets(rules) -> bool:
    for rule in rules or []:
        if rule.get("resourceNames"):
            continue
        groups, resources, verbs = (set(rule.get(k) or []) for k in ("apiGroups", "resources", "verbs"))
        if groups & {"", "*"} and resources & {"secrets", "*"} and verbs & READ:
            return True
    return False


def main() -> int:
    roles, bindings = {}, []
    for doc in docs(Path(sys.argv[1])):
        # one name per overlay: keep them all, the widest one counts
        (roles.setdefault(doc["metadata"]["name"], []).append(doc) if doc["kind"] == "ClusterRole" else bindings.append(doc))
    every = [role for same in roles.values() for role in same]

    def rules(name):
        if name not in roles:
            return None
        out = []
        for role in roles[name]:
            out += role.get("rules") or []
            for sel in (role.get("aggregationRule") or {}).get("clusterRoleSelectors") or []:
                want = (sel.get("matchLabels") or {}).items()
                for other in every:
                    if want and want <= (other["metadata"].get("labels") or {}).items():
                        out += other.get("rules") or []
        return out

    found = {}
    for binding in bindings:
        ref = binding["roleRef"]["name"]
        r = rules(ref)
        if not (ref in BUILTIN if r is None else reads_secrets(r)):
            continue
        for s in binding.get("subjects") or []:
            subject = f"{s.get('namespace', '')}/{s['name']}" if s["kind"] == "ServiceAccount" else f"{s['kind']}:{s['name']}"
            found.setdefault(subject, set()).add(ref)

    failed = 0
    for subject, refs in sorted(found.items()):
        if subject in ALLOWED:
            print(f"OK   {subject}: {ALLOWED[subject]}")
        else:
            failed += 1
            print(f"::error::{subject} reads every Secret through {', '.join(sorted(refs))}: restrict it or name it in ALLOWED")
    for subject in sorted(set(ALLOWED) - set(found)):
        failed += 1
        print(f"::error::{subject} no longer reads every Secret: remove it from ALLOWED")
    print(f"\nSummary: {len(found)} subjects with cluster-wide Secret access, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
