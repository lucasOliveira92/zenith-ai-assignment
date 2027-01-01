# Part 3 — Debugging the staging pipeline

## The three errors

| # | Step | Error | Verdict |
|---|---|---|---|
| A | `docker build -t $ECR_REGISTRY/$ECR_REPO:$IMAGE_TAG .` | `open Dockerfile: no such file or directory` | **Root cause 1** |
| B | `trivy image --exit-code 1 --severity HIGH,CRITICAL …` | `image not found in local store` | **Consequence of A** |
| C | `aws ecr get-login-password … \| docker login …` | `The security token included in the request is expired` | **Root cause 2**, independent of A and B |

By default a step runs only when "all previous steps have succeeded"
([expressions](https://docs.github.com/en/actions/reference/workflows-and-actions/expressions)).
All three blocks appearing in one run means the failing workflow likely had
`continue-on-error` or `if: always()` on these steps, which hides the first
real failure. The corrected section has neither.

## Root cause 1: the Dockerfile is not in the build context

With no `-f`, Docker uses "a file named `Dockerfile` at the root of the
build context" ([docker build](https://docs.docker.com/reference/cli/docker/buildx/build/)).
The context `.` had none. That likely happens for one of three reasons, and
the error is the same for all three (reproduced with Docker 29.10.2):

| Likely reason | Workspace | `docker build … .` |
|---|---|---|
| No `actions/checkout` step: the runner's workspace is empty. The action "checks-out your repository under `$GITHUB_WORKSPACE`, so your workflow can access it" ([actions/checkout](https://github.com/actions/checkout)). | empty | `open Dockerfile: no such file or directory` |
| Wrong context or working directory (Dockerfile in a subdirectory, a step's `working-directory`, or checkout `path:`) | `app/Dockerfile`, build run from the root | same |
| No Dockerfile committed | `app/main.py` only | same |

Docker 29 prefixes the message with `failed to build:`; the rest matches the
brief.

**Fix:** check out the repository first, and name the Dockerfile and context
explicitly (`-f app/Dockerfile app`) instead of relying on `.`. The
Dockerfile is committed with the demo service in Part 4.

**First check in the real run log:** whether a "Run actions/checkout" step
appears before the build. If it does, check the context and working
directory; if those are right, the Dockerfile is not in the repository.

## Consequence: Trivy finds no image

Trivy looks "in the local Docker Engine, then Containerd, Podman, and
finally container registry"
([Trivy](https://trivy.dev/latest/docs/target/container_image/)). The build
produced no image and none was ever pushed, so no source has it.
Reproduced with Trivy 0.77.0 against the tag that was never built: exit 1,
`FATAL … No such image` (the wording differs from the brief's Trivy
version; the failure is the same). After a successful build, the same
command finds the image and exits 0. No change to the Trivy step is needed.

## Root cause 2: expired AWS credentials

`get-login-password` calls ECR with the job's AWS credentials, and those had
expired: "After temporary credentials expire, any calls that you make with
those credentials will fail … [they] cannot be extended"
([IAM temporary credentials](https://docs.aws.amazon.com/IAM/latest/UserGuide/id_credentials_temp_use-resources.html)).
The ECR login token itself lasts 12 hours
([ECR authentication](https://docs.aws.amazon.com/AmazonECR/latest/userguide/registry_auth.html)),
so it is not what expired. Likely a session token stored as a repository
secret, or credentials requested early in a job that outlived them.

**Fix:** GitHub OIDC. The job requests new credentials for the CI role
(`ci_role_arn`, `envs/shared`) on every run, right before they are used; no
AWS keys are stored. "OIDC is recommended because it provides temporary
credentials"; the session lasts 1 hour by default
([configure-aws-credentials](https://github.com/aws-actions/configure-aws-credentials)).
The login itself moves to AWS's
[`amazon-ecr-login`](https://github.com/aws-actions/amazon-ecr-login), which
masks the password in logs and outputs the registry URL. The CI role already
grants `ecr:GetAuthorizationToken` and push (`modules/github-oidc`).

## Dependency, and why the wrong order fails

- **B depends on A.** Fix the build and B passes without touching the Trivy
  step.
- **Fixing B first fails.** Pointing Trivy at the registry
  (`--image-src remote`) needs ECR credentials, which have expired (C), and
  the image was never pushed. Making it pass means pushing before scanning:
  an unscanned image in ECR, and with immutable tags that tag can never be
  replaced.
- **Fixing C first can't be confirmed.** Without `continue-on-error`, the run
  stops at A, so the login step is never reached.
- **Right order:** A (checkout, explicit context) → B passes unchanged → C
  (OIDC). Nothing is pushed unless the scan passes.

## Corrected workflow section

```yaml
permissions:
  contents: read
  id-token: write # FIX C: lets the job request a GitHub OIDC token

jobs:
  build:
    # Pinned label, not ubuntu-latest. arm64: the EKS nodes are Graviton.
    runs-on: ubuntu-24.04-arm
    # No `environment:` on this job: it changes the OIDC subject claim, and
    # the CI role trusts only refs/heads/main and refs/tags/v*.
    env:
      AWS_REGION: eu-west-1
      ECR_REPO: checkout-api
      IMAGE_TAG: ${{ github.sha }}
    steps:
      # FIX A: without checkout the workspace is empty.
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1

      # FIX A: explicit Dockerfile and context, not ".".
      - name: Build
        run: docker build -t "$ECR_REPO:$IMAGE_TAG" -f app/Dockerfile app

      # Release gate: fails on HIGH/CRITICAL. --image-src docker scans the
      # image just built, never a registry copy. Trivy is installed as in
      # the original workflow (not shown in the brief).
      - name: Scan
        run: trivy image --image-src docker --exit-code 1 --severity HIGH,CRITICAL "$ECR_REPO:$IMAGE_TAG"

      # FIX C: short-lived credentials via OIDC, requested only after the
      # scan passed. No stored AWS keys or session tokens.
      - uses: aws-actions/configure-aws-credentials@789683517d297d8e6dae7a179e3ab5483a61a739 # v6.3.3
        with:
          role-to-assume: ${{ vars.AWS_CI_ROLE_ARN }} # terraform output ci_role_arn (envs/shared); not a secret
          aws-region: ${{ env.AWS_REGION }}

      # Replaces the get-login-password | docker login pipe.
      - id: ecr
        uses: aws-actions/amazon-ecr-login@4e2d8e39d7a39068ab482ed3757ebcfbe06f5e47 # v2.2.1

      - name: Push
        env:
          ECR_REGISTRY: ${{ steps.ecr.outputs.registry }}
        run: |
          docker tag "$ECR_REPO:$IMAGE_TAG" "$ECR_REGISTRY/$ECR_REPO:$IMAGE_TAG"
          docker push "$ECR_REGISTRY/$ECR_REPO:$IMAGE_TAG"
```

Checked with actionlint 1.7.12 (the section wrapped in a minimal workflow
with `on: push`): no findings. Actions are pinned to full commit SHAs
(release tag in the comment). The full
workflow, with semver tags and tests, is Part 4's `.github/workflows/ci.yml`.
