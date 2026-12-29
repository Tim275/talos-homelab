# Kunden

Bestellungen liegen in `kubernetes/customers/<env>/`, eine Datei je Kunde ohne gemeinsame Liste (so kommen sich zwei Bestellungen nicht in die Quere), die APIs kommen als Paket aus [platform-api](https://github.com/Tim275/platform-api), im Cluster als Configuration `crossplane-apis`.

```bash
kubectl get configuration,configurationrevision,functions
kubectl get customers,customernamespaces,n8ninstances,postgresdatabases
```

## Lebenszyklus

```
 create ──► aktiv ──cancel──► gekündigt ──30 Tage / delete──► gelöscht
              ▲                  │
              └──────resume──────┘
```

GitHub → Actions → `customer` → Run workflow: Aktion, Kundennummer (`k100`), Dienste (`n8n`), Adresse (nur bei `create`) und E-Mail (bei `create`, `invite` und `remove-user`).

- `create`: Bestellung, App, Login, Einladung.
- `invite`: noch eine Person oder dieselbe Mail noch einmal, siehe [Einladung](#einladung).
- `remove-user`: nimmt eine Person heraus, etwa bei falscher Adresse oder wenn jemand die Firma verlässt.
- `cancel`: `spec.suspended: true` und `suspended-at` in der Bestellung. App, Routen, Client, DNS und Check verschwinden, Namespace, Datenbank, Schlüssel und Gruppe bleiben, Nutzer werden gesperrt.
- `resume`: macht `cancel` rückgängig, Nutzer werden entsperrt, die Daten sind wieder da.
- `delete`: wartet auf deine Freigabe (GitHub-Environment `customer-delete`, „Review deployments“ im Lauf), öffnet dann die PRs und sperrt die Nutzer. Nach Merge und Sync mit „Prune“ verschwinden Datenbank, Rolle, Schlüssel in OpenBao, Gruppe und DNS-Eintrag, die Nutzer in den nächsten ein bis zwei Läufen von `customer-purge`. Lehnst du den prod-PR ab, entsperrt `resume` die Nutzer wieder, staging holst du mit `create` und denselben Angaben zurück.
- `customer-purge` läuft täglich (Cron 04:30 UTC, GitHub startet ihn oft Stunden später) und löscht Kunden, die seit 30 Tagen gekündigt sind. Kurz vor dem Löschen prüft er das noch einmal. Konten ohne Kundengruppe sperrt er in einer Nacht und löscht sie in der nächsten. Seine PRs mergen sich selbst, sobald die Checks durch sind.
- Jede Aktion lässt sich wiederholen: Was schon stimmt, wird übersprungen (auch ein Nutzer, der sich schon angemeldet hat), ein offener PR desselben Kunden wird durch den neuen ersetzt. `cancel` und `delete` ziehen auch eine Bestellung zurück, die noch nicht gemergt ist. Nach dem Merge der Löschung meldet `delete` nur noch `does not exist`.
- Aktionen für denselben Kunden laufen nacheinander, verschiedene Kunden gleichzeitig. Wartet schon eine Aktion, ersetzt die nächste sie, der ersetzte Lauf steht dann auf `cancelled`: bei Bedarf neu starten.
- Je Umgebung ein PR, geöffnet von der GitHub-App `crossplane-automatic`. staging merged sich selbst, prod von Hand. Danach die App `customers` in Argo CD syncen, nach `delete` und nach `customer-purge` mit „Prune“, sonst bleiben App und Datenbank stehen.
- Das Repo ist öffentlich. In eine Bestellung gehören nur Kundennummer, Host-Name und Dienste, keine echte E-Mail-Adresse und kein Klarname. Für echte Kunden die Bestellungen vorher in ein privates Repo legen, im öffentlichen Verlauf bleibt sonst alles sichtbar.

## Einladung

Mit einer E-Mail-Adresse legt der Job `access` (läuft auf dem Runner im Cluster) im Realm `customers` den Nutzer an, steckt ihn in die Gruppe `<kunde>` (sie kommt mit der Bestellung) und lässt Keycloak die Mail zum Einrichten von Passwort und TOTP schicken. Der Link gilt 72 Stunden.

- Der Job wartet bis zu 30 Minuten, bis `https://<adresse>-<dienst>.<domain>/healthz` antwortet. Ist prod bis dahin nicht gemergt und gesynct, den Workflow mit `invite` erneut starten. `invite` braucht nur Kundennummer und E-Mail, Adresse und Dienste liest es aus der Bestellung.
- `invite` für jemanden, der noch nie angemeldet war: neues Konto, neue Mail, der alte Link gilt nicht mehr. Hat die Person schon ein Konto bei einem anderen Kunden, kommt nur die Gruppe dazu, ohne Mail. Ist sie schon Nutzer dieses Kunden, gelten altes Passwort, Einmalcode und Sitzungen sofort nicht mehr, und sie bekommt eine Mail zum Neueinrichten (Handy verloren).
- Wer nach 72 Stunden kein Passwort gesetzt hat, wird vom nächsten Lauf von `customer-purge` gelöscht. Sonst könnte der Besitzer einer falsch getippten Adresse noch später über „Passwort vergessen“ hinein.
- `cancel` sperrt die Nutzer und meldet sie ab, `resume` entsperrt sie, `delete` sperrt sie bis zum Löschen, `remove-user` löscht sofort. Gehört ein Nutzer noch zu einem anderen aktiven Kunden, lassen `cancel` und `delete` sein Konto in Ruhe, `remove-user` nimmt ihm nur die Gruppe.
- „Passwort vergessen“ verlangt den alten Einmalcode, bei der Anmeldung danach einen zweiten (jeder Code gilt einmal, also bis zu 30 Sekunden warten). Handy weg: `invite`. Nach 30 Fehlversuchen sperrt Keycloak bis zu 15 Minuten, ein neues Passwort hebt das nicht auf.
- Ein offenes Browserfenster kann bis zu 5 Minuten weiterlaufen (`accessTokenLifespan`).
- Kommt die Mail nicht an, steht der Grund bei Resend unter „Emails“ (`bounced`, `suppressed`). Falsche Adresse: `remove-user`, dann `invite` mit der richtigen.
- Die Adresse steht nur in der Workflow-Eingabe und in Keycloak, nicht im Repo.

```bash
kubectl -n keycloak logs job/keycloak-config-cli-customers   # gibt es nur 10 min nach einem Sync der App keycloak
kubectl -n keycloak get secret keycloak-customer-invite-client-secret
```

- `login as customer-invite failed` → Realm oder Client fehlt, Job `keycloak-config-cli-customers` prüfen.
- `client secret of customer-invite not readable` → RoleBinding `customer-invite-secret-reader` im Namespace `keycloak` nennt nicht das ServiceAccount der Runner.
- Mail kommt nicht an → Keycloak-Log nach `EmailException` durchsuchen, Zugang in `kv/platform/keycloak/keycloak-smtp`.

Schlüssel liegen unter `kv/customers/<namespace>/`, zum Beispiel `kv/customers/n8n-k100/postgres` und `kv/customers/n8n-k100/encryption-key`. Kunden-Namespaces lesen und schreiben nur über den Store `openbao-customers`, und zwar nur ihren eigenen Ordner: ESO meldet sich mit dem ServiceAccount `eso` des Namespaces an, Rolle `eso-customer-namespace`. Den Plattform-Store `openbao` können sie nicht benutzen.

## CustomerAppDown

Der Blackbox-Check `https://<adresse>-<dienst>.<domain>/healthz` eines zahlenden Kunden schlägt seit 5 Minuten fehl. Geprüft wird aus dem Cluster über das Gateway (CoreDNS leitet Kunden-Hosts intern dorthin), nicht über Cloudflare. Test-Kunden (`zz…`) lösen keinen Alarm aus.

```bash
kubectl -n n8n-<kunde> get pods,httproute,securitypolicy
kubectl describe n8ninstance <kunde>
curl -s -o /dev/null -w "%{http_code}\n" https://<adresse>-n8n.timourhomelab.org/healthz
```

- Pod nicht bereit → Logs und Datenbank wie unter „Customer bleibt nicht Ready“.
- Pod bereit, Check rot → Route nicht `Accepted` oder Gateway-Problem, [HomelabPublicServiceDown](network.md#homelabpublicservicedown).
- Intern grün, Kunde meldet Ausfall → Tunnel oder Cloudflare, [CloudflaredNoEdgeConnections](network.md#cloudflarednoedgeconnections).

## Kunde kommt nicht an seine App

Weg: Cloudflare → Tunnel → Gateway → Login auf `login.<domain>` (Realm `customers`) → App. `/webhook/` und `/form/` gehen ohne Login.

```bash
kubectl -n n8n-<kunde> get securitypolicy,httproute,dnsendpoint,client.openidclient.keycloak.m.crossplane.io
kubectl -n crossplane-system get group.group.keycloak.m.crossplane.io <kunde>
dig +short <adresse>-n8n.<domain>
```

- Name löst nicht auf → DNSEndpoint fehlt oder external-dns schreibt nicht: `kubectl -n external-dns logs deploy/external-dns | grep <adresse>`.
- 403 nach dem Login → Nutzer ist nicht in der Gruppe `<kunde>`, Workflow mit `invite` erneut starten.
- Login-Seite meldet „Invalid redirect uri“ → Client `n8n-<kunde>` nicht `Synced`, `kubectl describe` am Client, Zugang des Providers in `crossplane-system/keycloak-provider-credentials`.

## Customer bleibt nicht Ready

```bash
kubectl describe customer <kunde>
kubectl describe n8ninstance <kunde>
kubectl describe postgresdatabase n8n-<kunde>
kubectl -n crossplane-system logs deploy/crossplane --tail 100 | grep -i <kunde>
```

- `cannot render`/`fatal` → Vorlage kaputt, letzte Paketversion in `overlays/<env>/configuration.yaml` zurücknehmen.
- `forbidden` → ClusterRole in `kubernetes/platform/automation/crossplane/base/rbac-*.yaml` fehlt das Kind.
- Datenbank `applied` bleibt aus → `kubectl -n postgres describe database n8n-<kunde>`, [CnpgPrimaryDown](data.md#cnpgprimarydown).
- n8n startet nicht → `kubectl -n n8n-<kunde> logs deploy/n8n`, Secret `n8n-<kunde>-postgres` vorhanden?
- Pod wird nicht angelegt → `kubectl -n n8n-<kunde> get events`: `exceeded quota` (Quota im `CustomerNamespace` anheben) oder `violates PodSecurity` (Pod erfüllt `restricted` nicht).
- Verbindung bricht ab → Default-deny im Namespace: `kubectl -n n8n-<kunde> get ciliumnetworkpolicy default-deny -o yaml`, Drops mit `hubble observe --namespace n8n-<kunde> --verdict DROPPED`.

## Paket nicht Healthy

```bash
kubectl describe configuration crossplane-apis
kubectl describe configurationrevision
```

- Pull-Fehler → `ghcr.io/tim275/platform-api` erreichbar und öffentlich?
- `cannot initialize dependency graph … node … already exists` → zwei Functions oder Provider mit derselben Quelle. Der Resolver legt ein Duplikat `crossplane-contrib-<paket>` an, wenn die Configuration Abhängigkeiten selbst auflöst (crossplane#7880). Prüfen: `kubectl get configuration crossplane-apis -o jsonpath='{.spec.skipDependencyResolution}'` muss `true` sein (#450). Dann die Duplikate löschen (`kubectl get functions,providers`, alles mit Präfix `crossplane-contrib-` und ohne Argo-Tracking), nach etwa 2 min sind alle Pakete Healthy.
- Function-Versionen in `overlays/<env>/functions.yaml` müssen die Mindestversionen in `crossplane.yaml` von platform-api erfüllen; geprüft wird das wegen `skipDependencyResolution` nur noch per `crossplane render` in der CI.

## Löschen hängt

```bash
kubectl get ns n8n-<kunde> -o jsonpath='{.status.conditions[*].message}'
kubectl -n postgres get database,databaserole | grep <kunde>
```

- PushSecret hängt → Store darf den Schlüssel nicht löschen, Policy `eso-customer-namespace` bzw. `eso-customers` (Namespace `postgres`) prüfen.
- `permission denied` im Kunden-Namespace → Schlüssel liegt nicht unter `customers/<eigener Namespace>/`, oder der ServiceAccount `eso` fehlt.
- Datenbank bleibt → `kubectl -n postgres describe database n8n-<kunde>`, offene Verbindungen beenden.
