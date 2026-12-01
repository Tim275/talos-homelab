#!/usr/bin/env bash
# "<hash> <count>" of what a plan changes; arrays sorted, APIs reorder lists
set -euo pipefail

f=$(mktemp)
trap 'rm -f "$f"' EXIT

tofu show -json "${1:-tfplan}" | jq -S -c '
  def walk(f): . as $in
    | if type == "object" then reduce keys_unsorted[] as $k ({}; . + {($k): ($in[$k] | walk(f))}) | f
      elif type == "array" then map(walk(f)) | f
      else f end;
  [.resource_changes[]?
    | select(.type != "local_file")
    | select(.change.actions != ["read"])
    | select(.change.actions != ["no-op"] or .previous_address != null)
    | {address, previous_address, actions: .change.actions,
       values: ({before: .change.before, after: .change.after} | walk(if type == "array" then sort else . end))}]
  | sort_by(.address)' > "$f"

printf '%s %s\n' "$(sha256sum < "$f" | cut -d' ' -f1)" "$(jq length "$f")"
