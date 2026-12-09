# Secrets

Alle Schlüssel liegen im KV-Speicher `kv` (v2) in OpenBao, sortiert nach Nutzergruppe. Jede Gruppe hat einen eigenen ClusterSecretStore mit eigener OpenBao-Rolle, die nur ihren Ordner sieht.

```
kv/platform/<komponente>/<schlüssel>   Store openbao             Rolle eso-platform-namespace
kv/tenants/drova/<schlüssel>           Store openbao-tenants     Rolle eso-tenants
kv/customers/<namespace>/<schlüssel>   Store openbao-customers   Rolle eso-customer-namespace
```

- Der Ordner heißt wie die Komponente im Repo, die den Schlüssel braucht (`platform/harbor/…`, `platform/kube-prometheus-stack/…`), nicht wie ihr Namespace. Keine Umgebung im Pfad, jede Umgebung hat ihr eigenes OpenBao.
- Was ein Tenant liest, liegt unter `tenants/`, auch wenn die Plattform es schreibt (Datenbank-Passwort, Keycloak-Client, Harbor-Pull).
- Unter `platform/` hat jeder Plattform-Namespace eine eigene Identität: ESO meldet sich mit dem ServiceAccount `eso` des Namespaces an, die Policy `eso-ns-<namespace>` nennt nur dessen Pfade. Ein neuer Namespace braucht den ServiceAccount `eso` und einen Eintrag in `openbao-config/base/platform-namespaces.yaml`.
- Unter `customers/` sieht jeder Kunden-Namespace nur seinen eigenen Ordner. ESO meldet sich dort mit dem ServiceAccount `eso` des Namespaces an, die Policy setzt den Namespace aus dem Token in den Pfad ein. Nur `postgres`, das die Datenbank-Passwörter aller Kunden schreibt, nutzt `openbao-customers-platform` mit Zugriff auf ganz `customers/`.
- `openbao-tenants` ist nur für drova, drova-staging und die Plattform-Namespaces freigegeben, die für drova schreiben oder lesen (postgres, grafana, keycloak, harbor, kyverno). `openbao` ist für drova- und Kunden-Namespaces gesperrt.
- Werte, die kein Generator erzeugt (API-Tokens, Webhooks), trägt ein Mensch einmal in OpenBao ein, mit dem Wert direkt aus der Konsole des Anbieters. Danach kommen sie mit jedem Restore aus dem Snapshot zurück.

## Zugriff

- Oberfläche: `https://openbao.timourhomelab.org` (nur über VPN), Method **OIDC**, Rolle `admin`. Zugelassen ist die Keycloak-Gruppe `cluster-admins`, das Token gilt eine Stunde. Mit der Method LDAP scheitert jeder Login mit `permission denied`, eingerichtet ist nur OIDC.
- Direkt am Dienst, am Gateway vorbei: `kubectl -n openbao port-forward svc/openbao-active 18200:8200`, dann `BAO_ADDR=https://127.0.0.1:18200 BAO_SKIP_VERIFY=true bao status`.
- OpenBao entsiegelt sich selbst. Seal `static` mit dem Schlüssel aus dem Secret `openbao-seal-key`, kein Cloud-KMS. Das Secret legt `.github/scripts/bootstrap-secrets.sh` beim Neuaufbau an, der Schlüssel liegt im Passwort-Manager, ebenso der Recovery-Key (1 von 1).
- Ein Eintrag endgültig löschen: Oberfläche, Secret öffnen, Delete, **Destroy all versions**. „Delete this version“ lässt sich rückgängig machen, „Destroy this version“ lässt einen leeren Eintrag stehen.
- `PUT`, `PATCH` und `DELETE` lässt die WAF am Gateway nur für Hosts mit Ausnahme in `coraza-waf.yaml` durch, für OpenBao gilt die Regel 1100025. Ein leeres 403 kommt von der WAF, `{"errors":["permission denied"]}` von OpenBao, siehe [403 ohne Inhalt](network.md#403-ohne-inhalt).

## Neuer Schlüssel

1. Pfad nach der Regel oben wählen.
2. Zufallswerte per PushSecret mit ClusterGenerator `password` und `updatePolicy: IfNotExists`. Feste Werte in der Oberfläche unter `kv/platform/<komponente>/<secret>` eintragen, oder per CLI über die Eingabe: `bao kv put -mount=kv platform/<komponente>/<secret> <feld>=-`.
3. ExternalSecret mit dem Store der Gruppe.

## ExternalSecret oder PushSecret nicht synchron

```bash
kubectl get externalsecret,pushsecret -A | grep -v -E "SecretSynced|Synced"
kubectl -n <ns> describe externalsecret <name>
kubectl -n external-secrets logs deploy/external-secrets --since=10m | grep <name>
```

- `permission denied` → Pfad liegt außerhalb des Ordners der Rolle, falscher Store.
- `could not get secret data from provider` ohne weitere Meldung → Namespace ist für den Store nicht freigegeben (`conditions` am ClusterSecretStore) oder der Schlüssel fehlt.
- Store selbst prüfen: `kubectl get clustersecretstore` muss `Valid` zeigen.

## Neuaufbau

1. Workflow `tofu-root-cd` von Hand starten, Plan lesen, Umgebung `tofu-apply` freigeben.
2. Am eigenen Rechner mit der kubeconfig des neuen Clusters: Seal-Key aus dem Passwort-Manager nach `OPENBAO_SEAL_KEY`, dann `tofu/stacks/proxmox/scripts/rook-export.sh`. Der Task holt die Ceph-Zugänge aus Proxmox und legt Seal-Key und Ceph-Secrets im Cluster an.
3. Workflow `cluster-bootstrap` mit `apply` starten und freigeben: CRDs, Argo CD, root. Ohne `apply` ist es ein Trockenlauf. Fehlt der Seal-Key, bricht er ab.
4. `OpenBaoRestore` anlegen: feste Werte und generierte Passwörter kommen aus dem Snapshot zurück.

Beide Workflows laufen auf dem Runner `bootstrap` (Container 1061 auf msa2) und lesen ihre Zugänge aus den GitHub-Secrets.
