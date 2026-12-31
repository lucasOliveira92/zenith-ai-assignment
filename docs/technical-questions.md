# Technical questions

Conceptual answers: there is no cluster. Where it fits, each ties back to
this repository's setup.

## Q1: external hostnames fail, in-cluster names work

If in-cluster names work and DNS is ruled out, the pod itself is fine: what
fails is the way out. In-cluster traffic never leaves the VPC; external
traffic has to go through the node, the subnet's route, a NAT gateway and out
to the internet. Something on that path is blocking it.

Some of the possible suspects:

- **A policy on the pod.** A Kubernetes network policy, or a security group
  attached to the pod, that only allows traffic inside the cluster. Typical
  when only some pods or namespaces are affected.
- **The subnet's way out.** No route to a NAT gateway, a failed NAT gateway,
  or a network ACL blocking the traffic. Affects everything in that subnet.
- **An egress firewall or proxy** that only allows approved destinations.

To narrow it down, I'd try the same request from the node and from a pod in
another zone. Node fails too: it's the subnet or beyond. Only one zone fails:
that zone's NAT gateway. Only this pod fails: a policy on the pod.
## Q2: overlapping network ranges

Overlap means two networks use some of the same private addresses: for
example, if prod had reused staging's `10.10.0.0/16` instead of getting
`10.20.0.0/16`. Nothing breaks while they're separate. The problem comes when
they need to talk: an address could be on either side, so traffic can't be
routed, and AWS won't connect (peer) them at all.

Options, cheapest first:

- **Prevent it.** Give every network its own range from the start. Free.
- **Renumber one side.** A network's range can't be changed in place, so this
  means moving: build the network again with a free range and migrate onto it.
  No running cost, but real effort.
- **Connect only the services needed.** With AWS PrivateLink, one side reaches
  specific services without the two networks being joined, so the overlap
  doesn't matter. Small running cost.
- **Translate addresses.** A NAT in between makes each side appear under a
  different, non-clashing range. Works for whole networks, but it's the most
  complex and has ongoing cost.

Most cost-effective: prevention. After that, renumber if you can, PrivateLink
for a few services, translation as a last resort. Staging and prod here were
kept distinct from the start.

## Q3: rollback after a migration added a NOT NULL column

A release has a bug and needs rolling back, but it also ran a migration that
added a NOT NULL column. The old version doesn't know that column, so its
writes leave it empty and the database rejects them. Rolling back only the
code means every order the old version tries to save is rejected; rolling
back the database loses the orders written since.

To roll back safely:

1. Relax the column first: give it a default, or make it optional again.
2. Roll back the code. The old version works again.

To avoid it, change the schema in steps, one release each:

1. Add the column as optional.
2. Release code that fills it, and fill the existing rows.
3. Only then make it required.

That way the database always works with the previous version, so a rollback
only changes the image, never the database.

## Q4: logging architecture

Shipping logs straight from each pod to the log server ties the app to the
logging system:

- Every app needs the server's address, credentials and a logging library.
- If the server is slow or down, the app either waits (and slows checkout) or
  drops logs.
- Logs not yet sent are lost when a pod crashes, which is exactly when they
  matter.
- Changing the log backend means changing and redeploying every app.

The usual setup instead: apps just write to standard output, and an agent on
each node collects those logs, adds the pod and namespace, buffers them and
sends them on. The app knows nothing about where logs go.

An aggregator (a central tier between the node agents and the backend) helps
at scale: many nodes, high volume, or several backends, where it takes
processing off the app nodes and keeps one buffer and one set of credentials.
Node agents can already filter, drop noise and remove sensitive data, so for a
small cluster with one backend it can be skipped.

## Q5: Cluster Autoscaler alongside Karpenter

Karpenter can't run on the nodes it manages, so there is always a small node
group it doesn't control. If that group needs to grow and shrink, Cluster
Autoscaler is the tool for it. The two must never manage the same nodes, or
they work against each other.

Other reasons to keep Cluster Autoscaler:

- **Other clouds or on-premises.** Karpenter is fully supported on AWS and
  Azure; on most others (GCP included) it is community-maintained. Cluster
  Autoscaler is the established choice everywhere, and one tool across every
  platform can matter more than the best tool on one.
- **Maturity.** Cluster Autoscaler has been around much longer; AWS still
  calls Karpenter relatively new.

Karpenter is a poor fit when:

- **The load is steady.** Fixed node groups are simpler and do the job.
- **Pods hate being moved.** Karpenter keeps repacking pods onto fewer, cheaper
  nodes. Long batch jobs, stateful apps, or anything without a disruption
  budget suffer unless that is tuned or turned off.
- **The cluster is tiny.** Another controller to run and understand, for
  little gain.

Here: Karpenter for the app nodes (spiky checkout traffic), and a fixed system
node group that nothing scales, so Cluster Autoscaler isn't needed.

## Q6: staging on a second cloud

The three biggest changes:

1. **Infrastructure code.** The Terraform modules are AWS-specific (network,
   cluster, IAM, registry); they need equivalents for the new cloud, with
   their own state.
2. **Identity and secrets.** CI's GitHub OIDC trust and the pods' AWS roles
   move to the new cloud's identity system; External Secrets points at its
   secret store instead of AWS Secrets Manager.
3. **Ingress and canary.** The ALB, its controller and the ALB-based canary
   routing are AWS-only; they're replaced by the new cloud's load balancer and
   a matching traffic-splitting setup.

Kept identical: the same image (promoted by digest), the Kubernetes manifests,
Argo CD and the promotion flow with its gates, Cloudflare in front (only the
origin changes) and the SLOs and alerts. The platform underneath differs;
what ships, and how, stays the same.
