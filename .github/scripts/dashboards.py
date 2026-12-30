#!/usr/bin/env python3
"""Rebuild embedded Grafana dashboards from their upstream source.

A dashboard file managed here starts with `# source: <url>`. The script downloads
the JSON, applies the adjustments for this cluster listed in FIXES and writes it
back as spec.json.

Usage: dashboards.py [--check] [file ...]   (default: every managed file)
--check rebuilds in memory and fails if a file differs from the result.
"""
import json
import re
import sys
import urllib.request
from pathlib import Path

ROOT = Path("kubernetes/platform/observability/grafana/base/community-dashboards")
SOURCE = re.compile(r"^# source: (\S+)$", re.M)
KNOWN = {"prometheus", "loki", "tempo", "alertmanager", "elasticsearch", "jaeger", "grafana",
         "-- Grafana --", "-- Mixed --", "-- Dashboard --", "__expr__"}


def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": "dashboards.py"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                return json.load(r)
        except Exception:
            if attempt == 2:
                raise


def panels(d):
    return d.get("panels") or [p for r in d.get("rows", []) for p in r.get("panels", [])]


def each_panel(ps):
    for p in ps:
        yield p
        yield from each_panel(p.get("panels", []))


def drop(pattern):
    def fn(d):
        def keep(p):
            return not re.search(pattern, " ".join(t.get("expr", "") for t in p.get("targets", [])))

        def walk(ps):
            out = []
            for p in ps:
                if "panels" in p:
                    p["panels"] = walk(p["panels"])
                if keep(p):
                    out.append(p)
            return out

        if "panels" in d:
            d["panels"] = walk(d["panels"])
        for r in d.get("rows", []):
            r["panels"] = walk(r.get("panels", []))
        if "rows" in d:
            d["rows"] = [r for r in d["rows"] if r["panels"]]
        return d
    return fn


def drop_rows(pattern):
    def fn(d):
        d["rows"] = [r for r in d.get("rows", []) if not re.search(pattern, r.get("title", "") + json.dumps(r))]
        return d
    return fn


def drop_empty_rows(d):
    ps, out = d["panels"], []
    for i, p in enumerate(ps):
        if p.get("type") == "row" and not p.get("panels"):
            nxt = ps[i + 1] if i + 1 < len(ps) else None
            if p.get("collapsed") or nxt is None or nxt.get("type") == "row":
                continue
        out.append(p)
    d["panels"] = out
    return d


def datasources(prom, logs=None):
    def fix(o):
        if isinstance(o, dict):
            for k, v in o.items():
                if k == "datasource" and isinstance(v, dict):
                    uid = str(v.get("uid", ""))
                    if uid and not uid.startswith("$") and uid not in KNOWN:
                        o[k] = {"type": "loki", "uid": logs} if v.get("type") == "loki" and logs else {"type": "prometheus", "uid": prom}
                else:
                    fix(v)
        elif isinstance(o, list):
            for x in o:
                fix(x)

    def fn(d):
        fix(d)
        return d
    return fn


def exprs(*subs):
    def fn(d):
        for p in each_panel(panels(d)):
            for t in p.get("targets", []):
                for a, b in subs:
                    if t.get("expr"):
                        t["expr"] = re.sub(a, b, t["expr"])
        return d
    return fn


def no_cluster(d):  # one cluster, exporters like trivy or ceph set no cluster label
    def walk(o):
        if isinstance(o, dict):
            return {k: walk(v) for k, v in o.items()}
        if isinstance(o, list):
            return [walk(v) for v in o]
        return re.sub(r"""\bcluster\s*=~?\s*(['"])\$cluster\1\s*,?\s*""", "", o) if isinstance(o, str) else o

    d = walk(d)
    d["templating"]["list"] = [v for v in d["templating"]["list"] if v["name"] != "cluster"]
    assert not re.search(r"\$\{?cluster\b", json.dumps(d)), "cluster variable still used"
    return d


def drop_title(title):
    def fn(d):
        d["panels"] = [p for p in d["panels"] if p.get("title") != title]
        return d
    return fn


def classic_histograms(d):  # no native histograms scraped
    for v in d["templating"]["list"]:
        if v["name"] == "latency_metrics":
            for o in v.get("options", []):
                o["selected"] = o["value"] == "1"
            v["current"] = {"selected": True, "text": "classic", "value": "1"}
    return d


def executed_rate(d):  # tempo exports only the counter
    for p in each_panel(panels(d)):
        if p.get("title") == "Requests Executed":
            expr = 'sum(rate(tempo_querier_worker_request_executed_total{cluster=~"$cluster", job="tempo-mono"}[$__rate_interval]))'
            p["targets"] = [dict(p["targets"][0], expr=expr, legendFormat="requests")]
            p["fieldConfig"]["defaults"]["unit"] = "reqps"
    return d


def kafka_variables(d):  # consumer group series exist only once a group commits
    for v in d["templating"]["list"]:
        if v["name"] in ("job", "instance"):
            v["query"] = v["query"].replace("kafka_consumergroup_current_offset", "kafka_topic_partitions")
    return d


def argocd(d):
    d = datasources("${datasource}")(d)
    for p in each_panel(d["panels"]):
        if p.get("datasource", {}).get("uid") == "grafana":
            p["datasource"] = {"type": "prometheus", "uid": "${datasource}"}
        for t in p.get("targets", []):
            if (t.get("datasource") or {}).get("uid") == "grafana":
                t["datasource"] = {"type": "prometheus", "uid": "${datasource}"}
    d = exprs((r'\n?\s*job="argo-cd-argocd-notifications-controller-metrics",', ""),
              (r'\n?\s*exported_service="(zoho|argocd-drsite)",', ""),
              (r',server="https://10\.233\.0\.1:443"', ""),
              (r"\[\$interval\]", "[$__rate_interval]"))(d)
    for p in [d] + list(each_panel(d["panels"])):
        p["panels"] = [q for q in p.get("panels", []) if q.get("title") != "Notification Deliveries - drsite"]
    for p in each_panel(d["panels"]):
        if p.get("title") == "Notification Deliveries -zoho":
            p["title"], p["gridPos"]["w"] = "Notification Deliveries", 24
        if p.get("title") == "K8s API Activity":
            p["gridPos"]["y"] = 64
        if p.get("title") in ("Applications Unhealthy", "Applications That Failed to Sync[7d]"):
            p.setdefault("fieldConfig", {}).setdefault("defaults", {})["noValue"] = "none"
    return d


def cnpg(d):
    for p in d["panels"]:
        if p["gridPos"]["y"] >= 51:
            p["gridPos"]["y"] += 8
        if p.get("title") == "Cache hit ratio":
            p["gridPos"]["y"] = 51
    return d


def loki(d):
    d = drop(r"promtail|log_messages_total")(d)
    for p in each_panel(d["panels"]):
        p["targets"] = [t for t in p.get("targets", []) if "promtail" not in json.dumps(t)]
    d = exprs((r"kube_pod_container_resource_(limits|requests)_memory_bytes\{", r'kube_pod_container_resource_\1{resource="memory",'),
              (r"kube_pod_container_resource_(limits|requests)_cpu_cores\{", r'kube_pod_container_resource_\1{resource="cpu",'))(d)
    d = exprs((r'\{app="loki"\}', '{service="loki"}'))(d)
    d["title"] = "Loki stack monitoring"
    return d


def otel(d):
    for p in each_panel(d["panels"]):
        if p.get("title") == "Spans Rate" and "otelcol_processor_accepted_spans" in json.dumps(p.get("targets")):
            t0 = p["targets"][0]
            p["title"] = "Items Rate"
            p["targets"] = [
                dict(t0, expr='sum(rate(otelcol_processor_incoming_items{processor=~"$processor"}[$__rate_interval])) by (processor)', legendFormat="{{processor}} in", refId="A"),
                dict(t0, expr='sum(rate(otelcol_processor_outgoing_items{processor=~"$processor"}[$__rate_interval])) by (processor)', legendFormat="{{processor}} out", refId="B"),
            ]
        if p.get("title") == "Failed Request Rate":
            for t in p["targets"]:
                t["expr"] = 'sum(rate({__name__=~"otelcol_exporter_send_failed_(spans|metric_points|log_records)"}[$__rate_interval]))'
    return d


CILIUM = drop(r'family="ipv6"|_ec2_|ipam_interface')
TEMPO_MONO = exprs((r'job=~?"\(?\$namespace\)?/[^"]*"', 'job="tempo-mono"'), (r'job=~"\.\*/distributor"', 'job="tempo-mono"'))  # one process, one job
LIVE_STORE = exprs((r'container="live-store"', 'job="tempo-mono"'), (r'pod=~"live-store-zone[^"]*"', 'job="tempo-mono"'))
FIXES = {
    "data/cnpg-postgres": [cnpg],
    "data/kafka-exporter": [kafka_variables],
    "gitops/argocd-overview": [argocd],
    "network/cilium-agent": [CILIUM, drop(r'scope="(Pod|Service|Endpoint|Namespace)"|kvstore|bpf_syscall|services_events'), drop_title("kvstore")],
    "network/cilium-operator": [CILIUM],
    "network/hubble": [CILIUM, drop(r"by \(pod, (source|destination)\)|by \(query, qtypes\)")],  # labels not exported
    "network/envoy-gateway-global": [datasources("$datasource")],
    "observability/loki-stack": [loki],
    "observability/otel-collector": [otel],
    "observability/prometheus": [no_cluster],
    "observability/tempo-operational": [drop(r"cortex-gw|tempo_vulture|promtail_custom|gauge_memberlist|tempo_memcache_|tempo_memberlist_"), drop_empty_rows,
                                        datasources("$ds", "$logsds"), TEMPO_MONO, LIVE_STORE, no_cluster, classic_histograms],
    "observability/tempo-reads": [drop_rows(r"^Gateway|cortex-gw"), drop(r"tempo_ingest_|external_endpoint|tempo_memcache_"), executed_rate, TEMPO_MONO, LIVE_STORE],
    "observability/tempo-writes": [drop_rows(r"^Gateway|^Kafka|cortex-gw"), drop(r"envoy_cluster_"), TEMPO_MONO],
    "security/trivy-operator": [drop(r"trivy_vulnerability_id|configaudit|rbacassessment|exposedsecret|infraassessment|trivy_cluster"), drop_empty_rows, no_cluster],
    "storage/ceph-osd": [drop(r"ceph_disk_occupation"), drop_empty_rows, no_cluster],  # ceph reports dm devices, node-exporter the disks
    "storage/ceph-osds-overview": [no_cluster],
    "storage/ceph-pool-overview": [no_cluster],
}


def build(path):
    text = path.read_text()
    url = SOURCE.search(text).group(1)
    d = fetch(url)
    for fn in FIXES.get(str(path.relative_to(ROOT)).removesuffix(".yaml"), []):
        d = fn(d)
    d["uid"] = re.search(r"^  uid: (\S+)$", text, re.M).group(1)
    d.pop("id", None)
    head = text[: text.index("\n  json: |") + 1]
    return head + "  json: |\n" + "".join("    " + line + "\n" for line in json.dumps(d, indent=2, ensure_ascii=False).splitlines())


def main(args):
    check = "--check" in args
    files = [Path(a) for a in args if a != "--check"] or sorted(ROOT.rglob("*.yaml"))
    files = [f for f in files if SOURCE.search(f.read_text())]
    stale = []
    for f in files:
        new = build(f)
        if check:
            if new != f.read_text():
                stale.append(f)
        else:
            f.write_text(new)
            print(f"rebuilt {f}")
    if stale:
        print("out of date, run .github/scripts/dashboards.py:", *stale, sep="\n  ")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
