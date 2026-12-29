#!/usr/bin/env bash
set -euo pipefail
shopt -s inherit_errexit
export LC_ALL=C
: "${ACTION:?}"

die() { echo "$1" >&2; exit 1; }
CUSTOMER=$(printf '%s' "${CUSTOMER:-}" | tr '[:upper:]' '[:lower:]')
customer_number='^[a-z]{1,5}[0-9]{2,12}$'
[ "$ACTION" = due ] || [[ $CUSTOMER =~ $customer_number ]] || die "customer number invalid: $CUSTOMER"
ADDRESS=$(printf '%s' "${ADDRESS:-}" | tr '[:upper:]' '[:lower:]')
if [ "$ACTION" = create ]; then
  [[ $ADDRESS =~ ^[a-z0-9]([a-z0-9-]{0,38}[a-z0-9])?$ ]] || die "address invalid or missing: $ADDRESS"
  ! [[ $ADDRESS =~ $customer_number ]] || die "address must be a name, not a customer number"
fi
SERVICES=$(printf '%s' "${SERVICES:-}" | tr '[:upper:],' '[:lower:] ' | xargs -n1 | sort -u)
environments='staging prod'
file=$CUSTOMER.yaml
orders() { echo "kubernetes/customers/$1"; }

state() {
  f=$(orders "$1")/$file
  [ -e "$f" ] || { echo absent; return; }
  suspended=$(yq '.spec.suspended // false' "$f")
  if [ "$suspended" = true ]; then echo suspended; else echo active; fi
}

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
# every order of the customer was cancelled 30 days ago and none is being resumed
due() {
  found=
  for e in $environments; do
    f=$(orders "$e")/$1.yaml
    [ -e "$f" ] || continue
    found=true
    at=$(yq '.metadata.annotations."customers.tim275.github.io/suspended-at" // ""' "$f")
    [ "$(yq '.spec.suspended // false' "$f")" = true ] && [ -n "$at" ] && [ ! "$at" \> "$cutoff" ] || return 1
  done
  [ -n "$found" ] && ! grep -q "^customer/resume-$1-" <<< "$open"
}
same_order() {
  [ "$(yq '.spec.address + " " + (.spec.services | sort | join(" "))' "$(orders "$1")/$file")" = "$wanted" ]
}
main_now() {
  git fetch -q --depth 1 origin main
  git reset -q --hard FETCH_HEAD
}

# forks can use any branch name
open=$(gh pr list --limit 500 --json headRefName,isCrossRepository --jq '.[] | select(.isCrossRepository | not) | .headRefName | select(startswith("customer/"))')
cutoff=$(date -u -d "30 days ago" +%Y-%m-%d)

if [ "$ACTION" = due ]; then
  main_now
  names=$(find kubernetes/customers -name '*.yaml' -exec basename {} .yaml \; | sort -u)
  for c in $names; do if due "$c"; then echo "$c"; fi; done
  exit 0
fi

if [ "$ACTION" = create ]; then
  [ -n "$SERVICES" ] || die "no services given"
  digest=$(sed -n 's|.*/platform-api:[^@]*@\(sha256:[0-9a-f]*\).*|\1|p' kubernetes/platform/automation/crossplane/overlays/prod/configuration.yaml)
  repo=tim275/platform-api
  token=$(curl -fsS "https://ghcr.io/token?scope=repository:$repo:pull" | yq '.token')
  layer=$(curl -fsS -H "Authorization: Bearer $token" -H 'Accept: application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.v2+json' "https://ghcr.io/v2/$repo/manifests/${digest:?package digest not found}" | yq '.layers[] | select(.annotations."io.crossplane.xpkg" == "base") | .digest')
  allowed=$(curl -fsSL -H "Authorization: Bearer $token" "https://ghcr.io/v2/$repo/blobs/$layer" | tar -xzO package.yaml | yq 'select(.spec.names.kind == "Customer") | .spec.versions[0].schema.openAPIV3Schema.properties.spec.properties.services.items.enum[]')
  hint="allowed: $(printf '%s' "$allowed" | tr '\n' ' ')"
  for s in $SERVICES; do
    grep -qx "$s" <<< "$allowed" || die "unknown service: $s, $hint"
  done
  # branches before main, so an order merged in between is still seen
  for b in $(grep '^customer/create-' <<< "$open" | grep -v "^customer/create-$CUSTOMER-" || true); do
    if ! git fetch -q --depth 1 origin "$b"; then
      rc=0
      git ls-remote --exit-code origin "refs/heads/$b" > /dev/null || rc=$?
      [ "$rc" = 2 ] || die "branch $b not readable"
      continue
    fi
    c=${b#customer/create-}
    a=$(git show "FETCH_HEAD:$(orders "${b##*-}")/${c%%-*}.yaml" | yq '.spec.address // ""')
    [ "$a" != "$ADDRESS" ] || die "address $ADDRESS is already ordered in $b"
  done
fi

main_now
known=
for e in $environments; do
  now=$(state "$e")
  [ "$now" = absent ] || known=true
done

case $ACTION in
  create)
    target=active
    wanted="$ADDRESS $(printf '%s' "$SERVICES" | tr '\n' ' ')"
    for e in $environments; do
      now=$(state "$e")
      case $now in
        active) same_order "$e" || die "$CUSTOMER already exists in $e with another order" ;;
        suspended) die "$CUSTOMER is cancelled in $e, use resume" ;;
      esac
      for f in "$(orders "$e")"/*.yaml; do
        [ -e "$f" ] && [ "$f" != "$(orders "$e")/$file" ] || continue
        a=$(yq '.spec.address // ""' "$f")
        [ "$a" != "$ADDRESS" ] || die "address $ADDRESS is taken in $e"
      done
    done
    ;;
  resume)
    target=active
    [ -n "$known" ] || die "$CUSTOMER does not exist"
    ;;
  cancel|delete)
    target=suspended
    [ "$ACTION" = cancel ] || target=absent
    [ -n "$known" ] || grep -q "^customer/create-$CUSTOMER-" <<< "$open" || die "$CUSTOMER does not exist"
    ;;
  *) die "unknown action: $ACTION" ;;
esac
if [ "${AUTOMERGE:-}" = true ] && ! due "$CUSTOMER"; then
  echo "$CUSTOMER is no longer due for deletion"
  exit 0
fi

# the newest order replaces every open one of this customer, resume does not touch an unmerged create
for b in $(grep -E "^customer/[a-z]+-$CUSTOMER-[0-9]+-(staging|prod)$" <<< "$open" || true); do
  [[ $ACTION != resume || $b != customer/create-* ]] || continue
  if ! gh pr close "$b" --delete-branch --comment "Replaced by $ACTION."; then
    merged=$(gh pr view "$b" --json state --jq .state)
    [ "$merged" = MERGED ] || die "$b is neither closed nor merged"
  fi
done

main_now
if [ "$ACTION" = create ]; then
  for e in $environments; do
    now=$(state "$e")
    [ "$now" != active ] || same_order "$e" || die "another order of $CUSTOMER was just merged in $e"
  done
fi
start=$(git rev-parse HEAD)
for e in $environments; do
  now=$(state "$e")
  if [ "$now" = "$target" ] || { [ "$now" = absent ] && [ "$ACTION" != create ]; }; then
    hint=
    [ "$ACTION" != resume ] || [ "$now" != absent ] || hint=', order it again with create'
    echo "$e: $CUSTOMER is already $now, no pull request needed$hint"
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
