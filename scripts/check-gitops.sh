#!/usr/bin/env bash
# Offline checks for gitops/: render, schema-validate, lint and scan. No
# cluster needed. Needs network once, to fetch the pinned CRDs and PyYAML.
#
# Requires: kubectl (Kustomize 5.8.1), kubeconform 0.8.0,
# kubectl-argo-rollouts 1.11.0, trivy 0.77.0, python3.
set -euo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/crds" "$work/schemas" "$work/rendered" "$work/scan"

# CRDs of the exact versions gitops/ installs, by commit (tags can move).
gh=https://raw.githubusercontent.com
crds=(
  "argoproj/argo-cd/803c55c4f03d8800ec228b9c24dd302c23df2ec1/manifests/crds/application-crd.yaml"               # v3.6.7
  "argoproj/argo-cd/803c55c4f03d8800ec228b9c24dd302c23df2ec1/manifests/crds/appproject-crd.yaml"                # v3.6.7
  "argoproj/argo-rollouts/4087e5cf7861c002e65dbb9052658a0f9fde46a7/manifests/crds/rollout-crd.yaml"             # v1.11.0
  "argoproj/argo-rollouts/4087e5cf7861c002e65dbb9052658a0f9fde46a7/manifests/crds/analysis-template-crd.yaml"   # v1.11.0
  "aws/karpenter-provider-aws/87dc98830cc619a821575bd74962f7fe9ffd7ccd/pkg/apis/crds/karpenter.sh_nodepools.yaml"           # v1.16.0
  "aws/karpenter-provider-aws/87dc98830cc619a821575bd74962f7fe9ffd7ccd/pkg/apis/crds/karpenter.k8s.aws_ec2nodeclasses.yaml" # v1.16.0
  "external-secrets/external-secrets/64eaa86d7dbd48942be347fc0f960e475b0c638b/deploy/crds/bundle.yaml"          # v3.0.0
)
for i in "${!crds[@]}"; do curl -sfL "$gh/${crds[$i]}" -o "$work/crds/$i.yaml"; done

python3 -m venv "$work/venv"
"$work/venv/bin/pip" install -q --disable-pip-version-check PyYAML==6.0.3
py="$work/venv/bin/python -I"

# CRD -> JSON schema per kind/version. Objects with listed fields reject
# unknown ones, so a typo (pingpong for pingPong) fails validation.
$py - "$work/schemas" "$work"/crds/*.yaml <<'PY'
import json, sys, yaml
out, files = sys.argv[1], sys.argv[2:]
def strict(s):
    if not isinstance(s, dict):
        return
    if "properties" in s and "additionalProperties" not in s \
            and not s.get("x-kubernetes-preserve-unknown-fields"):
        s["additionalProperties"] = False
    for v in s.get("properties", {}).values():
        strict(v)
    for k in ("items", "additionalProperties"):
        strict(s.get(k))
    for k in ("allOf", "anyOf", "oneOf"):
        for v in s.get(k, []):
            strict(v)
for f in files:
    for d in yaml.safe_load_all(open(f)):
        if not d or d.get("kind") != "CustomResourceDefinition":
            continue
        kind = d["spec"]["names"]["kind"].lower()
        for v in d["spec"]["versions"]:
            s = v["schema"]["openAPIV3Schema"]
            strict(s)
            json.dump(s, open(f"{out}/{kind}_{v['name']}.json", "w"))
PY

echo "== kustomize build"
for env in staging prod; do
  kubectl kustomize "gitops/apps/checkout-api/overlays/$env" > "$work/rendered/$env.yaml"
  echo "ok $env"
done

echo "== kubeconform"
# Kubernetes schemas: kubeconform's default location, pinned to a commit
# (the default reads the repository's master branch).
kubeconform -strict -summary -kubernetes-version 1.37.0 \
  -schema-location "https://raw.githubusercontent.com/yannh/kubernetes-json-schema/d1c4696e4196b30341bd6831f1eaead0585ce936/{{.NormalizedKubernetesVersion}}-standalone{{.StrictSuffix}}/{{.ResourceKind}}{{.KindSuffix}}.json" \
  -schema-location "$work/schemas/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json" \
  gitops/bootstrap gitops/clusters gitops/platform "$work/rendered" \
  observability/analysis-template-slo.yaml # Part 5 stub, not used by the Rollout yet

echo "== argo rollouts lint"
for env in staging prod; do
  kubectl-argo-rollouts lint -f "$work/rendered/$env.yaml"
  echo "ok $env"
done

# Trivy's Kubernetes checks skip a Rollout's pod spec, so scan it as a
# Deployment too.
$py - "$work/rendered" "$work/scan" <<'PY'
import sys, yaml
src, dst = sys.argv[1], sys.argv[2]
for env in ("staging", "prod"):
    docs = list(yaml.safe_load_all(open(f"{src}/{env}.yaml")))
    for d in docs:
        if d["kind"] == "Rollout":
            d.update(apiVersion="apps/v1", kind="Deployment")
            del d["spec"]["strategy"]
    yaml.safe_dump_all(docs, open(f"{dst}/{env}.yaml", "w"))
PY
echo "== trivy"
trivy config --quiet --exit-code 1 gitops/
trivy config --quiet --exit-code 1 "$work/scan"
