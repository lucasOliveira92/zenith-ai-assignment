# On-call: backups, disaster recovery and runbook

Postgres is a stub (no database is provisioned), so the backup section is
design only. Everything else uses what exists: three availability zones,
Cloudflare in front of one ALB per environment, S3 Terraform state, Git as
Argo CD's source.

## Recovery targets

No standard sets these for a checkout database: AWS says the organization
defines them from the business impact
([AWS DR whitepaper](https://docs.aws.amazon.com/whitepapers/latest/disaster-recovery-workloads-on-aws/business-continuity-plan-bcp.html)).
*Assumption:* these targets follow from SLO1 (99.9% a month = 43 minutes of downtime).

| Failure | Data lost (recovery point) | Downtime (recovery time) |
|---|---|---|
| Pod, node or one availability zone | None | Seconds to 2 minutes |
| Bad deploy | None | Minutes (canary abort or rollback) |
| Bad data or migration | Back to the chosen restore time | Restore time, measured in a drill |
| Region (eu-west-1) | About 5 minutes plus copy delay | Hours (*assumption*: accepted to avoid paying for a second region) |

## Backups (if Postgres existed)

Amazon RDS for PostgreSQL, set in Terraform:

| Setting | Prod | Staging | Why |
|---|---|---|---|
| Automated backups | On | On | Daily snapshot plus transaction logs every 5 minutes: restore to any second up to about 5 minutes ago ([point-in-time recovery](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/USER_PIT.html)) |
| Retention | 35 days | 7 days | 35 is the maximum ([AWS](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/USER_WorkingWithAutomatedBackups.BackupRetention.html)). Set by how long bad data can go unnoticed. Storage up to the database's size is free ([AWS](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/USER_WorkingWithAutomatedBackups.html)). Longer (legal, finance) is a business decision |
| Multi-AZ | Yes | No | Standby copy written at the same time as the primary; failover "typically 60–120 seconds" ([AWS](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/Concepts.MultiAZ.Failover.html)). Staging accepts downtime to save the standby's cost |
| Backup copy to Frankfurt | Yes | No | Snapshots and logs copied to eu-central-1 "as soon as they are ready", restorable to a point in time there ([AWS](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/USER_ReplicateBackups.html)). Pays for transfer and storage |
| Deletion protection | Yes | Yes | An accidental `terraform destroy` fails |
| Manual snapshot | Before risky migrations | – | Kept until deleted; survives deleting the instance |

The Terraform provider defaults to no backups (`backup_retention_period = 0`),
so the value is always set explicitly.

**Restore** (bad data, bad migration):

1. Pick the restore time: just before the incident.
2. In Terraform, add a new instance restored from the old one at that time
   (`restore_to_point_in_time`), then apply. Its IAM permission
   (`rds-db:connect` names the instance's resource ID) follows it.
3. Update the secret `zenith-prod/checkout-api/database` to point to the new
   database.
4. Sync it now: `kubectl annotate externalsecret checkout-api-database -n checkout force-sync=$(date +%s) --overwrite`.
5. Restart the pods: `kubectl argo rollouts restart checkout-api -n checkout`.
6. Check `/healthz` and the SLO dashboard.
7. Keep the old instance for the investigation, then delete it.

Database users and their `rds_iam` grants are restored with the data.

**Test restores:** every quarter, restore prod's latest backup into staging
and time it; that time is the recovery time above. AWS: "Your backup strategy
must include testing your backups."

## Disaster recovery

| Failure | Covered by |
|---|---|
| Pod or node | 3 replicas in prod (2 in staging), zone spread, disruption budget, Karpenter replaces nodes |
| One zone | Three zones, one NAT gateway per zone, ALB across zones, database Multi-AZ |
| Bad deploy | Canary aborts on its own; [rollback](#rollback) |
| Bad data | [Restore](#backups-if-postgres-existed) |
| Region | Rebuild in Frankfurt (below) |

**Region rebuild** (backup and restore, the cheapest of AWS's four
[strategies](https://docs.aws.amazon.com/whitepapers/latest/disaster-recovery-workloads-on-aws/disaster-recovery-options-in-the-cloud.html)):

1. Apply each environment in eu-central-1 (`-var region=eu-central-1` and
   Frankfurt's `azs`), with a new state bucket in Frankfurt.
2. Restore the database in Frankfurt from the copied backups.
3. Bootstrap Argo CD (README step 3), with the overlays pointing at
   Frankfurt's registry.
4. Switch Cloudflare: set `alb_dns_name` to the Frankfurt ALB and apply.

The recovery region is chosen in advance: images and database backups must
already be in Frankfurt when eu-west-1 is lost. Prerequisites, not built:
ECR replication to Frankfurt (only images pushed after it is set up are
copied, [AWS](https://docs.aws.amazon.com/AmazonECR/latest/userguide/replication.html))
and the database backup copy above. Also not ready (what I'd ship next):

| Gap | Fix |
|---|---|
| State bucket and `backend.tf` are eu-west-1 only | A state bucket in Frankfurt; point the backend at it on recovery |
| Bucket names have no region (`zenith-prod-assets-<account>`); names are unique "across all AWS accounts in all the AWS Regions" ([AWS](https://docs.aws.amazon.com/AmazonS3/latest/userguide/bucketnamingrules.html)), so the Frankfurt apply fails | Add the region to bucket names |
| A new assets bucket starts empty | S3 replication to Frankfurt, or re-upload |
| IAM role names are fixed (`prod-assets-reader`) and IAM is account-wide, so they likely clash with Ireland's (not checked: a plan doesn't detect it) | Add the region to role names |

**Cloudflare origin failover.** Manual: step 4 above. Automatic failover
needs a Cloudflare Load Balancer (from $5/month,
[pricing](https://www.cloudflare.com/plans/network-cdn/)) with the Frankfurt
ALB as the fallback pool, which only helps if Frankfurt is always running: the
cost of a second cluster. AWS notes that false alarms make automatic regional
failover costly, so "manually initiated failover is therefore often used". The
ALB already spans three zones.

### Terraform and Argo CD state

**Terraform state.** One S3 bucket per account, versioning on: a bad or
deleted state is recovered from an older version
([HashiCorp](https://developer.hashicorp.com/terraform/language/backend/s3)).
Region loss needs no copy: Frankfurt starts a new state.

**Argo CD state.** Nothing to back up: applications, projects and chart values
are in Git; a new cluster is rebuilt from README steps 3–4. Only sync history
is lost. If GitHub is down, running pods keep running; deploys and
`rollback.sh` wait.

## Runbook

Roles from the [Google SRE book](https://sre.google/sre-book/managing-incidents/):
incident commander (decides, keeps the incident doc), operations (the only one
changing systems), communications (updates). One person may hold all three.

| Severity | Meaning ([PagerDuty](https://docs.pagerduty.com/ops-guides/incident-response-guide/severity-levels)) | Updates |
|---|---|---|
| SEV-1 | Checkout down or failing for many merchants | Every 30 minutes, internal and status page |
| SEV-2 | Degraded: errors or latency above the SLO | Every 30 minutes, internal |
| SEV-3 | No customer impact yet (budget email, staging) | When resolved |

Unsure between two: pick the higher.

### Alerts

| Alert | Source | First look |
|---|---|---|
| `CheckoutErrorBudgetBurn` | [dashboards.md](dashboards.md#alerts) | SLO dashboard: how fast the budget is going |
| `CheckoutHighErrorRate` | [dashboards.md](dashboards.md#alerts) | Traffic dashboard: ALB or app 5xx |
| Daily budget email | [COST_NOTES.md](COST_NOTES.md#daily-budget-guardrail-and-the-prod-pause-switch) | Cost Explorer: which service, which day |
| Sentry issue | [dashboards.md](dashboards.md#sentry) | The issue's release: did it start with a deploy? |

### First 15 minutes

1. Acknowledge the page.
2. Open the SLO and Traffic dashboards: are merchants affected?
3. If yes, declare an incident, set the severity, name the incident commander.
4. Freeze prod deploys: set the repository variable `PROD_DEPLOYS_PAUSED=true`.
5. Check what changed: last commits on `gitops/apps/checkout-api/overlays/prod`,
   `kubectl argo rollouts get rollout checkout-api -n checkout`.
6. Deploy in the last few hours? [Roll back](#rollback) first, investigate after.
7. No deploy: ALB 5xx (no pods) vs app 5xx; database events; Cloudflare status.
8. Send the first update (template below).

### Rollback

| Situation | Action |
|---|---|
| Canary failing its checks | Nothing: Argo Rollouts aborts it |
| Bad version fully rolled out | `./scripts/rollback.sh prod`, or Actions → ci → Run workflow → `prod` |
| Stop a canary by hand | `kubectl argo rollouts abort checkout-api -n checkout`, then `rollback.sh` so Git matches |
| Bad data | [Restore](#backups-if-postgres-existed) |

Rollback is never blocked by `PROD_DEPLOYS_PAUSED`.

### Update template

```text
[SEV-1] Checkout errors for merchants (investigating)
Impact:  ~15% of checkout requests failing since 14:05 UTC, all merchants
         (e.g. pay.northwind-coffee.example).
Doing:   rolled back checkout-api 1.4.0 -> 1.3.2 at 14:18; watching errors.
Next update: 14:50 UTC. Incident commander: <name>.
```

Status-page version: impact and next update only, no internal details.

### Postmortem

Written after: merchant-visible impact, any data loss, an on-call rollback or
restore, or an alert that should have fired and didn't
([SRE book](https://sre.google/sre-book/postmortem-culture/)). Blameless:
causes, not culprits.

Template (headings from the [SRE book example](https://sre.google/sre-book/example-postmortem/)):

```markdown
# <Title> (<date>)
Authors · Status (draft / reviewed) · Severity
## Summary         one paragraph
## Impact          merchants, requests failed, error budget used, revenue
## Root causes
## Trigger
## Detection       which alert, how long after the start
## Resolution
## Action items    | Action | Type (prevent / detect / mitigate) | Owner | Ticket |
## Lessons learned what went well · what went wrong · where we got lucky
## Timeline        UTC, from first signal to all-clear
```
