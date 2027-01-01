# Part 4: GitOps promotion flow

Files: [`.github/workflows/ci.yml`](../.github/workflows/ci.yml),
[`gitops/`](../gitops), [`scripts/promote.sh`](../scripts/promote.sh),
[`scripts/rollback.sh`](../scripts/rollback.sh),
[`scripts/check-gitops.sh`](../scripts/check-gitops.sh).

## Flow

```
merge to main ──► build: go test, arm64 image, Trivy, push sha-3f9c2e1 (immutable)

tag v1.4.0 ──► release: tag the same image 1.4.0 (no rebuild), read its digest
   ├─ staging: [Approve] ─► commit deploy(staging): checkout-api 1.4.0@sha256:…
   │            Argo CD syncs ─► canary 10% → check → 50% → check → 100%
   │            health gate ─► pass: tag healthy/staging/1.4.0
   │                         └ fail: rollback.sh staging, run fails, prod never offered
   └─ prod:    [Approve] ─► commit deploy(prod): … ─► same gate and rollback
```

Every deploy and rollback is a commit to one file per environment
(`gitops/apps/checkout-api/overlays/<env>/kustomization.yaml`), so `git log`
on that file is the deployment history.

## Promotion: build once, promote the digest

- **Only semver tags deploy.** `main` publishes `sha-<7>`; a `v1.4.0` tag adds
  the name `1.4.0` to that same image. Nothing is rebuilt, so what was tested
  and scanned is what ships. ECR tags are immutable (Part 2), so neither name
  can later point at different bytes.
- **The overlay pins tag and digest** (`checkout-api:1.4.0@sha256:…`). The tag
  is for people; the digest is what the node pulls.
- **CI's own pushes don't retrigger CI.** GitHub: "events triggered by the
  `GITHUB_TOKEN` will not create a new workflow run"
  ([docs](https://docs.github.com/en/actions/concepts/security/github_token)).
  Deploy commits also touch only `gitops/`, outside the trigger's paths.
- **One pushing job at a time** (`concurrency: gitops-push`); `promote.sh`
  rebases and retries if another promotion pushed first.

A person creates the `v*` tag (`git tag`, or a GitHub release) on a commit
`main` already built; the environment approvals still gate each step after.

*Tradeoff:* a release needs two actions (merge, then tag). In exchange, the
version that reaches prod is always an explicit, readable decision.

## Approvals: GitHub environments

`deploy-staging` and `deploy-prod` declare `environment: staging` and
`environment: prod`, each with a required reviewer. The job waits for the
**Approve** button, and only then runs. These jobs only write to Git; they
have no AWS credentials.

GitHub: "If you are on a GitHub Free, GitHub Pro, or GitHub Team plan,
required reviewers are only available for public repositories"
([docs](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments)).
This repo is public for that reason. A private repo would need GitHub
Enterprise, or an issue-comment approval action such as
`trstringer/manual-approval`, which adds a third-party action with
`issues: write` to the deploy path.

## Health gate

A release is healthy in an environment when Argo CD reports `checkout-api`
synced to the deploy commit and Healthy. For a Rollout, Healthy means every
canary step and analysis passed; a failed analysis aborts the canary and the
app turns Degraded.

**Stubbed:** no cluster exists, so the gate reads the repository variable
`HEALTH_GATE_STUB` (`pass` or `fail`). For real, CI can't reach the private
cluster, so Argo CD reports out: its built-in notifications (part of the
installed chart) set a GitHub commit status on the deploy commit, and the
gate waits for it. That needs a GitHub App and its key in the cluster; it is
not configured here.

*Alternative, no GitHub App:* the gate polls the app through its public URL
(Cloudflare, then the ALB) until 20 responses in a row report the new
version, which needs a `/version` endpoint. Mid-canary that is unlikely by
chance (0.5^20 at 50% weight), so it means the canary reached 100%. The
cost: an aborted canary is only noticed at the timeout (about 15 minutes),
not when Argo CD marks it Degraded.

## Rollback

Two layers:

| | Who | When | Speed |
|---|---|---|---|
| **Abort** | Argo Rollouts, in the cluster | a failed analysis during the canary | immediate: canary weight 0, canary pods scaled down |
| **Git rollback** | `scripts/rollback.sh <env>` | after an abort (CI runs it), or a problem found after 100% (a person runs it) | a commit, then Argo CD syncs |

After an abort, users are already on the old version but Git still names the
bad one; the Git rollback makes Git match what is running.

**One command:** `./scripts/rollback.sh prod`, or in GitHub: Actions → ci →
**Run workflow** → `prod` (the `rollback` job runs the same script, and the
run log records who rolled back). It picks the newest version
older than the current one with a `healthy/prod/<version>` tag, copies that
version's exact tag and digest into the overlay, deletes the healthy tag of
the version being left, and commits `rollback(prod): checkout-api 1.3.2@sha256:…`.

- **Why healthy tags, not `git revert`:** reverting the last deploy commit
  works once. After a rollback, the last commit is the rollback, and reverting
  it re-deploys the bad version. The tags make "last known-good" explicit,
  per environment.
- **Why "older than the current one":** after rolling back from 1.5.0 to 1.4.0,
  a second rollback must go to 1.3.x, not forward to 1.5.0.
- **`rollbackWindow: {revisions: 3}`** on the Rollout: Argo Rollouts'
  default re-runs every canary step and analysis when an older version is
  re-applied ([docs](https://argoproj.github.io/argo-rollouts/features/rollback/)).
  Inside the window, going back skips them. A version that already passed its
  canary doesn't need another 4 minutes of checks to be restored.

## Argo CD: self-managed, one per cluster

The Helm chart (`argo-cd` 10.20.14, Argo CD v3.6.7) is installed once per
cluster, then manages itself from Git (`clusters/<env>/addons.yaml`, with
`ServerSideApply=true`, which Argo CD's docs say you "must enable" when
managing Argo CD with Argo CD). One instance per cluster keeps staging and
prod as separate as their accounts: nothing in staging holds credentials to
prod.

**EKS managed Argo CD capability, rejected:**
- AWS Identity Center is "Required for Argo CD authentication (local users
  are not supported)"
  ([prerequisites](https://docs.aws.amazon.com/eks/latest/userguide/create-argocd-capability.html)).
  There is no Identity Center (AWS single sign-on) setup.
- $0.03 per capability-hour plus $0.0015 per Application-hour
  ([pricing](https://aws.amazon.com/eks/pricing/), US East example rates):
  with 8 Applications per cluster, about $30/month per cluster.
- The AWS pages I read don't say which Argo CD version runs or how to pin it,
  so the version would not be in Git.

*Tradeoff of self-managed:* the team upgrades and patches Argo CD, and it
runs on the cluster's own nodes.

### Layout and sync waves

```
gitops/bootstrap/<env>.yaml   root Application, applied once by hand
gitops/clusters/<env>/        what the root syncs, one file per layer
  projects.yaml   wave -3   AppProjects: platform, apps
  addons.yaml     wave -2   Argo CD, External Secrets, Load Balancer Controller,
                            Argo Rollouts, Karpenter (Helm charts, pinned)
  platform.yaml   wave -1   ClusterSecretStore, Karpenter EC2NodeClass + NodePool
  workloads.yaml  wave  0   checkout-api
```

The order follows dependencies: every Application needs its project; the
platform layer's resources (ClusterSecretStore, NodePool) are custom
resources whose definitions the add-ons install; checkout-api needs all
of them (secrets, nodes, the ALB controller, the Rollout definition). The
same three-layer split is used by the GitOps Bridge reference
([gitops-bridge-dev/kubecon-2024-eu-argocon](https://github.com/gitops-bridge-dev/kubecon-2024-eu-argocon)).

Waves only wait for health if Argo CD can compute it for Applications:
"The health assessment of `argoproj.io/Application` CRD has been removed in
argocd 1.8 … You might need to restore it if you are using app-of-apps
pattern and orchestrating synchronization using sync waves"
([health docs](https://argo-cd.readthedocs.io/en/release-3.6/operator-manual/health/)).
`gitops/addons/argocd-values.yaml` restores it with the documented script.

**Projects:** `platform` may create cluster-wide resources (CRDs, cluster
roles), in four system namespaces. `apps` may deploy only this repository to
namespace `checkout`, and no cluster-wide resource except that Namespace. The
root uses `default`: it creates Applications in any project, and Argo CD
calls app-of-apps "an admin-only tool"
([docs](https://argo-cd.readthedocs.io/en/release-3.6/operator-manual/cluster-bootstrapping/)).

## Canary: Argo Rollouts on the ALB

[`base/rollout.yaml`](../gitops/apps/checkout-api/base/rollout.yaml):
10% of traffic → health check (2 minutes) → 50% → health check → 100%.

- **Weights at the ALB, not by pod count.** Rollouts writes the weights into
  an annotation on the Ingress; the Load Balancer Controller turns them into
  weighted target groups. In prod (3 replicas) 10% goes to one canary pod
  while three stable pods stay up, so the canary costs one extra pod for a
  few minutes. Splitting by pod count would make 10% impossible below 10
  replicas.
- **Ping-pong Services.** The ALB needs one Service per version. The Load
  Balancer Controller's readiness gates (a pod counts as ready only once its
  ALB target is healthy) are injected only at pod creation, and Rollouts'
  docs warn that changing a Service's selector defeats them. "The Ping-Pong
  feature helps address this challenge" by swapping the two Services' roles
  instead ([Rollouts ALB docs](https://argoproj.github.io/argo-rollouts/features/traffic-management/alb/)).
  With ALB plus ping-pong, Rollouts v1.11.0 requires `rootService`: the name
  the Ingress backend and the weights annotation share.
- **The check is a stand-in.** The AnalysisTemplate calls `/healthz` on both
  Services 4 times, 30 s apart, and any non-`ok` answer aborts. It proves the
  new pods answer, not that real traffic through Cloudflare and the ALB is
  fine. The real check (error rate and P95 latency of the canary's target
  group) needs Part 5's metrics. I have limited hands-on experience with
  Rollouts analysis templates: the simple one ran in the local lab below, and
  the metric-based one ([SLO template](../observability/analysis-template-slo.yaml))
  is only validated against the schema, not run against real metrics.
- **Requests = limits** (250m CPU, 128Mi): the Guaranteed class
  ([Kubernetes QoS](https://kubernetes.io/docs/concepts/workloads/pods/pod-qos/)),
  so the pod always gets what it reserved. The values are arbitrary for a
  demo app.

## Kustomize for the app, Helm for third-party charts

checkout-api is one service with two environments: a base and two small
overlays are the least to read, and the promotion edit is two lines. With
many similar services, a shared Helm chart would avoid copying the base for
each one. Third-party add-ons use their upstream Helm charts, pinned to exact
versions.

## Karpenter NodePools

[`platform/<env>/karpenter.yaml`](../gitops/platform/staging/karpenter.yaml):
arm64 only (README Key Decision 4), node image pinned (`al2023@v20261220`,
the system nodes' release), nodes replaced at least every 30 days. Staging
allows Spot, prod is on-demand only (README Key Decision 11).

## Verification

No cluster or AWS account exists, so everything below is offline or local.

| Check | Result |
|---|---|
| `./scripts/check-gitops.sh`: Kustomize render, kubeconform against schemas from the exact pinned CRDs, `kubectl argo rollouts lint` v1.11.0, Trivy | 45/45 resources valid (44 in `gitops/`, plus Part 5's unused SLO template), lint passes, Trivy 0 findings |
| Same script, deliberately broken copies | fails on a typo (`pingpong`), a missing `rootService`, and a privileged container (Trivy HIGH) |
| actionlint 1.7.12 with ShellCheck; ShellCheck on the scripts | clean |
| `promote.sh` / `rollback.sh` against a local bare repository | deploys 0.1.0, 0.2.0, 0.10.0; rollbacks go 0.10.0 → 0.2.0 → 0.1.0, then refuse; bad input and wrong branch refused |

Trivy's Kubernetes checks skip the pod spec inside a Rollout (a privileged
Rollout scored 0), so the script also scans it converted to a Deployment.

**Local canary lab** (Docker Desktop Kubernetes 1.37, Argo Rollouts v1.11.0,
the same Rollout without the ALB parts: two plain Services instead of ping-pong,
shorter analysis):

| Behaviour | Observed |
|---|---|
| First deploy | goes straight to stable, no steps |
| `setWeight: 10` with 3 replicas | 1 canary pod next to 3 stable |
| Analysis step | keeps the previous weight until it passes |
| After the last step | new version stable, old pods scaled down |
| Bad release (HTTP 200 everywhere, body `broken`) | probes pass, analysis fails, rollout aborts: canary scaled to 0, Services back to stable, spec still names the bad version |
| Re-apply the previous version after an abort | back to stable in seconds, no steps |
| Re-apply an older version inside / outside `rollbackWindow` | steps skipped / full canary |

The window is counted in ReplicaSets created since the target, so "3
revisions" is roughly the last 3 releases. Not tested: the ALB, ping-pong,
readiness gates and Argo CD.

## Demo and stubs

Run on a branch, so `main` keeps no demo deploy or rollback commits: the
repository variable `GITOPS_BRANCH=pipeline-demo` makes the workflow commit
there (in real use it is unset and Argo CD watches `main`).

```sh
git checkout -b pipeline-demo && git push -u origin pipeline-demo
git tag v0.1.0 && git push origin v0.1.0        # approve staging, then prod
gh variable set HEALTH_GATE_STUB --body fail
git pull && git tag v0.2.0 && git push origin v0.2.0   # approve staging: gate fails, rollback to 0.1.0
gh variable set HEALTH_GATE_STUB --body pass
```

A fork needs environments `staging` and `prod` with a required reviewer, and
the two repository variables.

The two runs, with the health gate stubbed:

- [v0.1.0](https://github.com/lucasOliveira92/zenith-ai-assignment/actions/runs/52792544063):
  approved and gated through staging and prod.

  ![v0.1.0 run: all jobs green, staging and prod approved](../screenshots/pipeline_succeed_stub.png)

- [v0.2.0](https://github.com/lucasOliveira92/zenith-ai-assignment/actions/runs/52799738634):
  the staging gate fails, prod never starts.

  ![v0.2.0 run: gate-staging failed, prod skipped](../screenshots/pipeline_failing_stub.png)

  The rollback is the last step of the gate job, so the job stays red:
  staging goes back to 0.1.0's digest (commit `9cb319f` on `pipeline-demo`).

  ![gate-staging job: health gate failed, Roll back succeeded](../screenshots/rollback_failing_stub.png)

**Stubbed in `ci.yml`** (each prints what it would do; the real commands are
commented under it): AWS sign-in and the ECR push (`build`), the ECR retag and
digest lookup (`release`, which uses a stand-in digest derived from the
commit), and the health gate.
