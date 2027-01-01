# zenith-ai-assignment

Platform for Zenith AI's multi-tenant checkout: AWS + Cloudflare.

This README is the short version: commands, bootstrap order, stubs and key
decisions. The detailed reasoning, sources, costs and tradeoffs are in `docs/`
and in the Part 5–6 files at the root.

## AI usage

I used AI (Claude) throughout. Checks are cheap to run, so I relied on them
heavily, even where they may look like overkill: validate, plan, module tests,
Trivy, kubeconform, actionlint, promtool, and a read-only plan against a real
AWS account. My part was checking claims against vendor docs, making the
critical decisions and reviewing security, not trusting small details. A final
pass cleaned up AI-drafted wording (commits marked "AI cleanup").

I put most of my time into the big picture (architecture, decisions,
security) and less into reviewing every small detail. That kept the work
within a realistic time budget while still giving the exercise my best
effort. In a real project, I would review AI-written work more thoroughly.

## Contents

| Path | What |
|---|---|
| `modules/` | Reusable modules (thin wrappers around pinned community modules) |
| `envs/shared` | Shared-services account: ECR, GitHub OIDC CI push role |
| `envs/staging`, `envs/prod` | Network, EKS + Karpenter, assets bucket + IRSA role, platform roles, Cloudflare edge |
| `examples/assets` | Offline plan harness for Part 1's `modules/assets` |
| `app/` | checkout-api demo service (Go) |
| `.github/workflows/ci.yml` | Build, scan, publish; promotion with approval and health gates (Part 4) |
| `gitops/` | Argo CD app-of-apps: add-ons, platform configuration, checkout-api canary (Part 4) |
| `observability/` | SLO alert rules and their tests (Part 5) |
| `scripts/` | Offline plan script and its local STS stand-in; GitOps checks; promote and rollback |
| `docs/` | [Part 1](docs/part-1-assets-module.md), [Part 2](docs/part-2-infrastructure.md), [Part 3](docs/part-3-pipeline-debug.md), [Part 4](docs/part-4-gitops.md), [technical questions](docs/technical-questions.md) |
| Parts 5–6 | [dashboards.md](dashboards.md) (SLOs, alerts), [SECURITY.md](SECURITY.md), [COST_NOTES.md](COST_NOTES.md), [ON-CALL.md](ON-CALL.md) (backups, disaster recovery, runbook) |
| `docs/plans/` | Committed plan output for each root module |

## Requirements

| Tool | Tested with | Required |
|---|---|---|
| Terraform | 1.17.3 | >= 1.11.0 (S3 native state locking) |
| Python 3 | 3.15.3 | Offline plans only (standard library) |
| Trivy | 0.77.0 | Checks only |
| kubeconform | 0.8.0 | Checks only |
| kubectl (Kustomize) | 1.36.1 (5.8.1) | Checks only |
| kubectl-argo-rollouts | 1.11.0 | Checks only |
| actionlint | 1.7.12 | Checks only |
| promtool (Prometheus) | 3.17.0 | Checks only |

Provider versions are fixed by the committed `.terraform.lock.hcl` files.
No AWS or Cloudflare account is needed to validate, plan or test.

## Plan without accounts

```sh
./scripts/plan-offline.sh shared    # Plan: 8 to add
./scripts/plan-offline.sh staging   # Plan: 154 to add
./scripts/plan-offline.sh prod      # Plan: 155 to add
```

Each run validates and plans one environment and writes
`docs/plans/<env>.plan.txt`. The script generates a gitignored override
(local backend, placeholder credentials, STS pointed at a local stand-in),
ignores any AWS or Cloudflare credentials in your shell, and removes the
override on exit. The committed configuration is unchanged.

Part 1's module on its own:

```sh
cd examples/assets
terraform init
terraform validate
terraform plan -no-color | tee ../../docs/plans/part-1-assets.plan.txt   # Plan: 13 to add
```

## Plan against a real AWS account (read-only)

The AWS side was also planned read-only against a real account, with a local
backend and no lock, and matched the offline plan (staging: 154 to add both
ways). The Cloudflare side was not, as I had no Cloudflare account.

```sh
cd envs/staging
export TF_DATA_DIR="$(mktemp -d)"   # keeps envs/staging/.terraform untouched
printf 'terraform {\n  backend "local" {}\n}\n' > realplan_override.tf   # gitignored
terraform init -input=false
terraform plan -lock=false -var "account_id=<your 12-digit account ID>"
rm realplan_override.tf
```

## Checks

```sh
# Module tests (plan-only, no credentials)
for t in modules/*/tests; do (cd "${t%/tests}" && terraform init -input=false >/dev/null && terraform test); done

# Trivy, Terraform only, for each environment
for env in shared staging prod; do
  trivy config --misconfig-scanners terraform --tf-vars "envs/$env/terraform.tfvars" "envs/$env"
done

# GitOps manifests: render, validate against the pinned CRDs, lint, scan
./scripts/check-gitops.sh

# Workflow
actionlint

# SLO alert rules: lint and unit tests
promtool check rules observability/alerts.yaml
promtool test rules observability/alerts.test.yaml
```

## Deploy to real accounts

Prerequisites:

- Credentials for each account. Each environment's provider has
  `allowed_account_ids = [var.account_id]`, so a plan run with the wrong
  account's credentials fails.
- Real values in `envs/<env>/terraform.tfvars` (see [Stubs](#stubs)).
- State buckets exist (see [Stubs](#stubs)).
- `CLOUDFLARE_API_TOKEN` exported (never in tfvars).
- Cloudflare's "Automatic SSL/TLS" set to `custom`, once per zone, in the
  dashboard ([Full strict](https://developers.cloudflare.com/ssl/origin-configuration/ssl-modes/full-strict/)).
  Provider 5.24.0 has no resource for it.

For each environment, with that account's credentials:

```sh
cd envs/<env>
terraform init
terraform plan -out=tfplan
terraform apply tfplan
```

Bootstrap order:

1. `envs/shared`: ECR and the CI push role.
2. `envs/staging`, then `envs/prod`.
3. GitOps (Part 4): fill the placeholders in `gitops/` from that
   environment's `terraform output` (`certificate_arn`,
   `alb_security_group_id`, `karpenter_node_role_name`) and commit. Then
   install Argo CD and hand it the root Application; it installs everything
   else in order:

   ```sh
   helm repo add argo https://argoproj.github.io/argo-helm
   helm install argocd argo/argo-cd --version 10.20.14 -n argocd --create-namespace \
     -f gitops/addons/argocd-values.yaml
   kubectl apply -f gitops/bootstrap/<env>.yaml
   ```

   The AWS Load Balancer Controller creates the ALB from the Ingress.
4. Put the ALB's hostname (the Ingress's status address) in `alb_dns_name`,
   then plan and apply that environment again. `alb.<zone>` now points at it.
5. Merchant hostnames: send the merchant the TXT record from
   `terraform output merchant_ownership_records`. The certificate validation
   TXT record comes from Cloudflare's dashboard or API.

## How CI artifacts flow into deploy

1. A merge to `main` builds, tests and scans the image
   ([ci.yml](.github/workflows/ci.yml)).
2. CI assumes the CI push role, the brief's deploy role (`terraform output
   ci_role_arn` in `envs/shared`), through GitHub OIDC: no stored AWS keys.
   Only `main` and `v*` tags can assume it.
3. It pushes `sha-<7>` to the shared ECR (`ecr_repository_urls`). Tags are
   immutable: a tag always means one image. Never `latest`.
4. A `v1.4.0` tag names that same image `1.4.0`. After an approval, CI commits
   the version and digest to the environment's overlay; Argo CD syncs it and
   the Rollout runs a canary. A health gate then marks it known-good, or rolls
   it back (`./scripts/rollback.sh <env>`, or Actions → ci → Run workflow). Staging first, then prod with its
   own approval and gate.
5. Staging and prod nodes pull the same image from the shared ECR (pull is
   granted to those two accounts only), so what was tested in staging is what
   runs in prod.

Details, how to run the pipeline as a demo, and screenshots of the demo runs:
[Part 4](docs/part-4-gitops.md#demo-and-stubs).

## Stubs

| Stub | Where | Value | To go live |
|---|---|---|---|
| Account IDs | `envs/*/terraform.tfvars` | staging `111111111111`, prod `222222222222`, shared `333333333333` | Real account IDs |
| EKS admin role | `eks_admin_role_arns` | `arn:aws:iam::<account>:role/platform-admin` | Real admin role ARNs |
| State buckets | `envs/*/backend.tf` | `zenith-<env>-tfstate-<account_id>` | Assumed to exist, one per account, versioning on |
| Cloudflare zones | `cloudflare_zone_id`, `zone_name` | placeholder IDs, `staging.zenith.example`, `prod.zenith.example` | Real zone IDs and names |
| ALB hostname | `alb_dns_name` | `stub-alb-not-deployed.eu-west-1.elb.amazonaws.com` | Bootstrap step 4 |
| Merchant hostname | `merchant_hostnames` | `pay.northwind-coffee.example` (staging: `pay.staging.northwind-coffee.example`), fictional | Real merchant hostnames; never verified, so it would stay pending after apply |
| Postgres | `postgres` | host `dummy-stub-value-that-can-go-in-code.invalid`, no database provisioned | Real database endpoint (IAM database authentication, no password) |
| Ingress values | `gitops/apps/checkout-api/overlays/<env>` | `<terraform output ...>` | Bootstrap step 3 |
| Karpenter node role | `gitops/platform/<env>/karpenter.yaml` | `<terraform output karpenter_node_role_name>` | Bootstrap step 3 (Terraform adds a random suffix) |
| checkout-api image | `gitops/apps/checkout-api/overlays/<env>` | tag `0.0.0`, all-zero digest | First promotion |
| CI AWS steps | `.github/workflows/ci.yml` | ECR push and retag print what they would do; stand-in digest from the commit | Uncomment the real commands; set `AWS_CI_ROLE_ARN` |
| Health gate | `.github/workflows/ci.yml` | repository variable `HEALTH_GATE_STUB` (`pass` or `fail`) | Wait for Argo CD's commit status on the deploy commit ([Part 4](docs/part-4-gitops.md#health-gate)) |
| GitHub setup | repository settings | environments `staging`, `prod` with a required reviewer; variable `GITOPS_BRANCH=pipeline-demo` for the demo | Unset `GITOPS_BRANCH` (Argo CD watches `main`) |
| Offline plan stand-ins | `scripts/` | placeholder AWS credentials, local STS stand-in | Used only by `plan-offline.sh`; never in a real run |
| Metrics stack | `observability/`, [dashboards.md](dashboards.md) | Alert rules and the SLO canary template only; nothing deployed, the app emits no metrics | Deploy YACE, OTel Collector, VictoriaMetrics, vmalert, Alertmanager, Grafana; instrument the app; switch the canary template |
| Sentry | [dashboards.md](dashboards.md) | Design only, no SDK or project | Add the SDK; set the DSN |
| Budget alert email | `envs/*/terraform.tfvars` | `platform-alerts@zenith.example` | A real team address |
| Prod pause switch | repository variable | `PROD_DEPLOYS_PAUSED` unset (deploys open) | Set to `true` to pause prod deploys ([COST_NOTES.md](COST_NOTES.md)) |
| Staging URL | – | None: nothing is applied, so there is no running environment | Apply `envs/staging` and bootstrap it |

Part 1's harness has its own stubs, listed in
[examples/assets/README.md](examples/assets/README.md).

## Key Decisions

1. **Separate AWS accounts for staging, prod and shared services.** The brief
   allowed one account with isolated VPCs; I chose an account per
   environment. What that buys:
   - **Isolation:** no role in staging can reach prod without an explicit
     cross-account trust, and a wrong apply stops at the account boundary.
   - **Separate limits and costs by default:** quotas, API rate limits and
     bills are per account. Inside one account, cost allocation tags could
     split costs, but that has to be implemented explicitly and kept up on
     every resource.
   - **No extra infrastructure cost:** an isolated VPC would still need its
     own cluster and NAT gateways, and the accounts themselves are free.

   *Tradeoff:* cross-account wiring (the image pull policy, a state bucket
   and credentials per account, more accounts to manage).
2. **One shared, immutable image registry; promote the same digest.** ECR
   lives in the shared-services account. Only CI can push; staging and prod
   can only pull. What that buys:
   - **What was tested is what runs:** a version is promoted by its digest,
     so what passed staging is byte for byte what runs in prod.
   - **Simple rollback:** going back is an older digest, already in the
     registry.
   - **One place to manage images:** one repository, one scan setting, one
     retention policy.

   *Tradeoff:* both environments depend on a registry in an account they
   don't own, and pulling needs a cross-account policy, more accounts to manage.
3. **Self-managed Argo CD, one per cluster.** Each cluster runs its own
   Argo CD, installed once and then managed from Git, rather than one central
   instance deploying to both. What that buys:
   - **Isolation:** nothing in staging holds credentials to prod. A central
     instance would hold admin access to every cluster: one target that
     reaches everything.
   - **Smaller blast radius:** an Argo CD outage or bad upgrade hits one
     environment. Upgrades go to staging first, so staging also tests the
     platform, not just the app.
   - **Self-contained clusters:** no cross-account access from a hub to
     prod's cluster, and each cluster is rebuilt from Git with two commands.

   *Tradeoff:* two instances to maintain, no single view across environments.
4. **Graviton (arm64) for every node:** the system node group and the
   Karpenter NodePools. What that buys:
   - **Cost:** about 19% cheaper than the x86 equivalent at these sizes.
   - **No real compatibility cost:** arm64 is well supported now; Linux
     distributions and most common software ship arm64 builds.

   *Tradeoff:* every image that runs on the cluster must be arm64
5. **Rollback to the last healthy-tagged digest.** When a version passes an
   environment's health gate, CI tags it `healthy/<env>/<version>`. Rollback
   picks the newest healthy version older than the current one, restores the
   exact digest it was deployed with, and drops the tag of the version it
   leaves, if it had one. What that buys:
   - **Only known-good targets:** a rollback never lands on a version that
     didn't pass this environment's gate.
   - **One path:** the failed gate and a person run the same script, so an
     automatic and a manual rollback give the same result. The demo runs show
     it working ([Part 4](docs/part-4-gitops.md#demo-and-stubs)).

   *Tradeoff:* Git tags are the record of what is known to be good, so
   deleting or editing them by hand changes what a rollback picks.

### Lesser decisions

| Decision | Details |
|---|---|
| Staging sizing: smaller nodes, Spot allowed in staging, on-demand only in prod | [EKS](docs/part-2-infrastructure.md#eks-cluster-and-karpenter), [COST_NOTES.md](COST_NOTES.md#node-autoscaling-policy) |
| TLS ends at the ALB; the ALB accepts only Cloudflare's address ranges | [Edge](docs/part-2-infrastructure.md#cloudflare-edge-and-ingress) |
| Pod Identity for platform roles, IRSA for the assets reader | [Runtime roles](docs/part-2-infrastructure.md#runtime-roles-and-assets) |
| Customer-managed KMS key for assets, AWS-managed for ECR | [ECR](docs/part-2-infrastructure.md#ecr-shared-registry) |
| Cloudflare provider pinned exactly | [Edge](docs/part-2-infrastructure.md#cloudflare-edge-and-ingress) |
| Offline plans with a local STS stand-in, checked against a real-account plan | [EKS](docs/part-2-infrastructure.md#eks-cluster-and-karpenter) |
| Approvals through GitHub environments | [Part 4](docs/part-4-gitops.md#approvals-github-environments) |
| Canary on the ALB with ping-pong Services | [Part 4](docs/part-4-gitops.md#canary-argo-rollouts-on-the-alb) |
| Backups by point-in-time recovery; region rebuild rather than a standby region | [ON-CALL.md](ON-CALL.md) |
