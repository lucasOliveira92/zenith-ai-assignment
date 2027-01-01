# Security

Most of this is already built in Parts 1–4; this page says where each control
lives and what checks it. Reasons and sources are in the linked docs.

## Baselines from the brief

| Baseline | In place | Checked by |
|---|---|---|
| **IAM least privilege, GitHub OIDC** | CI gets AWS access through GitHub OIDC, never stored keys ([CI role](docs/part-2-infrastructure.md#ci-push-role-github-oidc)). The trust requires the audience and an immutable subject (owner and repository IDs, so a renamed or re-created repository can't match), from `main` or `v*` tags only; pull request runs never match. The role can only push to the listed repositories. Deploy jobs write to Git and have no AWS credentials; the workflow token is read-only unless a job needs more | `modules/github-oidc` tests, Trivy |
| **IRSA for in-cluster access** | The app's role (Part 1's assets reader) is bound by IRSA to `checkout/checkout-api` and can only read the assets bucket. The controllers (Load Balancer Controller, External Secrets, Karpenter) use EKS Pod Identity, which AWS recommends ([runtime roles](docs/part-2-infrastructure.md#runtime-roles-and-assets)) | `modules/assets` and `modules/platform-roles` tests |
| **Secrets in AWS Secrets Manager, none in Git** | External Secrets copies `zenith-<env>/*` from Secrets Manager into the cluster; only its role can read them. `terraform.tfvars` holds non-secret settings only. The Cloudflare token comes from `CLOUDFLARE_API_TOKEN`. The database uses IAM authentication, so there is no password to store | `.gitignore` ignores every other `*.tfvars`; otherwise not automated |
| **Trivy fails on HIGH/CRITICAL** | CI scans the image before it is pushed (`trivy image --exit-code 1 --severity HIGH,CRITICAL`, [ci.yml](.github/workflows/ci.yml)). The README checks also scan each environment's Terraform and the GitOps manifests, including the Rollout's pod spec converted to a Deployment, because Trivy skips Rollouts | CI; [README checks](README.md#checks) |
| **HTTPS everywhere** | Cloudflare: Full (strict), Always Use HTTPS, TLS 1.2 minimum. ALB: HTTPS listener only, TLS 1.2/1.3 policy, reachable only from Cloudflare's IP ranges ([edge](docs/part-2-infrastructure.md#cloudflare-edge-and-ingress)). Assets bucket: requests without TLS 1.2 or later are denied. Inside the cluster, traffic is plain HTTP (see accepted risks) | `modules/edge` and `modules/assets` tests |
| **Cloudflare WAF in prod** | Cloudflare Managed and OWASP Core rulesets on every request in prod; none in staging, as the brief requires (risk in [Part 2](docs/part-2-infrastructure.md#cloudflare-edge-and-ingress)) | `modules/edge` tests |

## Other controls

- **Images:** ECR tags are immutable and nothing deploys `latest`; deploys pin
  tag and digest. Staging and prod pull the same digest from the shared
  registry, and only those two accounts can pull.
- **Supply chain:** every GitHub Action is pinned to a commit SHA; Helm
  charts, add-ons, node images and tools are pinned to exact versions.
- **Pods:** checkout-api runs as non-root with a read-only filesystem, no
  privilege escalation, all capabilities dropped and the default seccomp
  profile.
- **Nodes and cluster:** instance metadata requires a token, with a hop limit
  of 1 so pods can't use the node's role. The EKS API endpoint is private. All
  five control-plane log types are on.
- **Encryption:** the assets bucket uses a customer-managed KMS key with
  rotation.
- **GitOps:** the `apps` Argo CD project may deploy only this repository, only
  to the `checkout` namespace.

## Accepted risks

| Risk | Why accepted |
|---|---|
| Trivy suppressions: `AWS-0030`, `AWS-0033` (ECR), `AWS-0098` (database secret, staging and prod), `AWS-0104` (node outbound traffic), `AWS-0342` (Karpenter `iam:PassRole`) | Each has its reason above the resource and in [Part 2](docs/part-2-infrastructure.md). Suppressions are by rule ID: an unrelated new finding on the same resource still fails |
| Node outbound traffic is open (`AWS-0104`) | Security groups can't filter by domain; restricting it needs VPC endpoints, mirrored images and an egress filter, a separate project with its own cost |
| Traffic inside the cluster is HTTP: ALB to pods, canary checks, metrics | TLS ends at the ALB; from outside the cluster, only the ALB can reach the pods. Mutual TLS between services (for example a service mesh) is the step up |
| No WAF in staging | Set by the brief, not a design choice. Limited by: staging holds no real merchant traffic or data (design assumption), and its ALB accepts Cloudflare traffic only |
| Some broad IAM statements aren't flagged by Trivy (`ecr:*`, list actions on `*`) | Trivy 0.77.0 missed them in testing; module tests guard the CI role's permissions instead |
