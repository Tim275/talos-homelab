#!/bin/sh
# STAGE=staging setzt main als naechsten Kandidaten, STAGE=prod den Kandidaten aus staging; ohne "apply" ein Trockenlauf
set -eu
apply=
[ "${1:-}" = apply ] && apply=1
a=kubernetes/argocd
git fetch -q --tags origin
pin() { git show "origin/main:$a/bootstrap/$1/sources.yaml" | sed -n "s/^ *targetRevision: '\{0,1\}\(v[0-9][0-9.]*\(-rc\.[0-9]*\)\{0,1\}\)'\{0,1\} *$/\1/p" | head -1; }
case "$STAGE" in
staging)
  commit=$(git rev-parse origin/main)
  old=$(pin staging)
  git diff -U0 "$old" "$commit" | grep -E '^[-+]' | grep -vE '^(\+\+\+|---) ' | grep -qv 'targetRevision: v' \
    || { echo "seit $old hat sich ausser den Pins nichts geaendert"; exit 1; }
  last=$(git tag -l 'v*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -1)
  next=$(echo "${last#v}" | awk -F. -v b="$BUMP" '{
    if (b == "major") print $1 + 1 ".0.0"; else if (b == "minor") print $1 "." $2 + 1 ".0"; else print $1 "." $2 "." $3 + 1 }')
  n=$(git tag -l "v$next-rc.*" | sed 's/.*-rc\.//' | sort -n | tail -1)
  new=v$next-rc.$(( ${n:-0} + 1 ))
  ;;
prod)
  rc=$(pin staging)
  new=${rc%-rc.*}
  commit=$(git rev-list -n1 "$rc")
  old=$(pin prod)
  [ "$old" != "$new" ] || { echo "prod laeuft schon auf $new"; exit 1; }
  if git rev-parse -q --verify "refs/tags/$new" >/dev/null; then
    [ "$(git rev-list -n1 "$new")" = "$commit" ] || { echo "$new zeigt auf einen anderen Commit als $rc"; exit 1; }
  fi
  ;;
*) echo "STAGE ist staging oder prod"; exit 1 ;;
esac
paths="$a/bootstrap/$STAGE $a/applicationsets/$STAGE"
# shellcheck disable=SC2086
files=$(git grep -lF "targetRevision: $old" origin/main -- $paths | sed 's|^origin/main:||')
echo "$STAGE: $old -> $new, Commit $commit"
# shellcheck disable=SC2086
git grep -nF "targetRevision: $old" origin/main -- $paths
if [ -z "$apply" ]; then
  echo "trocken: Tag $new, PR mit diesen Zeilen"
  exit 0
fi
git config user.name "$GIT_NAME"
git config user.email "$GIT_EMAIL"
if ! git rev-parse -q --verify "refs/tags/$new" >/dev/null; then
  git tag -a "$new" -m "$new" "$commit"
  git push -q origin "refs/tags/$new"
fi
branch=release/$STAGE-$new
git switch -q -c "$branch" origin/main
old_re=$(printf %s "$old" | sed 's/\./\\./g')
# shellcheck disable=SC2086
sed -i "s/targetRevision: $old_re\$/targetRevision: $new/" $files
git commit -qam "Promote $STAGE to $new"
git push -q origin "HEAD:refs/heads/$branch"
gh pr create --base main --head "$branch" --title "Promote $STAGE to $new" --body "" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
