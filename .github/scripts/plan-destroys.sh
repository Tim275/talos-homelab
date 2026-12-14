#!/usr/bin/env bash
# addresses a plan deletes or replaces; files are re-created from source
set -euo pipefail

tofu show -json "${1:-tfplan}" | jq -r '
  .resource_changes[]?
  | select(.type != "local_file" and .type != "proxmox_download_file")
  | select(.change.actions | index("delete"))
  | .address'
