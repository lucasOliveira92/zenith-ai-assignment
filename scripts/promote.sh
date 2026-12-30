#!/usr/bin/env bash
# Point an environment at an image: set the overlay's tag and digest, commit,
# push. Argo CD syncs the commit and the Rollout runs the canary.
#
#   scripts/promote.sh <staging|prod> <version> <sha256:digest> [deploy|rollback]
#
# Pushes to $GITOPS_BRANCH (default main), the branch Argo CD watches.
set -euo pipefail
cd "$(dirname "$0")/.."

env=${1:?env}; version=${2:?version}; digest=${3:?digest}; kind=${4:-deploy}
branch=${GITOPS_BRANCH:-main}
[[ $env =~ ^(staging|prod)$ ]] || { echo "env must be staging or prod" >&2; exit 2; }
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version must be semver, e.g. 1.4.0" >&2; exit 2; }
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "digest must be sha256:<64 hex>" >&2; exit 2; }
[[ $kind =~ ^(deploy|rollback)$ ]] || { echo "kind must be deploy or rollback" >&2; exit 2; }

file=gitops/apps/checkout-api/overlays/$env/kustomization.yaml
sed -i.bak -E \
  -e "s|^(    newTag: ).*|\1\"$version\"|" \
  -e "s|^(    digest: ).*|\1$digest|" "$file"
rm -f "$file.bak"
if git diff --quiet -- "$file"; then
  echo "$env already runs $version@$digest"; exit 0
fi

git add "$file"
git commit -q -m "$kind($env): checkout-api $version@$digest"
# Another promotion may have pushed meanwhile: rebase on it and retry.
for _ in 1 2 3; do
  git pull -q --rebase origin "$branch" && git push -q origin "HEAD:$branch" && break
  sleep 5
done
git log -1 --format='pushed %h %s'
