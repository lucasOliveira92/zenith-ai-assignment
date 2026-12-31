# Cost and performance notes

## Node autoscaling: Karpenter, not Cluster Autoscaler

| | Karpenter (chosen) | Cluster Autoscaler |
|---|---|---|
| How it adds nodes | Launches the instance that fits the pending pods, from a list of allowed types | Raises the desired size of an Auto Scaling group |
| Instance choice | Any allowed type, size and Spot or on-demand, from one NodePool | Fixed per node group: "Each Node in a Node Group has identical scheduling properties" |
| Scale-in | Consolidation: removes or replaces under-used nodes | Removes nodes under a utilization threshold (default 0.5) |
| Versioning | "not as tightly coupled to Kubernetes versions" | Must match the cluster version |

Sources: AWS EKS best practices for
[Karpenter](https://docs.aws.amazon.com/eks/latest/best-practices/karpenter.html)
and [Cluster Autoscaler](https://docs.aws.amazon.com/eks/latest/best-practices/cas.html).

**Why, for checkout:** merchants' sales and launches make traffic spiky
(design assumption), and AWS says Karpenter "is best used for clusters with
workloads that encounter periods of high, spiky demand"; node groups suit
"workloads that tend to be more static". One NodePool covers every allowed
Graviton size, where Cluster Autoscaler would need a node group per shape.

*Tradeoff:* Karpenter can't run on the nodes it manages ("Do not run
Karpenter on a node that is managed by Karpenter"), so a small fixed node
group stays. AWS calls Karpenter "a relatively new project": features still
in development can be a reason to choose another autoscaler.

## Node autoscaling policy

| Layer | prod | staging | Why |
|---|---|---|---|
| System node group (Terraform) | 3× `m7g.large`, on-demand | 2× `t4g.large`, on-demand | Runs Karpenter, Argo CD and the controllers. Fixed size: nothing scales it |
| Karpenter NodePool ([prod](gitops/platform/prod/karpenter.yaml), [staging](gitops/platform/staging/karpenter.yaml)) | Graviton `c`/`m`/`r`, on-demand | Same, Spot allowed | Spot is up to 90% cheaper, but reclaimed with 2 minutes' notice (README Key Decision 11) |
| Hard cap (`limits.cpu`) | 64 vCPU | 16 vCPU | Stops a runaway scale-out within minutes. The budget alert below is hours slower |
| Scale-in | Consolidate empty or under-used nodes after 5 min; replace every node within 30 days | Same | Pay only for what pods request; no node runs longer than 30 days |
| checkout-api | 3 pods | 2 pods | At most 1 down at a time during node changes ([PodDisruptionBudget](gitops/apps/checkout-api/base/pdb.yaml)); spread across zones |

Karpenter adds nodes when pods can't be scheduled, so with a fixed replica
count it mostly removes nodes. **Next step:** a HorizontalPodAutoscaler on the
Rollout (needs metrics-server), so traffic adds pods and pods add nodes.

## Edge: Cloudflare, not CloudFront

The brief fixes Cloudflare; the comparison is what it costs us.

| | Cloudflare (chosen) | CloudFront |
|---|---|---|
| Merchant domains | Cloudflare for SaaS: 100 custom hostnames included, $0.10 each after, on Free, Pro and Business ([plans](https://developers.cloudflare.com/cloudflare-for-platforms/cloudflare-for-saas/plans/)) | Multi-tenant distributions: one distribution tenant per domain, each with its own certificate ([docs](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/distribution-config-options.html)) |
| Traffic from the ALB to the edge | Billed by AWS: "standard AWS data transfer charges, in addition to any ELB charges" ([ELB pricing](https://aws.amazon.com/elasticloadbalancing/pricing/)) | "automatically waived when serving traffic through CloudFront" ([CloudFront pricing](https://aws.amazon.com/cloudfront/pricing/)) |
| WAF, DNS, TLS | One provider, one zone per environment | Three AWS services: AWS WAF, Route 53, ACM |

*Tradeoff:* every Cloudflare cache miss leaves AWS as billed data transfer, so
caching is what keeps that cost down (next section). CloudFront would remove
that charge, but merchants' domains, the WAF and DNS would move to three AWS
services.

## Asset caching (not implemented)

The assets bucket is private (Part 1). The design: the app serves
`/assets/*` from it through its IRSA role, with content-hashed file names
(`app.3f9c2e1.js`) and a long `Cache-Control` lifetime. A new release
changes the names, so nothing is ever purged. Cloudflare caches them at the
edge with a cache rule
([Cache Rules](https://developers.cloudflare.com/cache/how-to/cache-rules/)).
Each cache hit saves ALB data transfer, an S3 read and app CPU. Not built: the
demo app doesn't serve assets.

## Daily budget guardrail and the prod pause switch

**Budget** ([`modules/budget`](modules/budget/main.tf)): one AWS Budgets
daily cost budget per account, emailing `platform-alerts@zenith.example`
(placeholder) when a day's actual spend passes the limit.

| Account | Limit | Fixed cost it is based on (design assumption) |
|---|---|---|
| prod | $40/day | About $13/day: control plane, 3 system nodes, 3 NAT gateways |
| staging | $20/day | About $10/day: control plane, 2 system nodes, 3 NAT gateways |
| shared | $5/day | Cents: image storage |

- AWS Budgets data is "updated up to three times a day", so the email can
  arrive hours after the spend; the NodePool cap above is the fast limit.
- Actual spend, not forecast: forecasts need "approximately 5 weeks of usage
  data". At most one email per day ("once per budget, per budget period").
- Budgets and their alerts are free
  ([pricing](https://aws.amazon.com/aws-cost-management/aws-budgets/pricing/)).
- Email, not SNS: a person acts on it (below). Routing it to Alertmanager or
  automation would need an SNS topic with a policy for Budgets.

**Pause prod deploys:** set the repository variable
`PROD_DEPLOYS_PAUSED=true`. The `prod-pause-check` job in
[`ci.yml`](.github/workflows/ci.yml) then fails before the prod approval is
offered. Staging still deploys, and rollback is never paused. To resume,
unset it and re-run the failed jobs. GitHub's docs don't say whether a re-run
reads the variable's new value; not tested.

## Image retention

ECR keeps the newest 500 tagged images per repository, about 50 days of
rollback history at 10 pushes a day: about $24/month if every image were
500 MB, the worst case in [Part 2](docs/part-2-infrastructure.md#ecr-shared-registry).
