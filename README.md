# Local EC2 + PostgreSQL with Terraform & Floci (macOS M1 / OrbStack)

Terraform configuration that launches a Docker-backed **EC2 instance** inside [Floci](https://floci.io/floci/) on **macOS Apple Silicon (M1) with OrbStack**, and bootstraps **PostgreSQL** on top of it via `UserData` (without requiring `systemd`).

> [!NOTE]
> **Floci Configuration:** Floci runs locally via [`docker-compose.yml`](./docker-compose.yml) with environment variables tuned for real Docker-backed EC2 execution, host port forwarding, and macOS M1 / OrbStack networking behavior. All Floci-specific configuration details, port mapping rules, and documented OrbStack caveats live in **[`README-floci.md`](./README-floci.md)**.

## Repository Layout

| Path | Purpose |
|---|---|
| [`docker-compose.yml`](./docker-compose.yml) | Runs Floci (`floci-terraform`) with EC2 Docker-backed execution enabled |
| [`ec2/README.md`](./ec2/README.md) | Documentation for the EC2 + PostgreSQL Terraform stack (variables, outputs, usage) |
| [`ec2/provider.tf`](./ec2/provider.tf) | Terraform providers (`hashicorp/aws ~> 6.0`, `tls`, `local`) pointed at Floci (`http://localhost:4566`) |
| [`ec2/variables.tf`](./ec2/variables.tf) | Input variables (region, VPC CIDRs, `arm64` AMI/instance type, PostgreSQL credentials) |
| [`ec2/main.tf`](./ec2/main.tf) | VPC, subnet, IGW, route table, security group (`22`, `5432`), ED25519 key pair, and `aws_instance` |
| [`ec2/outputs.tf`](./ec2/outputs.tf) | Instance metadata and ready-to-run discovery / connection commands |
| [`ec2/scripts/user-data-postgres.sh.tftpl`](./ec2/scripts/user-data-postgres.sh.tftpl) | Non-`systemd` bootstrap script that installs, configures, and starts PostgreSQL |
| [`README-floci.md`](./README-floci.md) | Detailed Floci configuration reference & macOS M1 / OrbStack EC2 caveats |

## Architecture Overview

- **Compute:** `ami-ubuntu2404-arm64` + `t4g.small` (Graviton2 `arm64`, 2 vCPU / 2 GiB RAM) so the container runs natively on M1 without x86 emulation and satisfies Floci's AMI/instance-type architecture check.
- **Networking:** Dedicated VPC (`10.20.0.0/16`) and public subnet (`10.20.1.0/24`) chosen to avoid colliding with Docker's `172.17.0.0/16` and Floci's default VPC `172.31.0.0/16`.
- **Security Group:** Inline ingress rules for TCP `22` (SSH) and TCP `5432` (PostgreSQL). Floci automatically publishes SSH on `127.0.0.1:2200–2299` and spawns an `alpine/socat` sidecar forwarding PostgreSQL on `127.0.0.1:30000–30999`.
- **PostgreSQL Bootstrap:** Installs PostgreSQL via `apt-get` (with `DPkg::Lock::Timeout=120`), sets `listen_addresses = '*'`, adds `scram-sha-256` entries in `pg_hba.conf`, starts the cluster using `pg_ctlcluster` (because default Floci EC2 containers run `tail -f /dev/null` as PID 1 instead of `systemd`), and creates `appdb` / `appuser`.

## Prerequisites

- [OrbStack](https://orbstack.dev/) running on macOS (Apple Silicon M1/M2/M3/M4)
- Docker Compose v2 (`docker compose`)
- Terraform `>= 1.5.0` (tested with `v1.17.2`)
- Optional: `psql` client (or use the cached `postgres:17-alpine` Docker image shown below)

## Quick Start

### 1. Start Floci

```bash
docker compose up -d
```

See [`README-floci.md`](./README-floci.md) before changing `ports:` or `environment:` in `docker-compose.yml`.

For full EC2 + PostgreSQL input variables, outputs, overrides, and troubleshooting, see [`ec2/README.md`](./ec2/README.md).

### 2. Initialize and Apply Terraform

```bash
cd ec2
terraform init
terraform plan
terraform apply
```

To override the default local database password (`localdevpassword`), pass `TF_VAR_db_password`:

```bash
TF_VAR_db_password='my-local-password' terraform apply
```

### 3. Wait for PostgreSQL Bootstrap (`UserData`)

`UserData` runs asynchronously right after the EC2 container starts and typically takes ~20–40 seconds to install PostgreSQL. Inspect its log with:

```bash
eval "$(terraform output -raw check_bootstrap_log_command)"
```

Look for the final line:

```text
PostgreSQL <version> is ready with database 'appdb' and user 'appuser'.
```

### 4. Discover Published Host Ports

Floci dynamically allocates SSH (`2200–2299`) and Security Group `socat` (`30000–30999`) ports on `127.0.0.1`:

```bash
eval "$(terraform output -raw discover_ports_command)"
```

Or check `floci-terraform` logs directly:

```bash
docker logs floci-terraform 2>&1 | grep "Published EC2 instance"
```

### 5. Connect to PostgreSQL

**Option A — Loopback `socat` host port (portable across Docker Desktop & OrbStack):**

```bash
PGPASSWORD='localdevpassword' psql \
  "host=127.0.0.1 port=<SOCAT_HOST_PORT_30000_30999> dbname=appdb user=appuser"
```

**Option B — OrbStack direct container IP routing (no port translation needed):**

```bash
PGPASSWORD='localdevpassword' psql \
  "host=$(terraform output -raw instance_private_ip) port=5432 dbname=appdb user=appuser"
```

**Without `psql` installed on macOS (using Docker):**

```bash
docker run --rm -it -e PGPASSWORD='localdevpassword' postgres:17-alpine \
  psql -h host.docker.internal -p <SOCAT_HOST_PORT_30000_30999> -U appuser -d appdb
```

### 6. SSH into the EC2 Instance

Terraform generates an ED25519 private key at `.ssh/floci-ec2-postgres.pem` (gitignored) unless `var.ssh_public_key` is set:

```bash
ssh -i .ssh/floci-ec2-postgres.pem -p <SSH_HOST_PORT_2200_2299> root@127.0.0.1
```

*(Path is relative to `ec2/`, i.e. `ec2/.ssh/floci-ec2-postgres.pem` from the repo root.)*

(On OrbStack you can also reach port `22` directly on `$(terraform output -raw instance_private_ip)`.)

## Teardown

Destroy the Terraform-managed EC2 instance and VPC (from `ec2/`):

```bash
terraform destroy
```

Stop Floci from the repository root (preserves persisted state in `./.floci`):

```bash
cd ..
docker compose down
```
