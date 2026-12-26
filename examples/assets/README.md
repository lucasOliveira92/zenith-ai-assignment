# examples/assets: offline plan harness for `modules/assets`

Root module used only to run `terraform validate` / `terraform plan` on
`modules/assets` without an AWS account.

## Stubs (disclosed)

| Stub | Value | Why |
|---|---|---|
| AWS credentials | `AKIAEXAMPLESTUB00000` / `stub-secret-not-real` | `plan` needs a configured provider; no API call is made |
| `skip_credentials_validation`, `skip_requesting_account_id`, `skip_metadata_api_check` | `true` | Stops the provider from calling STS/IMDS during `plan` |
| Account ID in the OIDC provider ARN | `111111111111` | Placeholder; no real EKS cluster |
| `access_log_bucket` | `zenith-staging-access-logs-example` | Assumed to exist; created by the environment in Part 2 |

`terraform apply` would fail by design. The real roots are `envs/staging`
and `envs/prod` (Part 2).

## Usage

```sh
cd examples/assets
terraform init
terraform validate
terraform plan -no-color | tee ../../docs/plans/part-1-assets.plan.txt
```
