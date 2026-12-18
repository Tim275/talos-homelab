# OpenTofu

## Stacks
One root module per state, each runs from its own folder. `modules/` holds the reusable parts, each with tests:
```bash
cd tofu/modules/<module>
tofu init -backend=false
tofu test
```

```
cluster      Proxmox VMs, Talos
crossplane-azure  resource group, Entra ID app and roles for the Crossplane Azure providers
proxmox      hosts, storages, tokens, firewall (first apply as root@pam)
netbird
uptime-kuma
harbor       projects, robots, garbage collection
state        the Azure backend itself
```

```bash
cd tofu/stacks/<stack>
tofu init
tofu plan
```

## Cluster stack
`proxmox.auto.tfvars` stays out of the repo, a local `tofu plan` fails without it. The stack only builds VMs and Talos; everything inside Kubernetes comes from Argo CD.
Rook reads its Ceph access from four secrets in the namespace `rook-ceph`. `stacks/proxmox/scripts/rook-export.sh` creates the Ceph users on Proxmox and writes those secrets into the cluster:
```bash
stacks/proxmox/scripts/rook-export.sh
gh workflow run tofu-root-cd.yml
```
Mon endpoints are static and come with Talos at bootstrap (`stacks/cluster/inline-manifests/rook-external.yaml`).

## Talos upgrade
Renovate raises `version` in `stacks/cluster/talos_image.auto.tfvars`. After the merge, `talos-upgrade` (started by hand, approval in `tofu-apply`) upgrades node by node, workers first, with the installer image of our schematic. Talos cordons and drains each node itself. `apply=false` only shows what would change.
```bash
gh workflow run talos-upgrade.yml -f apply=true
```

## State encryption
The remote state is encrypted with OpenTofu State Encryption (AES-GCM, PBKDF2), one passphrase per stack. Keep the passphrases in the password manager too.
```bash
export TF_ENCRYPTION="$(cat ~/.homelab/tofu-encryption/<stack>.hcl)"
```
CI reads `TF_ENCRYPTION_CLUSTER`, `TF_ENCRYPTION_PROXMOX`, `TF_ENCRYPTION_NETBIRD`, `TF_ENCRYPTION_UPTIME_KUMA`, `TF_ENCRYPTION_HARBOR` and `TF_ENCRYPTION_STATE`.

## CI
`netbird`, `uptime-kuma` and `harbor` are applied after the merge (`tofu-cd`), `cluster` by `tofu-root-cd`, `proxmox` by `tofu-proxmox-cd`. Every apply waits for approval in the GitHub environment `tofu-apply`. `state` is only planned, apply it by hand. `crossplane-azure` creates Entra ID apps and role assignments, which the CI apps may not do: plan and apply it by hand as Global Administrator.

Plan and drift sign in with an Azure app that can only read the state, so they run with `-lock=false`. Apply uses its own app that can only sign in from the environment `tofu-apply` (secret `AZURE_APPLY_CLIENT_ID`).

## Drift
Every day (cron 06:00 UTC, GitHub often starts it hours later) `tofu-drift` plans `netbird`, `state`, `uptime-kuma`, `harbor`, `proxmox` and `cluster`.
```bash
gh workflow run tofu-drift.yml
```

## OpenTofu version
1.13.9, in `mise.toml` and as `TOFU_VERSION` in the workflows. The downloads verify the SHA256 sum.

## State storage
`stacks/state` deletes old state versions after 30 days, locks the storage account against deletion (lock `state`) and allows no access with storage keys. Remove the lock before deleting or replacing it:
```bash
az lock delete --name state --resource-group rg-tofu-state --resource-name tofustatehomelab --resource-type Microsoft.Storage/storageAccounts
```
