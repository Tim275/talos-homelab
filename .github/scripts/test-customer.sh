#!/usr/bin/env bash
# runs customer.sh against a throwaway git repo with a fake gh and registry
set -u
script=$(cd "$(dirname "$0")" && pwd)/customer.sh
O=$(mktemp -d)
export O
trap 'rm -rf "$O"' EXIT
mkdir "$O/bin"
cat > "$O/bin/gh" <<'GH'
#!/usr/bin/env bash
# a PR is a file in $O/prs: name = branch with @ for /, content = state
pr=$O/prs/${3//\//@}
case "$1 $2" in
  "pr list")
    for f in "$O"/prs/*; do
      [ -e "$f" ] || continue
      state=$(cat "$f") name=${f##*/}
      case $state in OPEN) fork=false ;; FORK) fork=true ;; *) continue ;; esac
      jq -cn --arg b "${name//@//}" --argjson f "$fork" '{headRefName: $b, isCrossRepository: $f}'
    done | jq -s . | jq -r "${*: -1}"
    [ -z "${AFTER_LIST:-}" ] || bash -c "$AFTER_LIST" >&2 ;;
  "pr create")
    while [ $# -gt 0 ]; do [ "$1" != --head ] || head=$2; shift; done
    echo OPEN > "$O/prs/${head//\//@}"
    echo "https://x/$head" ;;
  "pr close")
    [ -z "${BEFORE_CLOSE:-}" ] || bash -c "$BEFORE_CLOSE" >&2
    [ -z "${CLOSE_FAILS:-}" ] || exit 1
    [ "$(cat "$pr" 2>/dev/null)" = OPEN ] || { echo "cannot close $3" >&2; exit 1; }
    echo CLOSED > "$pr"
    git push -q origin --delete "$3" ;;
  "pr view") cat "$pr" ;;
  "pr merge") echo "$*" >> "$O/auto" ;;
  *) exit 9 ;;
esac
GH
cat > "$O/bin/curl" <<'CURL'
#!/usr/bin/env bash
case "$*" in
  *token*) echo '{"token":"x"}' ;;
  *manifests*) echo '{"layers":[{"annotations":{"io.crossplane.xpkg":"base"},"digest":"sha256:1"}]}' ;;
  *blobs*) cat "$O/package.tgz" ;;
esac
CURL
real_git=$(command -v git)
export real_git
cat > "$O/bin/git" <<'GIT'
#!/usr/bin/env bash
case "$*" in
  *fetch*customer/create-*|*ls-remote*customer/create-*)
    [ -z "${UNREADABLE:-}" ] || exit 128
    [ -z "${BEFORE_FETCH:-}" ] || bash -c "$BEFORE_FETCH" >&2 ;;
esac
exec "$real_git" "$@"
GIT
cat > "$O/bin/date" <<'DATE'
#!/usr/bin/env bash
case "$*" in *"30 days ago"*) echo 2026-01-31 ;; *) echo 2026-03-01 ;; esac
DATE
cat > "$O/merge" <<'MERGE'
#!/usr/bin/env bash
# merges the open PRs that match $1
set -e
for f in "$O"/prs/*; do
  name=${f##*/} b=${name//@//}
  [[ $b == *$1* && $(cat "$f") == OPEN ]] || continue
  dir=$(mktemp -d "$O/m.XXXX")
  git clone -q "$O/origin" "$dir"
  git -C "$dir" -c user.name=t -c user.email=t@t cherry-pick "origin/$b" > /dev/null
  git -C "$dir" push -q origin main ":$b"
  echo MERGED > "$f"
done
MERGE
chmod +x "$O"/bin/* "$O/merge"
echo 'spec: {names: {kind: Customer}, versions: [{schema: {openAPIV3Schema: {properties: {spec: {properties: {services: {items: {enum: [n8n, web]}}}}}}}}]}' > "$O/package.yaml"
tar -czf "$O/package.tgz" -C "$O" package.yaml

passed=0 failed=0 runs=0
ok() {
  if [ "$2" = "$3" ]; then passed=$((passed + 1)); else failed=$((failed + 1)); printf 'FAIL %s: want [%s] got [%s]\n%s\n' "$1" "$2" "$3" "$out"; fi
}
reset() {
  rm -rf "$O/origin" "$O/seed" "$O/prs" "$O/auto"
  mkdir -p "$O/prs" "$O/seed/kubernetes/platform/automation/crossplane/overlays/prod" "$O"/seed/kubernetes/customers/{prod,staging}
  touch "$O"/seed/kubernetes/customers/{prod,staging}/.gitkeep "$O/auto"
  echo 'x: ghcr.io/tim275/platform-api:v1@sha256:abc' > "$O/seed/kubernetes/platform/automation/crossplane/overlays/prod/configuration.yaml"
  git init -q --bare -b main "$O/origin"
  git -C "$O/seed" init -q -b main
  commit init
}
commit() {
  git -C "$O/seed" add -A
  git -C "$O/seed" -c user.name=t -c user.email=t@t commit -qm "$1"
  git -C "$O/seed" push -q "$O/origin" main
}
run() {
  runs=$((runs + 1))
  dir=$(mktemp -d "$O/w.XXXX")
  git clone -q --depth 1 "file://$O/origin" "$dir"
  out=$(cd "$dir" && PATH=$O/bin:$PATH ACTION=$1 CUSTOMER=${2:-} ADDRESS=${3:-} SERVICES=${4:-n8n} GIT_NAME=b GIT_EMAIL=b@b GITHUB_RUN_ID=$((100 + runs)) bash "$script" 2>&1)
  rc=$?
}
merge() { "$O/merge" "$1"; }
fork() { echo FORK > "$O/prs/${1//\//@}"; }
prs() { grep -l OPEN "$O"/prs/* 2>/dev/null | sed -E 's|.*customer@||; s|-[0-9]+-([a-z]+)$|-\1|' | xargs; }
order() { git --git-dir="$O/origin" show "main:kubernetes/customers/$1/$2.yaml" 2>/dev/null; }
live() { reset; run create "$1" "$2"; merge "-$1-"; }
cancelled() { # customer address suspended-at
  reset
  for e in staging prod; do
    printf 'metadata:\n  name: %s\n  annotations:\n    customers.tim275.github.io/suspended-at: "%s"\nspec:\n  address: "%s"\n  services: [n8n]\n  suspended: true\n' "$1" "$3" "$2" > "$O/seed/kubernetes/customers/$e/$1.yaml"
  done
  commit cancelled
}
drop() { # environments pattern
  for e in $1; do
    f=$O/seed/kubernetes/customers/$e/k100.yaml
    grep -v "$2" "$f" > "$O/tmp"
    cp "$O/tmp" "$f"
  done
  commit drop
}
address() { sed -n 's/^  address: //p'; }

# repeated and replaced orders
reset
run create k100 acme; ok "create" "0 create-k100-prod create-k100-staging" "$rc $(prs)"
merge staging; run create k100 acme; ok "again with staging done" "0 create-k100-prod" "$rc $(prs)"
run create k100 other; ok "again with another address" "1 create-k100-prod" "$rc $(prs)"
run create k101 acme; ok "address taken in main" 1 $rc
merge prod; run create k100 acme; ok "again with both done" "0 " "$rc $(prs)"
run cancel k100; merge staging; run cancel k100; ok "cancel twice" "0 cancel-k100-prod" "$rc $(prs)"
run create k100 acme; ok "create while cancelled" 1 $rc
run resume k100; ok "resume replaces cancel" "0 resume-k100-staging" "$rc $(prs)"
merge staging; ok "  active in both" "0" "$( (order staging k100; order prod k100) | grep -c suspended)"
run delete k100; merge staging; run delete k100; ok "delete twice" "0 delete-k100-prod" "$rc $(prs)"
merge prod; ok "  gone" "" "$(order prod k100)"
run delete k100; ok "delete unknown" 1 $rc
run cancel k999; ok "cancel unknown" 1 $rc

# two customers at once
reset; run create k100 acme; run create k101 beta; ok "two open orders" 0 $rc
run create k102 acme; ok "address in an open order" "1 create-k100-prod create-k100-staging create-k101-prod create-k101-staging" "$rc $(prs)"
merge customer; ok "  merge without conflict" '"acme" "beta"' "$(order prod k100 | address) $(order prod k101 | address)"

# not merged yet
reset; run create k100 acme; run cancel k100; ok "cancel withdraws an open order" "0 " "$rc $(prs)"
reset; run create k100 acme; run delete k100; ok "delete withdraws an open order" "0 " "$rc $(prs)"
reset; run create k100 acme; merge staging; run resume k100; ok "resume keeps an open order" "0 create-k100-prod" "$rc $(prs)"

# input
for a in 2024 true null 1e5; do
  live k200 "$a"; ok "address $a stays text" "\"$a\"" "$(order prod k200 | address)"
  run create k201 "$a"; ok "  duplicate" 1 $rc
done
live k200 acme; run create k200 acme web,n8n; ok "other services" 1 $rc
run create k300 x nope; ok "unknown service" 1 $rc
run create k300 k999; ok "number as address" 1 $rc
run create $'k300\n  foo: bar' x; ok "customer with line break" 1 $rc
run create k300 $'x\ny'; ok "address with line break" 1 $rc
run bogus k200; ok "unknown action" 1 $rc

# forks
live k100 acme; fork customer/create-zz99-1-staging; fork customer/cancel-k100-1-prod
run create k101 beta; ok "fork does not block create" 0 $rc
run cancel k100; ok "fork does not block cancel" 0 $rc
cancelled k100 acme 2026-01-01; fork customer/resume-k100-1-prod; run due; ok "fork does not stop the purge" k100 "$out"

# merges in the middle of a run
live k100 acme; run cancel k100; merge customer; run resume k100
AFTER_LIST="$O/merge resume-k100-*-staging" run cancel k100
ok "merged after the list" "0 cancel-k100-staging" "$rc $(prs)"
reset; run create k200 beta
AFTER_LIST="$O/merge create-k200" run create k300 gamma; ok "other order merged after the list" 0 $rc
reset; run create k200 beta
AFTER_LIST="$O/merge create-k200" run create k300 beta; ok "  same address" 1 $rc
live k100 acme; run create k200 beta; run delete k100; merge delete-k100; run create k300 acme; ok "address free after delete" 0 $rc

reset; run create k200 beta
BEFORE_FETCH="$O/merge create-k200" run create k300 beta; ok "  merged before its branch is read" 1 $rc
reset; run create k200 beta; UNREADABLE=1 run create k300 beta; ok "branch not readable" 1 $rc
reset; run create k100 acme
BEFORE_CLOSE="$O/merge create-k100-*-staging" run cancel k100; ok "merged while closing" "0 cancel-k100-staging" "$rc $(prs)"
for e in staging prod; do
  reset; run create k100 acme
  BEFORE_CLOSE="$O/merge create-k100-*-$e" run create k100 beta; ok "old order merged in $e while closing" 1 $rc
done
live k100 acme; run cancel k100; CLOSE_FAILS=1 run resume k100; ok "close fails" 1 $rc
live k100 acme; : > "$O/auto"; run cancel k100; ok "prod never merges itself" 0 "$(grep -c -- -prod "$O/auto")"

# purge
cancelled k100 acme 2026-01-31; run due; ok "due after 30 days" k100 "$out"
AUTOMERGE=true run delete k100; ok "purge" "0 delete-k100-prod delete-k100-staging 2" "$rc $(prs) $(grep -c -- '--auto --rebase' "$O/auto")"
cancelled k100 acme 2026-02-01; run due; ok "not due after 29 days" "" "$out"
AUTOMERGE=true run delete k100; ok "  purge does nothing" "0 " "$rc $(prs)"
cancelled k100 acme 2026-01-01; run resume k100; run due; ok "not due while resuming" "" "$out"
AUTOMERGE=true run delete k100; ok "  resume stays open" "0 resume-k100-prod resume-k100-staging" "$rc $(prs)"
merge customer; AUTOMERGE=true run delete k100; ok "  nor after the resume" "0 " "$rc $(prs)"
cancelled k100 acme 2026-01-01; rm "$O/seed/kubernetes/customers/prod/k100.yaml"; commit "staging only"; run due; ok "staging only is due" k100 "$out"
cancelled k100 acme 2026-01-01; drop prod 'suspended: true'; run due; ok "active in prod is not due" "0 " "$rc $out"
cancelled k100 acme 2026-01-01; drop 'staging prod' suspended-at; run due; ok "without a date is not due" "0 " "$rc $out"
reset; run due; ok "no customers" "0 " "$rc $out"

echo "customer.sh: $passed passed, $failed failed"
[ "$failed" = 0 ]
