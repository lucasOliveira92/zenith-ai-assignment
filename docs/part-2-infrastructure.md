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
