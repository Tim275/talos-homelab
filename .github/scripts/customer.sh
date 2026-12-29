#!/usr/bin/env bash
set -euo pipefail
shopt -s inherit_errexit
export LC_ALL=C
: "${ACTION:?}" "${CUSTOMER:?}"

CUSTOMER=$(printf '%s' "$CUSTOMER" | tr '[:upper:]' '[:lower:]')
customer_number='^[a-z]{1,5}[0-9]{2,12}$'
[[ $CUSTOMER =~ $customer_number ]] || { echo "customer number invalid: $CUSTOMER"; exit 1; }
ADDRESS=$(printf '%s' "${ADDRESS:-}" | tr '[:upper:]' '[:lower:]')
if [ "$ACTION" = create ]; then
  [[ $ADDRESS =~ ^[a-z0-9]([a-z0-9-]{0,38}[a-z0-9])?$ ]] || { echo "address invalid or missing: $ADDRESS"; exit 1; }
  ! [[ $ADDRESS =~ $customer_number ]] || { echo "address must be a name, not a customer number"; exit 1; }
fi
SERVICES=$(printf '%s' "${SERVICES:-}" | tr '[:upper:],' '[:lower:] ' | xargs -n1 | sort -u)
digest=$(sed -n 's|.*/platform-api:[^@]*@\(sha256:[0-9a-f]*\).*|\1|p' kubernetes/platform/automation/crossplane/overlays/prod/configuration.yaml)
repo=tim275/platform-api
token=$(curl -fsS "https://ghcr.io/token?scope=repository:$repo:pull" | yq '.token')
layer=$(curl -fsS -H "Authorization: Bearer $token" -H 'Accept: application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.v2+json' "https://ghcr.io/v2/$repo/manifests/${digest:?package digest not found}" | yq '.layers[] | select(.annotations."io.crossplane.xpkg" == "base") | .digest')
allowed=$(curl -fsSL -H "Authorization: Bearer $token" "https://ghcr.io/v2/$repo/blobs/$layer" | tar -xzO package.yaml | yq 'select(.spec.names.kind == "Customer") | .spec.versions[0].schema.openAPIV3Schema.properties.spec.properties.services.items.enum[]')
hint="allowed: $(printf '%s' "$allowed" | tr '\n' ' ')"

environments='staging prod'
file=$CUSTOMER.yaml
orders() { echo "kubernetes/customers/$1"; }

state() {
  f=$(orders "$1")/$file
  [ -e "$f" ] || { echo absent; return; }
  suspended=$(yq '.spec.suspended // false' "$f")
  if [ "$suspended" = true ]; then echo suspended; else echo active; fi
}

known=
for e in $environments; do
  now=$(state "$e")
  [ "$now" = absent ] || known=true
done
open=$(gh pr list --limit 500 --json headRefName --jq '.[].headRefName | select(startswith("customer/"))')

case $ACTION in
  create)
    target=active
    [ -n "$SERVICES" ] || { echo "no services given, $hint"; exit 1; }
    for s in $SERVICES; do
      echo "$allowed" | grep -qx "$s" || { echo "unknown service: $s, $hint"; exit 1; }
    done
    wanted="$ADDRESS $(printf '%s' "$SERVICES" | tr '\n' ' ')"
    for e in $environments; do
      now=$(state "$e")
      case $now in
        active) [ "$(yq '.spec.address + " " + (.spec.services | sort | join(" "))' "$(orders "$e")/$file")" = "$wanted" ] || { echo "$CUSTOMER already exists in $e with another order"; exit 1; } ;;
        suspended) echo "$CUSTOMER is cancelled in $e, use resume"; exit 1 ;;
      esac
      for f in "$(orders "$e")"/*.yaml; do
        [ -e "$f" ] && [ "$f" != "$(orders "$e")/$file" ] || continue
        a=$(yq '.spec.address // ""' "$f")
        [ "$a" != "$ADDRESS" ] || { echo "address $ADDRESS is taken in $e"; exit 1; }
      done
    done
    for b in $(echo "$open" | grep '^customer/create-' | grep -v "^customer/create-$CUSTOMER-" || true); do
      git fetch -q --depth 1 origin "$b"
      files=$(git ls-tree -r --name-only FETCH_HEAD kubernetes/customers)
      for f in $files; do
        case $f in *"/$file") continue ;; *.yaml) ;; *) continue ;; esac
        a=$(git show "FETCH_HEAD:$f" | yq '.spec.address // ""')
        [ "$a" != "$ADDRESS" ] || { echo "address $ADDRESS is already ordered in $b"; exit 1; }
      done
    done
    ;;
  cancel) target=suspended ;;
  resume) target=active ;;
  delete) target=absent ;;
  *) echo "unknown action: $ACTION"; exit 1 ;;
esac
[ "$ACTION" = create ] || [ -n "$known" ] || { echo "$CUSTOMER does not exist"; exit 1; }

apply_change() {
  f=$(orders "$1")/$file
  case $ACTION in
    create)
      printf 'apiVersion: customers.tim275.github.io/v1alpha1\nkind: Customer\nmetadata:\n  name: %s\nspec:\n  address: "%s"\n' "$CUSTOMER" "$ADDRESS" > "$f"
      S=$SERVICES yq -i '.spec.services = (strenv(S) | split("\n"))' "$f"
      ;;
    cancel)
      D=$(date -u +%Y-%m-%d) yq -i '.spec.suspended = true | .metadata.annotations."customers.tim275.github.io/suspended-at" = strenv(D)' "$f"
      ;;
    resume)
      yq -i 'del(.spec.suspended) | del(.metadata.annotations."customers.tim275.github.io/suspended-at") | del(.metadata.annotations | select(length == 0))' "$f"
      ;;
    delete) rm "$f" ;;
  esac
}

start=$(git rev-parse HEAD)
for e in $environments; do
  # the newest order replaces every open one of this customer
  for b in $(echo "$open" | grep -E "^customer/[a-z]+-$CUSTOMER-[0-9]+-$e$" || true); do
    gh pr close "$b" --delete-branch --comment "Replaced by $ACTION."
  done
  now=$(state "$e")
  if [ "$now" = "$target" ] || { [ "$now" = absent ] && [ "$ACTION" != create ]; }; then
    echo "$e: $CUSTOMER is already $now, no pull request needed"
    continue
  fi
  branch=customer/$ACTION-$CUSTOMER-${GITHUB_RUN_ID:-0}${GITHUB_RUN_ATTEMPT:-1}-$e
  git switch -q -c "$branch" "$start"
  apply_change "$e"
  git add "$(orders "$e")"
  git -c user.name="$GIT_NAME" -c user.email="$GIT_EMAIL" commit -qm "$ACTION $CUSTOMER $e"
  git push -q origin "HEAD:refs/heads/$branch"
  sync='Then sync customers in Argo CD.'
  [ "$ACTION" != delete ] || sync='Then sync customers in Argo CD with Prune.'
  if [ "$e" = staging ]; then
    url=$(gh pr create --base main --head "$branch" --title "$ACTION $CUSTOMER ($e)" --body "Merges itself once the checks pass.")
    gh pr merge --auto --rebase "$url"
  elif [ "${AUTOMERGE:-}" = true ]; then
    url=$(gh pr create --base main --head "$branch" --title "$ACTION $CUSTOMER ($e)" --body "Retention of 30 days is over, merges itself once the checks pass. $sync")
    gh pr merge --auto --rebase "$url"
  else
    gh pr create --base main --head "$branch" --title "$ACTION $CUSTOMER ($e)" --body "Merge by hand once staging runs. $sync"
  fi
done
