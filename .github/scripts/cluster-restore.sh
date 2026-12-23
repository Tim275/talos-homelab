#!/bin/sh
# after cluster-bootstrap, dry run without "apply", BEFORE=<utc> picks older backups
set -eu
d=--dry-run=server
[ "${1:-}" = apply ] && d=
dry() { [ -n "$d" ] && echo "trocken: $*"; }
B=openbaorestores.kubebao.org
E=externalsecrets.external-secrets.io
V=restores.velero.io
T0=$(kubectl get namespace kube-system -o jsonpath='{.metadata.creationTimestamp}')
t0s=$(jq -rn --arg t "$T0" '$t | fromdateiso8601')
s=$(date +%s)
age=$(( s - t0s ))
took() {
  n=$(date +%s)
  echo "$1: $(( n - s )) s, $(( (n - t0s) / 60 )) min seit Neuaufbau" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
  s=$n
}
cut=$(jq -rn --arg t "${BEFORE:-$T0}" '$t | fromdateiso8601 | todate') || { echo "BEFORE im Format 2026-12-01T03:00:00Z"; exit 1; }
cuts=$(jq -rn --arg t "$cut" '$t | fromdateiso8601')
[ "$cuts" -le "$t0s" ] || { echo "BEFORE liegt nach dem Neuaufbau ($T0)"; exit 1; }
echo "Cluster seit $T0; nur Backups vor $cut"
if [ "$age" -gt 43200 ] && [ -z "$d" ]; then
  echo "Cluster ist aelter als 12 h, Restore nur direkt nach einem Neuaufbau"; exit 1
fi

echo "== OpenBao"
kubectl -n openbao wait "$E/openbao-backup-s3" --for=condition=Ready --timeout=900s
s3=https://aoostar.timourhomelab.org:7443/openbao-backups
s3get() {
  printf 'user = "%s:%s"\n' \
    "$(kubectl -n openbao get secret openbao-backup-s3 -o jsonpath='{.data.accessKeyId}' | base64 -d)" \
    "$(kubectl -n openbao get secret openbao-backup-s3 -o jsonpath='{.data.secretAccessKey}' | base64 -d)" \
    | curl -sSf -K - --aws-sigv4 aws:amz:us-east-1:s3 "$s3$1"
}
if kubectl -n openbao get openbaocluster openbao -o json | jq -e '.metadata.annotations["timourhomelab.org/restored-from"]' >/dev/null \
  || kubectl -n openbao get "$B" -o json | jq -e '[.items[] | select(.status.restart.completedAt != null)] | length > 0' >/dev/null; then
  echo "OpenBao ist schon zurueckgespielt"
else
  key=$(s3get "?list-type=2&prefix=clusters/openbao/openbao/" \
    | awk -v RS='<Contents>' 'match($0, /<Key>[^<]*[.]snap<\/Key>/) { k = substr($0, RSTART + 5, RLENGTH - 11)
        match($0, /<LastModified>[^<]*</); print substr($0, RSTART + 14, RLENGTH - 15), k }' \
    | sort | awk -v t="$cut" '$1 < t { k = $2 } END { print k }')
  [ -n "$key" ] || { echo "kein OpenBao-Snapshot vor $cut"; exit 1; }
  dig=$(s3get "/$key" | sha256sum | cut -d' ' -f1)
  name=restore-$(date -u +%Y%m%d%H%M)
  echo "Snapshot $key"
  active() { kubectl -n openbao get endpointslices -l kubernetes.io/service-name=openbao-active -o jsonpath='{.items[0].endpoints[0].targetRef.name}'; }
  old=$(kubectl -n openbao exec "$(active)" -c openbao -- sh -c 'BAO_CACERT=/etc/bao/tls/ca.crt bao status -format=json' | jq -r '.cluster_id // empty')
  [ -n "$old" ] || { echo "Cluster-ID des leeren Tresors nicht lesbar"; exit 1; }
  voters=$(kubectl -n openbao get openbaocluster openbao -o jsonpath='{.spec.replicas}')
  jq -n --arg n "$name" --arg k "$key" --arg dg "sha256:$dig" '{apiVersion: "kubebao.org/v1alpha1", kind: "OpenBaoRestore",
    metadata: {name: $n, namespace: "openbao"},
    spec: {cluster: "openbao", force: true, source: {key: $k, expectedDigest: $dg, target: {provider: "s3",
      endpoint: "https://aoostar.timourhomelab.org:7443", bucket: "openbao-backups", region: "us-east-1",
      s3: {usePathStyle: true}, credentialsSecretRef: {name: "openbao-backup-s3"}}}}}' | kubectl create ${d:+"$d"} -f -
  if ! dry "Rolle openbao-operator auf den neuen Cluster, Resume bestaetigen"; then
    kubectl -n openbao wait "$B/$name" --timeout=1800s \
      --for=jsonpath='{.status.conditions[?(@.type=="RecoveryReleased")].reason}'=AwaitingAcknowledgement
    uid=$(kubectl -n openbao get openbaocluster openbao -o jsonpath='{.metadata.uid}')
    kubectl -n openbao create token openbao-admin --audience openbao --duration 10m \
      | kubectl -n openbao exec -i "$(active)" -c openbao -- sh -c '
        read -r JWT || [ -n "$JWT" ]
        set -e
        export BAO_CACERT=/etc/bao/tls/ca.crt
        BAO_TOKEN=$(bao write -field=token auth/jwt-operator/login role=admin jwt="$JWT")
        export BAO_TOKEN
        trap "bao token revoke -self" EXIT
        bao write auth/jwt-operator/role/openbao-operator role_type=jwt bound_audiences="urn:openbao:controller:'"$uid"'"
        bao status -format=json | grep -q "sealed.: false"
        bao status -format=json | grep cluster_id | grep -qv "'"$old"'"
        [ "$(bao operator raft list-peers -format=json | grep -c "voter.: true")" = "'"$voters"'" ]'
    # standbys only see the restore after a restart
    i=0
    until [ "$(active)" = openbao-0 ]; do
      i=$((i + 1))
      [ "$i" -le 5 ] || { echo "openbao-0 wird nicht aktiv"; exit 1; }
      kubectl -n openbao create token openbao-admin --audience openbao --duration 10m \
        | kubectl -n openbao exec -i "$(active)" -c openbao -- sh -c '
          read -r JWT || [ -n "$JWT" ]
          set -e
          export BAO_CACERT=/etc/bao/tls/ca.crt
          BAO_TOKEN=$(bao write -field=token auth/jwt-operator/login role=admin jwt="$JWT")
          export BAO_TOKEN
          trap "bao token revoke -self" EXIT
          bao operator step-down'
      sleep 20
    done
    kubectl -n openbao annotate "$B" "$name" --overwrite \
      openbao.org/restore-acknowledge="$(kubectl -n openbao get "$B" "$name" -o jsonpath='{.metadata.uid}')/Resume"
    kubectl -n openbao wait "$B/$name" --timeout=1800s \
      --for=jsonpath='{.status.conditions[?(@.type=="RecoveryReleased")].reason}'=Resumed
  fi
fi
for r in $(kubectl -n openbao get "$B" -o json | jq -r '.items[] | select(.status.restart.completedAt != null) | .metadata.name + "=" + .spec.source.key'); do
  dry "${r%%=*} abschliessen, Backup anstossen" && continue
  kubectl -n openbao annotate openbaocluster openbao --overwrite timourhomelab.org/restored-from="${r#*=}"
  kubectl -n openbao delete "$B" "${r%%=*}" --wait=true --timeout=300s
  kubectl -n openbao annotate openbaocluster openbao --overwrite openbao.org/trigger-backup="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
done
dry "alle ExternalSecrets neu lesen" || kubectl get "$E" -A --no-headers | while read -r n e _; do
  kubectl -n "$n" annotate "$E" "$e" force-sync="$(date +%s)" --overwrite >/dev/null
done
took OpenBao

echo "== Velero"
kubectl -n velero wait backupstoragelocations.velero.io/cluster-backups --for=jsonpath='{.status.phase}'=Available --timeout=900s
# alte Namen, bis deren Backups abgelaufen sind
before() {
  kubectl -n velero get backups.velero.io -l "velero.io/schedule-name in ($1)" -o json \
    | jq -r --arg t "$cut" '[.items[] | select(.status.phase == "Completed" and .status.completionTimestamp < $t)]
        | sort_by(.status.completionTimestamp) | last | .metadata.name // empty'
}
restored() { kubectl -n velero get "$V" -o json | jq -e --arg b "$1" '[.items[] | select(.spec.backupName == $b)] | length > 0' >/dev/null; }
restore() {
  echo "Restore aus $1 fuer $2"
  jq -n --arg b "$1" --argjson ns "$2" '{apiVersion: "velero.io/v1", kind: "Restore",
    metadata: {name: ("restore-" + $b), namespace: "velero"},
    spec: {backupName: $b, includedNamespaces: $ns, excludedResources: ["pods"]}}' | kubectl create ${d:+"$d"} -f -
  dry "warten auf restore-$1" || kubectl -n velero wait "$V/restore-$1" --for=jsonpath='{.status.phase}'=Completed --timeout=3600s
}

b=$(before volumes-apps-daily,tier1-stateful-apps)
[ -n "$b" ] || { echo "kein Backup volumes-apps-daily vor $cut"; exit 1; }
if restored "$b"; then echo "$b ist schon zurueckgespielt"; else
  ns=$(for n in forgejo uptime-kuma pgadmin; do
    if [ -n "$(kubectl -n "$n" get pvc -o name 2>/dev/null)" ]; then echo "$n hat schon eine PVC, uebersprungen" >&2; else echo "$n"; fi
  done | jq -Rsc 'split("\n") | map(select(. != ""))')
  [ "$ns" = "[]" ] || restore "$b" "$ns"
fi

b=$(before volumes-grafana-daily,tier1-grafana)
[ -n "$b" ] || { echo "kein Backup volumes-grafana-daily vor $cut"; exit 1; }
if restored "$b"; then echo "$b ist schon zurueckgespielt"; elif dry "grafana sperren, auf 0, PVC loeschen"; then
  restore "$b" '["grafana"]'
else
  trap "kubectl -n argocd patch appproject platform --type merge -p '{\"spec\":{\"syncWindows\":[]}}'" EXIT
  kubectl -n argocd patch appproject platform --type merge -p \
    '{"spec":{"syncWindows":[{"kind":"deny","schedule":"* * * * *","duration":"2h","applications":["grafana","grafana-operator"]}]}}'
  kubectl -n grafana scale deploy grafana-operator grafana-deployment --replicas=0
  kubectl -n grafana wait pod -l app=grafana --for=delete --timeout=300s
  kubectl -n grafana delete pvc grafana-data --ignore-not-found --wait=true
  restore "$b" '["grafana"]'
  kubectl -n argocd patch appproject platform --type merge -p '{"spec":{"syncWindows":[]}}'
  trap - EXIT
fi
took Velero

echo "== Elasticsearch"
P=$(kubectl -n elastic-system get pod -l elasticsearch.k8s.elastic.co/cluster-name=production-cluster -o jsonpath='{.items[0].metadata.name}')
es() {
  printf 'user = "elastic:%s"\n' "$(kubectl -n elastic-system get secret production-cluster-es-elastic-user -o jsonpath='{.data.elastic}' | base64 -d)" \
    | kubectl -n elastic-system exec -i "$P" -c elasticsearch -- curl -sSf -K - \
      --cacert /usr/share/elasticsearch/config/http-certs/ca.crt -H 'Content-Type: application/json' "$@"
}
h=https://production-cluster-es-http.elastic-system.svc:9200
u=$h/_snapshot/ceph-s3-snapshots
cutms=$(( cuts * 1000 ))
i=0
until dry "Snapshot-Repo pruefen" || es "$u" >/dev/null; do
  i=$((i + 1))
  [ "$i" -le 90 ] || { echo "Snapshot-Repo ceph-s3-snapshots fehlt nach 15 min"; exit 1; }
  sleep 10
done
snap=$(es "$u/_all?index_names=false" | jq -r --argjson t "$cutms" '[.snapshots[] | select(.state == "SUCCESS" and .start_time_in_millis < $t)]
  | sort_by(.start_time_in_millis) | last | .snapshot // empty')
[ -n "$snap" ] || { echo "kein ES-Snapshot vor $cut"; exit 1; }
ds=$(es "$u/$snap" | jq -c '[.snapshots[0].data_streams[] | select(startswith("logs-"))]')
live=$(es "$h/_data_stream/logs-*" | jq -r --argjson ds "$ds" '[.data_streams[].name | select(IN($ds[]))] | join(",")')
echo "Snapshot $snap mit $(echo "$ds" | jq length) Datenstroemen; $(echo "$live" | jq -R 'split(",") | map(select(. != "")) | length') vorhandene werden ersetzt, Logs seit dem Neuaufbau bleiben nur in Loki"
if ! dry "Anlegen sperren, Datenstroeme loeschen, ES-Restore $snap"; then
  trap 'es -X PUT "$h/_cluster/settings" -d "{\"persistent\":{\"action.auto_create_index\":null}}" >/dev/null' EXIT
  es -X PUT "$h/_cluster/settings" -d '{"persistent":{"action.auto_create_index":"false"}}' >/dev/null
  [ -z "$live" ] || es -X DELETE "$h/_data_stream/$live" >/dev/null
  es -X POST "$u/$snap/_restore?wait_for_completion=true" \
    -d '{"indices": "logs-*", "include_global_state": false}' | jq -c '.snapshot.shards'
  es -X PUT "$h/_cluster/settings" -d '{"persistent":{"action.auto_create_index":null}}' >/dev/null
  trap - EXIT
fi
took Elasticsearch


echo "== Harbor"
if kubectl -n harbor get secret harbor-robot-drova-pull >/dev/null 2>&1; then echo "Robot-Secret vorhanden"; else
  j=harbor-robot-rotation-$(date +%s)
  kubectl -n harbor wait deploy/harbor-core --for=condition=Available --timeout=900s
  kubectl -n harbor create job "$j" --from=cronjob/harbor-robot-rotation ${d:+"$d"}
  dry "warten auf $j" || kubectl -n harbor wait "job/$j" --for=condition=complete --timeout=600s
fi
took Harbor

echo "== Postgres"
a=$(kubectl -n postgres get clusters.postgresql.cnpg.io postgres -o jsonpath='{.spec.plugins[?(@.isWALArchiver==true)].parameters.serverName}')
echo "::warning::Postgres archiviert nach $a. Vor dem naechsten Neubau in postgres-cluster.yaml Quelle $a, Archiv ${a%r*}r$(( ${a##*r} + 1 ))" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"

rto=${RTO_MIN:-240}
m=$(( ($(date +%s) - t0s) / 60 ))
if [ "$m" -le "$rto" ]; then echo "RTO: Daten $m min nach dem Neuaufbau zurueck, Ziel $rto min"
else echo "::warning::RTO ueberschritten: Daten erst $m min nach dem Neuaufbau zurueck, Ziel $rto min"; fi | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
