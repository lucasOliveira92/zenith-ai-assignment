#!/usr/bin/env bash
# One-command rollback: point an environment back at the newest version older
# than the one it runs that passed that environment's health gate (a
# healthy/<env>/<version> tag, set by CI), using that version's exact digest.
#
#   scripts/rollback.sh <staging|prod>
#
# CI runs it when a health gate fails; a person runs it the same way when a
# problem shows up later. The Rollout skips its canary steps and analysis
# going back (rollbackWindow). Right after an aborted canary the old pods are
# still running, so that rollback is immediate.
set -euo pipefail
cd "$(dirname "$0")/.."

env=${1:?usage: scripts/rollback.sh <staging|prod>}
[[ $env =~ ^(staging|prod)$ ]] || { echo "env must be staging or prod" >&2; exit 2; }
branch=${GITOPS_BRANCH:-main}
file=gitops/apps/checkout-api/overlays/$env/kustomization.yaml

[[ $(git rev-parse --abbrev-ref HEAD) == "$branch" ]] || { echo "check out $branch first" >&2; exit 2; }
git fetch -q --tags --force origin
git pull -q --ff-only origin "$branch" # refuses, rather than overwrites, if local work diverged
current=$(sed -nE 's/^    newTag: "?([^"]*)"?$/\1/p' "$file")

target=""
for ver in $(git tag -l "healthy/$env/*" | sed "s|^healthy/$env/||" | sort -rV); do
  if [[ $ver != "$current" && $(printf '%s\n%s\n' "$ver" "$current" | sort -V | head -1) == "$ver" ]]; then
    target=$ver; break
  fi
done
[[ -n $target ]] || { echo "no healthy $env version older than $current" >&2; exit 1; }

# The digest exactly as deployed when that version passed the gate.
digest=$(git show "healthy/$env/$target:$file" | sed -nE 's/^    digest: (sha256:[0-9a-f]{64})$/\1/p')
echo "rolling $env back: $current -> $target@$digest"

# The version being left is no longer known-good: drop its tag, if it had one,
# so no later rollback picks it.
if git rev-parse -q --verify "refs/tags/healthy/$env/$current" >/dev/null; then
  git push -q origin ":refs/tags/healthy/$env/$current"
fi

scripts/promote.sh "$env" "$target" "$digest" rollback
