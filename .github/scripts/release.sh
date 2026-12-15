#!/bin/sh
# STAGE=staging taggt main als naechsten Kandidaten, STAGE=prod den neuesten Kandidaten als Release; ohne "apply" ein Trockenlauf
set -eu
apply=
[ "${1:-}" = apply ] && apply=1
git fetch -q --tags origin
release=$(git tag -l 'v*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -1)
case "$STAGE" in
staging)
  commit=$(git rev-parse origin/main)
  had=$(git tag --points-at "$commit" -l 'v*' | head -1)
  [ -z "$had" ] || { echo "main traegt schon $had"; exit 1; }
  next=$(echo "${release#v}" | awk -F. -v b="$BUMP" '{
    if (b == "major") print $1 + 1 ".0.0"; else if (b == "minor") print $1 "." $2 + 1 ".0"; else print $1 "." $2 "." $3 + 1 }')
  n=$(git tag -l "v$next-rc.*" | sed 's/.*-rc\.//' | sort -n | tail -1)
  new=v$next-rc.$(( ${n:-0} + 1 ))
  since=$(git describe --tags --abbrev=0 --match 'v[0-9]*' "$commit")
  ;;
prod)
  rc=$(git tag -l 'v*-rc.*' | sort -V | tail -1)
  new=${rc%-rc.*}
  commit=$(git rev-list -n1 "$rc")
  if git rev-parse -q --verify "refs/tags/$new" >/dev/null; then echo "$new gibt es schon, erst staging taggen"; exit 1; fi
  since=$release
  ;;
*) echo "STAGE ist staging oder prod"; exit 1 ;;
esac
echo "$STAGE: Tag $new auf $commit, neu seit $since:"
git log --oneline "$since..$commit"
if [ -z "$apply" ]; then
  echo "trocken: nichts getaggt"
  exit 0
fi
git config user.name "$GIT_NAME"
git config user.email "$GIT_EMAIL"
git tag -a "$new" -m "$new" "$commit"
git push -q origin "refs/tags/$new"
echo "$new gesetzt, Argo CD zieht ihn beim naechsten Abgleich" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
