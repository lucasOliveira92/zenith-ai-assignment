# Part 2 — Infrastructure as Code

## ECR (shared registry)

`modules/ecr`, called from `envs/shared` (shared-services account). One
registry for staging and prod, so the image digest tested in staging is the
one promoted to prod.

| Setting | Value | Why |
|---|---|---|
| Tag mutability | `IMMUTABLE` | Pushing an existing tag fails with `ImageTagAlreadyExistsException` ([tag mutability](https://docs.aws.amazon.com/AmazonECR/latest/userguide/image-tag-mutability.html)). A tag always means one image. Deploy by sha/semver tag or digest, **never `latest`**. |
| Pull access | staging and prod **accounts**, `ecr:BatchGetImage` + `ecr:GetDownloadUrlForLayer` | The actions in AWS's pull example ([repository policies](https://docs.aws.amazon.com/AmazonECR/latest/userguide/repository-policy-examples.html)). Images are pulled by the EKS node role; `ecr:GetAuthorizationToken` must be granted in that role's IAM policy, not here (same page). |
| Push access | CI role in the shared account (IAM policy, same account) | CI only pushes images; ArgoCD deploys from Git. |
| Encryption | AWS-managed AES-256 | See tradeoff below. |
| Scanning | Basic, scan on push, all repositories, set at registry level | AWS recommends registry-level scan settings ([tag mutability](https://docs.aws.amazon.com/AmazonECR/latest/userguide/image-tag-mutability.html)). CI's Trivy step is the release gate. |
| Lifecycle | Untagged: expire after 7 days. Tagged: keep newest 500 | Rollback needs old digests; see cost below. |

**Pull access tradeoff.** Granting the whole account means any role there that
is also given ECR permissions in IAM can pull. Accepted because access is
read-only. The tighter option, listing each node role ARN, couples the shared
account to every cluster's role names.

**Encryption tradeoff (inconsistent with Part 1, on purpose).** The assets
bucket uses a customer-managed KMS key; ECR does not. Part 1 used a KMS key
to work through that setup, while noting the default would have been enough
there. Here the default is chosen: images hold no secrets, and a KMS key
would need decrypt grants for both pulling accounts plus `kms:Decrypt` on
every node role, which is more cross-account policy to get right for data
that isn't secret. Encryption can't be changed after a repository is created
([tag mutability](https://docs.aws.amazon.com/AmazonECR/latest/userguide/image-tag-mutability.html)),
so moving to KMS later means a new repository.

**Trivy suppressions** (inline in `modules/ecr/main.tf`):

- `AWS-0030` (HIGH, scanning not enabled): Trivy checks the repository-level
  setting. Scanning is configured at registry level instead; AWS: the
  repository-level API "is being deprecated, in favor of specifying the image
  scanning configuration at the registry level"
  ([PutImageScanningConfiguration](https://docs.aws.amazon.com/AmazonECR/latest/APIReference/API_PutImageScanningConfiguration.html)).
  AWS doesn't document which setting wins if both are set, so the repository
  setting is not added just to satisfy the scanner.
- `AWS-0033` (LOW, not KMS-encrypted): the encryption choice above.

Scans run from `envs/shared`, not from the module alone: with `for_each` over
an unset variable, a module-only scan found no repositories and reported
clean. The suppressions were checked to be specific: switching to mutable
tags still raised `AWS-0031`.

**Cost** ([ECR pricing](https://aws.amazon.com/ecr/pricing/): storage $0.10
per GB-month; same-region transfer to other services $0.00). Worst case, no
layer sharing:

| Images kept | 50 MB | 150 MB | 500 MB |
|---|---|---|---|
| 100 | $0.49/mo | $1.46/mo | $4.88/mo |
| 500 | $2.44/mo | $7.32/mo | $24.41/mo |

At 10 pushes a day, 500 images is about 50 days of rollback history.
Enhanced scanning (Amazon Inspector) would add $0.09 per pushed image
([Inspector pricing](https://aws.amazon.com/inspector/pricing/)), about $27 a
month at 300 pushes: what I'd add next. The price of basic scanning is not
stated on the pages above.

## CI push role (GitHub OIDC)

`modules/github-oidc`, called from `envs/shared`. GitHub Actions gets
short-lived AWS credentials to push images to ECR. No access keys are stored
in GitHub.

This is the brief's deploy role. It is the only AWS access CI needs: deploys
write to Git and Argo CD applies them from inside the cluster (Part 4), so no
CI job touches the clusters.

| Setting | Value | Why |
|---|---|---|
| OIDC provider | `https://token.actions.githubusercontent.com`, audience `sts.amazonaws.com`, in the shared account | Values from [GitHub's AWS guide](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-in-aws). IAM requires a unique provider URL per account, and the provider must be in the same account as the role ([IAM OIDC providers](https://docs.aws.amazon.com/IAM/latest/UserGuide/id_roles_providers_create_oidc.html)). |
| Thumbprint | none | IAM verifies the provider's certificate against its trusted root CAs and only falls back to thumbprints otherwise (same page). |
| `aud` | `StringEquals sts.amazonaws.com` | |
| `sub` | `StringLike` on `repo:lucasOliveira92@17318371/zenith-ai-assignment@1512836376:ref:refs/heads/main` and `…:ref:refs/tags/v*` | Pushes to `main` publish sha tags, release tags publish semver (Part 4). `StringLike` only for the tag wildcard. Without `sub`, a token from any GitHub repository would match. Owner and repository IDs: "repositories created after July 15, 2026 now use an immutable default subject format that includes both the owner ID and repository ID" ([GitHub OIDC reference](https://docs.github.com/en/actions/reference/security/oidc)); the module rejects the `owner/name` form. |
| Permissions | `ecr:GetAuthorizationToken` on `*`; `BatchCheckLayerAvailability`, `InitiateLayerUpload`, `UploadLayerPart`, `CompleteLayerUpload`, `PutImage` on the repository ARNs | Push actions from AWS's [push example](https://docs.aws.amazon.com/AmazonECR/latest/userguide/repository-policy-examples.html). `GetAuthorizationToken` has no resource type in the [authorization reference](https://docs.aws.amazon.com/service-authorization/latest/reference/list_amazonelasticcontainerregistry.html), so it can't be scoped. No pull, no delete. |
| Session length | 1 hour (default) | Revisited in Part 3, whose failure is an expired token. |

**Options considered for `sub`** ([GitHub OIDC reference](https://docs.github.com/en/actions/reference/security/oidc)):

- **`main` + `v*` tags (chosen).** Anyone who can push to `main` or create
  `v*` tags can push images, so branch and tag protection matter.
- **`main` only.** Semver would have to be added to an existing image in a
  separate step.
- **A GitHub environment.** GitHub replaces the ref in `sub` with the
  environment name when a job uses one (the branch is included "only if the
  job doesn't reference an environment"). The branch check would then live in
  the environment's settings, outside Terraform.
- **Never `pull_request`.** Pull-request runs must not push images; their
  `sub` (`…:pull_request`) never matches, and the module rejects refs that
  don't start with `refs/heads/` or `refs/tags/`.

**Plan-time ARNs.** As in Part 1, both policies are built from known values so
they render in the plan and can be tested: the provider ARN as
`arn:<partition>:iam::<account>:oidc-provider/token.actions.githubusercontent.com`
([IAM identifiers](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_identifiers.html)),
the repository ARNs as `arn:<partition>:ecr:<region>:<account>:repository/<name>`
(authorization reference above). The role has an explicit `depends_on` on the
provider, since the trust policy no longer references it.

**Trivy.** Clean. Trivy evaluates this policy (adding `s3:*` raised
`AWS-0345`), but in my runs it did not flag `ecr:*` or `Resource = "*"` on
the ECR actions. The tests are the guard here.

**Tests** (`modules/github-oidc/tests/github_oidc.tftest.hcl`, 5 plan-only runs):

| Run | Guards against |
|---|---|
| `trust_is_pinned_to_repo_and_refs` | `sub` widened beyond this repo's `main` and `v*` tags; wrong `aud`; wrong provider |
| `push_policy_is_least_privilege` | Extra actions (pull, delete, wildcards); `Resource = "*"` outside the login statement |
| `rejects_*` (3 runs) | Empty refs, a `pull_request` subject, a malformed repository name |

Checked by reintroducing `ecr:*` and `sub = repo:*`: the matching runs fail.

## Network (VPC)

`modules/network`, called from `envs/staging` and `envs/prod`. A thin wrapper
around the community module
[`terraform-aws-modules/vpc/aws`](https://registry.terraform.io/modules/terraform-aws-modules/vpc/aws)
pinned to `~> 6.9`.

**Why a wrapper.** The subnet calculation, the Kubernetes subnet tags and the
module version live in one place, so staging and prod can't drift apart, and
the module has plan-only tests. The cost is one layer of pass-through
variables; calling the community module directly from each env would also
work.

| Setting | Staging | Prod | Why |
|---|---|---|---|
| Address range | `10.10.0.0/16` | `10.20.0.0/16` | Distinct ranges keep peering or Transit Gateway possible later. Costs nothing now. The shared account has no VPC. |
| Zones | 3 | 3 | Parity with prod. Staging could drop to 2 to save money if cost became a concern. |
| Private subnets | 3 × `/19` | 3 × `/19` | Nodes and pods. The VPC CNI "assigns a private IPv4 or IPv6 address from your VPC to each Pod" ([EKS docs](https://docs.aws.amazon.com/eks/latest/userguide/managing-vpc-cni.html)). |
| Public subnets | 3 × `/24` | 3 × `/24` | Only load balancers and NAT gateways. |
| NAT gateways | one per zone | one per zone | See below. |
| Default security group | all rules removed | all rules removed | The module adopts it with empty rule lists; the provider "immediately removes all ingress and egress rules" when it starts managing it ([provider docs](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/default_security_group.html.markdown)). |
| Subnet tags | public `kubernetes.io/role/elb = 1`, private `kubernetes.io/role/internal-elb = 1` | same | Subnet discovery for the AWS Load Balancer Controller ([controller docs](https://kubernetes-sigs.github.io/aws-load-balancer-controller/latest/deploy/subnet_discovery/)). |

**Address math.** A `/16` holds 65,536 addresses. Each private `/19` holds
8,192 and each public `/24` 256 (AWS reserves 5 per subnet,
[subnet sizing](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-sizing.html)).
The six subnets use about 39% of the range; the rest is free for later (e.g.
database subnets). Private subnets are large because pods take addresses from
them.

**NAT gateways: one per zone in both envs.** With a shared one, if its zone
goes down, "resources in the other Availability Zones lose internet access"
([NAT gateway basics](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-basics.html)),
and traffic from other zones adds cross-zone data transfer charges
([VPC pricing](https://aws.amazon.com/vpc/pricing/)). Staging matches prod
for parity. Cost (the pricing page's Ohio example; Ireland isn't shown):
about $110 a month per env for three, plus $0.045 per GB processed. Staging
pays about $73 a month more than with one shared gateway.

**Flow logs: on, to CloudWatch.** Resolves Trivy `AWS-0178` (MEDIUM). The
module creates the log group and its IAM role. The module default keeps the
logs forever, so retention is set to 90 days, matching the EKS control-plane
logs. This comes with CloudWatch Logs ingestion and storage costs ($0.50 per
GB ingested in the [CloudWatch pricing](https://aws.amazon.com/cloudwatch/pricing/)
N. Virginia example); the volume isn't predictable up front. The module reads
the account ID during plan, which the offline plans answer with the STS
stand-in (see EKS below), and the tests with `override_data`.

**Tests** (`modules/network/tests/network.tftest.hcl`, 6 plan-only runs):

| Run | Guards against |
|---|---|
| `subnet_layout` | Any change to the documented layout. Network changes should be rare and very intentional, so changing the layout means changing this test too. |
| `subnets_inside_range_and_not_overlapping` | Subnets outside the VPC range or overlapping each other |
| `one_nat_gateway_per_zone` | Falling back to a single NAT gateway |
| `rejects_*` (3 runs) | A range that isn't a `/16`, a range that isn't a network address (`10.10.5.0/16`), fewer than 2 zones |

Checked by moving the public subnets onto the private range and switching to
a single NAT gateway: the layout, overlap and NAT runs fail.

## EKS cluster and Karpenter

`modules/eks`, called from `envs/staging` and `envs/prod`. A thin wrapper
around
[`terraform-aws-modules/eks/aws`](https://registry.terraform.io/modules/terraform-aws-modules/eks/aws)
and its `karpenter` submodule, pinned to `~> 21.31`, with module defaults
wherever possible.

| Setting | Value | Why |
|---|---|---|
| Endpoint | private only (module default) | ArgoCD runs inside the cluster and CI doesn't call the Kubernetes API, so nothing outside needs it. |
| Admin access | explicit roles (`eks_admin_role_arns`), `AmazonEKSClusterAdminPolicy`, cluster scope | Not "whoever ran apply". Policy from [access policies](https://docs.aws.amazon.com/eks/latest/userguide/access-policy-permissions.html). Placeholder role ARN in tfvars. |
| Core add-ons | `vpc-cni`, `kube-proxy`, `coredns`, `eks-pod-identity-agent` as EKS add-ons | The module creates the cluster with `bootstrap_self_managed_addons = false`, which skips "the default networking add-ons" ([CreateCluster](https://docs.aws.amazon.com/eks/latest/APIReference/API_CreateCluster.html)). EKS add-ons are "validated by AWS" and patched by AWS ([add-ons](https://docs.aws.amazon.com/eks/latest/userguide/eks-add-ons.html)), so no Helm for these. `vpc-cni` and the Pod Identity agent install before the nodes. Everything else goes through GitOps. |
| System node group | prod 3 × `m7g.large`, staging 2 × `t4g.large` | Runs CoreDNS, Karpenter and ArgoCD. Prod: one per zone, steady CPU. Staging: burstable, since it's mostly idle; 2 nodes still allow rolling node updates. |
| Application nodes | Karpenter | AWS side here (controller role, node role, interruption queue). The controller and its NodePools are installed through GitOps. |
| Karpenter credentials | EKS Pod Identity | The submodule's mechanism; the brief's roles (assets, Load Balancer Controller) stay on IRSA. |
| Karpenter discovery | `karpenter.sh/discovery = <cluster name>` on private subnets and the node security group | The tag from Karpenter's [getting started guide](https://karpenter.sh/docs/getting-started/getting-started-with-karpenter/). |

**Pinned versions.** Nothing resolves "latest" at plan or apply time, for the
same reason image tags are never `latest`: you don't know what you'll get.
Upgrading means changing these values on purpose.

| What | Pin | Where the value came from |
|---|---|---|
| Kubernetes | `1.37` | Latest in standard support, which ends 1 December 2027 ([versions](https://docs.aws.amazon.com/eks/latest/userguide/kubernetes-versions.html)). |
| Add-ons | `vpc-cni v1.23.3-eksbuild.2`, `kube-proxy v1.37.0-eksbuild.45`, `coredns v1.14.7-eksbuild.42`, `eks-pod-identity-agent v1.4.1-eksbuild.3` | AWS's default for 1.37: `aws eks describe-addon-versions --kubernetes-version 1.37`. |
| Node image | `1.37.4-20261220` (AL2023, arm64) | SSM parameter `/aws/service/eks/optimized-ami/1.37/amazon-linux-2023/arm64/standard/recommended/release_version`. |

The pins also keep plan offline: an unpinned node image is read from SSM
during plan.

**Graviton.** All nodes are arm64. Ireland on-demand prices from the AWS
Pricing API:

| Size | Graviton | x86 | Saving |
|---|---|---|---|
| 2 vCPU / 8 GiB, burstable | `t4g.large` $0.0736/h | `t3.large` $0.0912/h | 19% |
| 2 vCPU / 8 GiB, general purpose | `m7g.large` $0.0910/h | `m7i.large` $0.1124/h | 19% |

Consistent with AWS's "up to 20% less than comparable x86-based Amazon EC2
instances" ([Graviton](https://aws.amazon.com/ec2/graviton/)). The
requirement is arm64 images: all four add-ons ship `arm64` builds for 1.37
(`describe-addon-versions`), and the app image must be built for arm64 in
CI (Part 4).
The module rejects non-Graviton instance types.

Cost per env, at 730 hours: control plane $73 ($0.10/h on standard support,
$0.60/h on extended, [EKS pricing](https://aws.amazon.com/eks/pricing/));
system nodes about $199 (prod) and $107 (staging).

**Trivy.**

- `AWS-0038` (controller manager and scheduler logs off): fixed by enabling
  all five control-plane log types. This comes with "standard CloudWatch
  Logs data ingestion and storage costs"
  ([control plane logs](https://docs.aws.amazon.com/eks/latest/userguide/control-plane-logs.html));
  the volume isn't predictable up front. The module keeps them 90 days.
- `AWS-0104` (CRITICAL, node outbound traffic to any address): suppressed.
  It covers every node: Karpenter's nodes share the node security group
  through the discovery tag. Nodes need AWS APIs and external registries,
  and security group rules take IP ranges, prefix lists or security groups,
  not domain names
  ([security group rules](https://docs.aws.amazon.com/vpc/latest/userguide/security-group-rules.html)).
  Restricting it means interface endpoints for each AWS service in use
  ([private clusters](https://docs.aws.amazon.com/eks/latest/userguide/private-clusters.html);
  about 9 here, $0.01 per hour per zone each in
  [PrivateLink pricing](https://aws.amazon.com/privatelink/pricing/)'s
  example, roughly $197 a month per env), mirroring external images into
  ECR, and a domain-aware egress filter. With this many services, that's a
  separate project, with its own cost.
- `AWS-0342` (Karpenter `iam:PassRole`): suppressed. The module scopes it to
  Karpenter's node role only, with `iam:PassedToService` set to EC2;
  Karpenter needs it to launch nodes with that role.

Suppressions are specific: a public endpoint still raised `AWS-0040` and
`AWS-0041`, and `s3:*` on the Karpenter policy raised `AWS-0345`.

**Offline plans.** The EKS module and the Karpenter submodule always read the
account ID during plan (`data "aws_caller_identity"`) and have no input to
skip it, so with placeholder credentials plan fails (observed:
`GetCallerIdentity … 403`). `scripts/fake_sts.py` answers that one call
locally; the generated override points the provider's STS endpoint at it,
and both are removed when the script exits. Checked against a real account
(staging, read-only, local state): the same resource count as offline.

**Tests** (`modules/eks/tests/eks.tftest.hcl`, 6 plan-only runs;
`override_data` answers the account-ID reads):

| Run | Guards against |
|---|---|
| `core_addons_are_pinned` | Missing add-ons, unpinned versions, `vpc-cni` or the Pod Identity agent not installed before nodes |
| `node_group_is_graviton_and_pinned` | x86 image, node image resolved at plan time |
| `admins_are_explicit_cluster_admins` | Wrong policy or scope, entries not matching the admin list |
| `rejects_*` (3 runs) | x86 instance types, an unpinned Kubernetes version, no admins |

Checked by turning off `before_compute`, switching to the x86 image, setting
an add-on to `"latest"` and scoping the admin to a namespace: the matching
runs fail.

## Runtime roles and assets

Per env: Part 1's `modules/assets` (unchanged), `modules/access-logs`,
`modules/platform-roles`, and the app's database secret.

**Identity.** The app's runtime role is Part 1's assets reader, on IRSA as the
brief asks (service account `checkout/checkout-api`). The in-cluster
controllers use EKS Pod Identity, as Karpenter does: AWS says "We recommend
using EKS Pod Identities to grant access to AWS resources to your Pods
whenever possible" ([service accounts](https://docs.aws.amazon.com/eks/latest/userguide/service-accounts.html)).
Roles come from
[`terraform-aws-modules/eks-pod-identity/aws`](https://registry.terraform.io/modules/terraform-aws-modules/eks-pod-identity/aws)
`~> 2.12`; the controllers themselves are installed through GitOps.

| Role | Bound to | Permissions |
|---|---|---|
| App (IRSA) | `checkout/checkout-api` | Read the assets bucket (Part 1) |
| Load Balancer Controller | `kube-system/aws-load-balancer-controller` | Module's built-in controller policy |
| External Secrets Operator | `external-secrets/external-secrets` | Read secrets under `zenith-<env>/*` |

**Load Balancer Controller policy.** The module's copy of the controller's
`iam_policy.json`, compared statement by statement with the v3.8.0 release:
the module adds `wafv2:ListWebACLs` and lacks `secretsmanager:CreateSecret`
on `elasticloadbalancing-nlb*` secrets, added upstream in a commit titled
"Support NLB QUIC connection ID (CID) encryption". This setup uses ALB ingress, not
that NLB feature, so the module's policy is kept.

**Secrets.** External Secrets Operator copies values from Secrets Manager
into Kubernetes Secrets, so only its role reads Secrets Manager and the app's
role stays assets-only. No `kms:Decrypt` grant: secrets use the AWS managed
key, whose key policy allows use "only when the request comes from Secrets
Manager" on the caller's behalf
([secret encryption](https://docs.aws.amazon.com/secretsmanager/latest/userguide/security-encryption.html)).
The module also grants `secretsmanager:ListSecrets`, `BatchGetSecretValue`
and `ssm:DescribeParameters` on `*`; Trivy did not flag these (the same gap
as the CI role).

**Database (stub).** No Postgres is provisioned. `postgres` in tfvars holds
placeholder connection details (`dummy-stub-value-that-can-go-in-code.invalid`;
`.invalid` never resolves). The app would use IAM database authentication,
so there is no password and nothing in the secret is secret. Terraform writes
the stub into `zenith-<env>/checkout-api/database` and ignores later changes,
so the real value can be set outside Terraform without being overwritten.
Trivy `AWS-0098` (AWS managed key) is suppressed for the same reason as ECR.

**Buckets.** `zenith-<env>-assets-<account>` and
`zenith-<env>-access-logs-<account>`: the account ID makes the global names
unique while staying known at plan time, so policies built from them render
in the plan. A random suffix would also be unique, but only known after
apply.

The log bucket follows AWS's requirements
([server access logging](https://docs.aws.amazon.com/AmazonS3/latest/userguide/enable-server-access-logging.html)):
same account and region as the source, SSE-S3 ("must use Amazon S3 managed
keys"), no Object Lock or default retention, and delivery granted to
`logging.s3.amazonaws.com` only from the assets bucket in this account.
Versioning is on (Trivy `AWS-0090`), logs expire after 90 days and
overwritten versions after 30.

**Plan visibility.** The assets reader's trust policy uses the cluster's OIDC
provider, which only exists after the cluster is created, so it shows as
"known after apply" in the env plans. Part 1's module tests cover it with a
known ARN.

**Tests:**

| Module | Runs | Guards against |
|---|---|---|
| `access-logs` | 4 | Delivery policy widened; SSE-KMS; ACLs enabled; versioning off; invalid account or no sources |
| `platform-roles` | 2 | A role bound to the wrong namespace or service account; a non-Secrets Manager ARN |

The controller policies are built inside the community module and not
exposed, so the plan output is their check. Mutations (`aws:kms`,
`aws:SourceAccount = "*"`, `default` instead of `kube-system`) fail the
matching runs; an unsuppressed second secret still raised `AWS-0098`.

## Cloudflare edge and ingress

`modules/edge`, called from `envs/staging` and `envs/prod`, and
`gitops/apps/checkout-api/base/ingress.yaml`. Cloudflare sits in front of an ALB that the
AWS Load Balancer Controller creates from the Ingress.

**Names** (staging: same pattern under `staging.zenith.example`):

| Name | Points to | Purpose |
|---|---|---|
| Zone `prod.zenith.example` | | One Cloudflare zone per env |
| `checkout.prod.zenith.example` | `alb.…` | Zenith's own checkout hostname |
| `customers.prod.zenith.example` | `alb.…` | What merchants point their domain at (CNAME target) |
| `alb.prod.zenith.example` | the ALB's AWS hostname | The only name leading to AWS |
| `pay.northwind-coffee.example` | `customers.…` (merchant's DNS) | Stub merchant hostname (fictional) |

| Setting | Value | Why |
|---|---|---|
| Zones | One per env | Staging and prod are isolated, and "no WAF in staging" is built into the setup rather than an exclusion rule. A subdomain as its own zone is an Enterprise feature ([subdomain setup](https://developers.cloudflare.com/dns/zone-setups/subdomain-setup/)); chosen for readable names. |
| WAF | Prod only: Cloudflare Managed and OWASP Core rulesets, Cloudflare's default actions, on every request (`expression = "true"`) | The brief sets no rule requirements, so sensible defaults. Each rule has a `ref` so rule IDs stay stable ([rule ID changes](https://developers.cloudflare.com/terraform/troubleshooting/rule-id-changes/)). |
| Merchant hostnames | Cloudflare for SaaS custom hostname, `custom_origin_server = alb.<zone>`, certificate `method = "txt"`, `type = "dv"` | With a custom origin, Cloudflare connects to the ALB with the origin's name as SNI; with the fallback origin it would send the merchant's hostname ([connection details](https://developers.cloudflare.com/cloudflare-for-platforms/cloudflare-for-saas/reference/connection-details/)), which the ALB's certificate can't match. TXT validation lets the certificate be issued before the merchant moves traffic ([validation](https://developers.cloudflare.com/cloudflare-for-platforms/cloudflare-for-saas/security/certificate-management/issue-and-validate/validate-certificates/)). The fallback origin (`alb.<zone>`) exists because Cloudflare for SaaS requires one. |
| Edge TLS | `ssl = strict`, `always_use_https = on`, `min_tls_version = 1.2` | Full (strict) verifies the ALB certificate. It connects to the origin over HTTP for HTTP requests ([Full strict](https://developers.cloudflare.com/ssl/origin-configuration/ssl-modes/full-strict/)), so the edge redirect is what keeps plain HTTP from reaching the ALB. |
| ALB certificate | ACM public certificate for `alb.<zone>` and `checkout.<zone>`, DNS-validated through a DNS-only Cloudflare record | The names Cloudflare connects with; narrower than a wildcard. ACM renews it "as long as the certificate is in use and your CNAME record remains in place" ([DNS validation](https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html)); no private key in Terraform state. Full (strict) trusts public CAs, and Amazon Root CA 1–4 are in Cloudflare's [`cfssl_trust`](https://github.com/cloudflare/cfssl_trust) bundle (checked). No additional charge ([ACM pricing](https://aws.amazon.com/certificate-manager/pricing/)). |
| ALB security group | Inbound 443 from Cloudflare's 15 IPv4 ranges only; outbound only to the VPC on 8080 | The ALB can't be reached directly from the internet. Ranges pinned from [cloudflare.com/ips-v4](https://www.cloudflare.com/ips-v4) (retrieved 2026-12-28) and refreshed by hand when Cloudflare changes them. |
| Tenant validation | The app's job | One catch-all Ingress rule with no host; the app identifies the merchant from the `Host` header and rejects unknown hostnames. |

**No WAF in staging.** Required by the brief. Design assumptions: staging
has no real merchant traffic and holds no real merchant data. Without a WAF,
test traffic (including security tests) isn't blocked or altered by WAF
rules. The risk: staging is reachable through Cloudflare without WAF
filtering, so an exploitable bug in a build under test is exposed until it
reaches prod, and WAF false positives are only seen in prod. Its ALB still
accepts Cloudflare traffic only.

**Ingress (HTTPS only).** Input for Part 4, where ArgoCD deploys it; the
certificate ARN and security group ID come from `terraform output` per env.

| Annotation | Value | Why |
|---|---|---|
| `scheme` | `internet-facing` | Controller default is `internal`; Cloudflare must reach it |
| `listen-ports` | `[{"HTTPS": 443}]` | No port-80 listener |
| `ssl-policy` | `ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09` | AWS's recommended policy, TLS 1.2/1.3 ([TLS policies](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/describe-ssl-policies.html)); the controller default is `ELBSecurityPolicy-2016-08` ([annotations](https://kubernetes-sigs.github.io/aws-load-balancer-controller/latest/guide/ingress/annotations/)), which allows TLS 1.0. Cloudflare's [origin cipher suites](https://developers.cloudflare.com/ssl/origin-configuration/cipher-suites/) overlap with it. |
| `security-groups` | the platform's, from Terraform | Without it, the controller creates a group open to `inbound-cidrs`, default `0.0.0.0/0` |
| `manage-backend-security-group-rules` | `"true"` | With the platform's own group, the controller otherwise leaves the node/pod rules to Terraform |
| `target-type` | `ip` | Straight to pod IPs |
| `healthcheck-path` | `/healthz` | Part 4's health endpoint |

**TLS ends at the ALB.** The ALB-to-pod hop is HTTP inside the VPC, allowed
only from the ALB's security groups. For this exercise that is enough; for a
more complex architecture I would use a service mesh such as Istio
for mutual TLS between services. The other option was ALB re-encryption
(`backend-protocol: HTTPS`): every pod would need to serve TLS, which is more
work than the assets bucket's single policy, hence the inconsistency with
Part 1 (the pod-to-S3 hop still requires TLS 1.2+).

**ALB hostname bootstrap.** The controller creates the ALB, so Terraform
can't know its hostname. `alb_dns_name` is a stub in tfvars until the first
ingress deploy; then the real hostname goes in and a second `apply` points
`alb.<zone>` at it.

**Provider pinned to 5.24.0.** 5.25.0 added a plan-time API call to
`cloudflare_ruleset` (a dry run of the rules) that crashes the provider when
the API can't be reached (observed on 5.25.0, 5.28.1, 5.29.0 and 5.30.0;
the versions tested from 5.0.0 to 5.24.0 plan offline). With 5.24.0, offline
plans need no Cloudflare token or stand-in. Nothing this setup uses needs a newer
version; the one later fix that applies to these records (comparing CNAME
values with a trailing dot, fixed in 5.29.0) is handled by trimming the dot
from ACM's validation values.

**Trivy.** Clean, scanning Terraform only (`--misconfig-scanners terraform`):
by default Trivy also scans example Kubernetes YAML inside the downloaded EKS
module (`.terraform/modules/…/examples/`), which isn't this repo's code. Trivy's
`AWS-0107` flags `0.0.0.0/0` on port 22 but not on 443 (tested), so the
module test is what guards "Cloudflare only". A mutation (port 22 and
`0.0.0.0/0`) was flagged at `modules/edge/alb.tf`, so the module is scanned.
The Ingress is valid against the Kubernetes 1.37 schema (`kubeconform
-strict`) and clean in Trivy.

**Tests** (`modules/edge/tests/edge.tftest.hcl`, 10 plan-only runs, no
Cloudflare token):

| Run | Guards against |
|---|---|
| `waf_managed_rulesets_when_enabled` / `no_waf_when_disabled` | Wrong or missing rulesets, rules scoped to some hosts, WAF in staging |
| `https_only_zone_settings` | SSL mode other than strict, no HTTPS redirect, TLS below 1.2 |
| `dns_and_merchants_go_through_alb_record` | Records not proxied, merchant hostnames without the custom origin |
| `certificate_covers_names_cloudflare_connects_with` | Missing names, wildcard certificate |
| `acm_validation_record_has_no_trailing_dot` | Trailing dot in validation records (5.24.0 predates the 5.29.0 fix) |
| `alb_accepts_https_from_cloudflare_only` | Ports other than 443, `0.0.0.0/0`, outbound beyond the app port in the VPC |
| `rejects_*` (3 runs) | Non-ALB hostname, invalid zone ID, zone name with trailing dot |

Checked by keeping the trailing dot, scoping the WAF to one host, adding
`0.0.0.0/0`, removing the custom origin, setting SSL to `full`, opening port
80 and using a wildcard certificate: the matching runs fail.

**Stubs and manual steps.**

- Zone IDs (placeholders), `alb_dns_name` (see bootstrap), merchant
  `pay.northwind-coffee.example` (fictional; never verified, so it would stay
  pending after apply).
- The merchant's ownership TXT record is a Terraform output
  (`merchant_ownership_records`); the certificate validation TXT record is
  not exposed by provider 5.24.0 and comes from Cloudflare's dashboard or API.
- Cloudflare's "Automatic SSL/TLS" must be set to `custom` once per zone
  before the TLS mode is managed by hand ([Full strict](https://developers.cloudflare.com/ssl/origin-configuration/ssl-modes/full-strict/));
  provider 5.24.0 has no resource for it.
- The Cloudflare API token comes from `CLOUDFLARE_API_TOKEN`, never tfvars.
