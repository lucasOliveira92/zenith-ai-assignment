# Observability: SLOs, alerts and dashboards

**Design stub.** No cluster exists, so nothing here is deployed. What exists
as code: the alert rules with their tests
([`observability/alerts.yaml`](observability/alerts.yaml)) and the SLO-based
canary check ([`observability/analysis-template-slo.yaml`](observability/analysis-template-slo.yaml)),
not used yet.

I have used Prometheus, Alertmanager, Grafana, Datadog and OpenTelemetry
(OTel), but not VictoriaMetrics or Sentry. They are here because the brief
names them; the design relies on VictoriaMetrics accepting Prometheus queries
and rules. The Sentry part is exploratory: I put it together from Sentry's
docs with AI help, and would need hands-on time with it before running it for
real.

## SLOs

Both SLOs (service level objectives) are measured at the ALB (the ingress),
from its CloudWatch metrics:

| SLO | Target | Measured as |
|---|---|---|
| SLO1: availability | ≥ 99.9% per month | 1 − errors ÷ requests. Errors: app 5xx + ALB 5xx. Requests: `RequestCount` + ALB 503 |
| SLO2: latency | P95 ≤ 300 ms | Requests within 300 ms ÷ `RequestCount` ≥ 95% per month |

- **ALB 503 is added to the total.** `RequestCount` skips requests the ALB
  couldn't send to a pod, and those get a 503
  ([metrics](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-cloudwatch-metrics.html),
  [503](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-troubleshooting.html)).
  Without adding them, a full outage reads as 0 requests and never alerts.
  ALB 502 and 504 come after a target was chosen, so they are already
  counted.
- **SLO2 is a count, not a percentile.** "95% of requests within 300 ms" is
  the same promise as P95 ≤ 300 ms, and counts add up over a month where
  percentiles don't. "Within 300 ms" is CloudWatch's trimmed count
  `TC(:0.3)` on `TargetResponseTime`, an approximate value
  ([statistics](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/Statistics-definitions.html)).
- 4xx are not errors: they are the client's.

## Data flow

| Component | Role |
|---|---|
| YACE (Yet Another CloudWatch Exporter) v0.69.0 | Reads the ALB's metrics from CloudWatch and exposes them for scraping. Pinned: releases before 1.0 may break compatibility ([YACE](https://github.com/prometheus-community/yet-another-cloudwatch-exporter)) |
| OTel SDK, in the app | Request-duration histogram per pod, with a 0.3 s bucket added (the default buckets go from 0.25 to 0.5, [OTel](https://opentelemetry.io/docs/specs/semconv/http/http-metrics/)) |
| OTel Collector, one Deployment | Receives the app's metrics, adds the pod's labels, forwards them. A central Deployment rather than one per node: only app metrics are collected |
| VictoriaMetrics | Stores metrics; accepts Prometheus queries, so Grafana reads it as Prometheus ([docs](https://docs.victoriametrics.com/victoriametrics/single-server-victoriametrics/)) |
| vmalert → Alertmanager | Evaluates the rules (Prometheus syntax) and sends alerts to Alertmanager for routing ([vmalert](https://docs.victoriametrics.com/victoriametrics/vmalert/)) |
| Grafana | Dashboards |
| Sentry | App exceptions, grouped into issues |

## Decisions

**Indicators (SLIs: service level indicators) at the ALB.** The brief
measures at the ingress, and the ALB counts errors the app never sees (503
with no pods). *Tradeoff:* CloudWatch data is
per minute and arrives minutes late, so alerts fire later than in-cluster
metrics would; YACE's CloudWatch calls are billed (about $0.01 per 1,000 API
requests, per its README).

**YACE into VictoriaMetrics, not CloudWatch alarms.** Leaving the metrics in
CloudWatch (Grafana reads CloudWatch directly; ALB alerts as CloudWatch
alarms) needs no exporter, but means two alerting systems and the burn-rate
math in CloudWatch. With YACE, every alert goes vmalert → Alertmanager.

**The canary check uses the app's metrics, not the ALB's.** A canary step is
2 minutes, shorter than CloudWatch's delay, and ALB-wide numbers mix the
canary with the stable version. The app's histogram, filtered by the
`rollouts-pod-template-hash` label Argo Rollouts puts on each version's pods,
is immediate and per version. Same thresholds as the SLOs. `/healthz` stays
wired until these metrics exist: the switch is described in the
[template](observability/analysis-template-slo.yaml).

**App metrics from the SDK, not from eBPF tools.** eBPF tools read metrics
from the node's kernel, such as OBI (OpenTelemetry's zero-code
instrumentation). They need no code changes, but they run as root or
privileged, and may miss metrics right after a pod starts: exactly when a
canary is checked ([OBI](https://opentelemetry.io/docs/zero-code/obi/)).
*Tradeoff:* each service needs a few lines of code.

## Alerts

| Alert | Fires when | Defined in |
|---|---|---|
| `CheckoutErrorBudgetBurn` (SLO1) | Errors above 14.4× the budget over 1 h and 5 min, or above 6× over 6 h and 30 min: the "page" rows for 99.9% in the [Google SRE workbook](https://sre.google/workbook/alerting-on-slos/) | [`alerts.yaml`](observability/alerts.yaml) |
| `CheckoutHighErrorRate` | More than 2% of requests failed over the last 5 minutes | [`alerts.yaml`](observability/alerts.yaml) |
| Daily cost | The day's AWS spend passes the daily budget | AWS Budgets ([COST_NOTES.md](COST_NOTES.md)) |
| Sentry issue alert | A new issue, or one that "escalates or moves from resolved back to unresolved" ([Sentry](https://docs.sentry.io/product/alerts/)) | Sentry project |

The budget is 0.1% of requests; burn rate is the error rate divided by 0.1%
(1.44% failing = 14.4×). The 2% alert catches short spikes; the burn alert
catches steady failures that threaten the month.

Behaviour, checked by `promtool test rules`:

| Situation | 2% / 5 min | Burn |
|---|---|---|
| 2.1% failing | fires | fires |
| 1.9% failing | – | fires |
| 0.7% for 6 h | – | fires |
| 0.5% for 6 h | – | – |
| All pods gone, ALB answers 503 | fires | fires |
| No traffic | – | – |

## Dashboards (Grafana)

| Dashboard | Panels | Answers |
|---|---|---|
| SLO | Availability over 30 days; error budget left; burn rate (1 h, 6 h); share of requests within 300 ms over 30 days | Is the promise kept this month? |
| Traffic | Requests per minute; 5xx split by ALB and app; p95 latency per minute | What is happening now? |
| Canary | Error rate and share within 300 ms, per version | Is the new version worse than the old one? |

## Sentry

The app's Sentry SDK sends exceptions to a project identified by its DSN (the
project's key). The DSN only allows sending new events, so it is
configuration, not a secret
([Sentry](https://docs.sentry.io/concepts/key-terms/dsn-explainer/)); if
abused, it is rotated.

## Stubs and next steps

- Deploy YACE, the OTel Collector, VictoriaMetrics, vmalert, Alertmanager and
  Grafana as pinned GitOps add-ons.
- Instrument the app: OTel SDK with the 0.3 s bucket, and the Sentry SDK.
- SLO2 recording rules on `TC(:0.3)`. Not run, since there is no ALB.
- Switch the canary to the SLO template.
- Alert when YACE stops reporting: missing metrics currently read as no
  traffic.
- The SRE workbook's "ticket" row (1× over 3 days), for slow budget spend.
- Grafana dashboards kept as code.

## Verification

| Check | Result |
|---|---|
| `promtool check rules` / `promtool test rules` (3.17.0) | 14 rules; 8 scenarios pass; 6 deliberately broken copies of the rules all caught |
| `./scripts/check-gitops.sh` | SLO template valid against the pinned Rollouts schema; with the Rollout switched to it, 44/44 resources valid |
