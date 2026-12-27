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
month at 300 pushes: what we'd ship next. The price of basic scanning is not
stated on the pages above.

## CI push role (GitHub OIDC)

`modules/github-oidc`, called from `envs/shared`. GitHub Actions gets
short-lived AWS credentials to push images to ECR. No access keys are stored
in GitHub.

**How it works.** The workflow requests a signed OIDC token from GitHub and
exchanges it with AWS STS for role credentials. STS verifies the signature
against the IAM OIDC provider, then checks the role's trust policy against the
token's claims:

- `aud` (audience): `sts.amazonaws.com` for every GitHub token meant for AWS.
- `sub` (subject): which workflow run the token belongs to, e.g.
  `repo:<owner>/<repo>:ref:refs/heads/main`.

`sub` plays the same role as in the Part 1 IRSA trust policy
(`system:serviceaccount:<ns>:<sa>`). Without it, a token from **any GitHub
repository** would match, since `aud` is the same for all of them.

| Setting | Value | Why |
|---|---|---|
| OIDC provider | `https://token.actions.githubusercontent.com`, audience `sts.amazonaws.com`, in the shared account | Values from [GitHub's AWS guide](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-in-aws). IAM requires a unique provider URL per account, and the provider must be in the same account as the role ([IAM OIDC providers](https://docs.aws.amazon.com/IAM/latest/UserGuide/id_roles_providers_create_oidc.html)). |
| Thumbprint | none | IAM verifies the provider's certificate against its trusted root CAs and only falls back to thumbprints otherwise (same page). |
| `aud` | `StringEquals sts.amazonaws.com` | |
| `sub` | `StringLike` on `repo:lucasOliveira92/zenith-ai-assignment:ref:refs/heads/main` and `…:ref:refs/tags/v*` | Pushes to `main` publish sha tags, release tags publish semver (Part 4). `StringLike` only for the tag wildcard. |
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
`AWS-0345`), but in our runs it did not flag `ecr:*` or `Resource = "*"` on
the ECR actions. The tests are the guard here.

**Tests** (`modules/github-oidc/tests/github_oidc.tftest.hcl`, 5 plan-only runs):

| Run | Guards against |
|---|---|
| `trust_is_pinned_to_repo_and_refs` | `sub` widened beyond this repo's `main` and `v*` tags; wrong `aud`; wrong provider |
| `push_policy_is_least_privilege` | Extra actions (pull, delete, wildcards); `Resource = "*"` outside the login statement |
| `rejects_*` (3 runs) | Empty refs, a `pull_request` subject, a malformed repository name |

Checked by reintroducing `ecr:*` and `sub = repo:*`: the matching runs fail.
