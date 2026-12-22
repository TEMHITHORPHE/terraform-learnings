# EC2 + PostgreSQL (Terraform on Floci)

Terraform stack that provisions a Docker-backed **EC2 instance** (`ami-ubuntu2404-arm64` on `t4g.small`) in a dedicated VPC (`10.20.0.0/16`) inside Floci, opens TCP `22` (SSH) and `5432` (PostgreSQL), generates an ED25519 SSH key pair, and bootstraps **PostgreSQL** via `UserData` without requiring `systemd`.

> [!NOTE]
> **Floci Configuration:** For `docker-compose.yml` environment variables, port-publishing mechanics, and macOS Apple Silicon (M1) / OrbStack caveats, see [`../README-floci.md`](../README-floci.md).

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

## Files

| Path | Purpose |
|---|---|
| [`provider.tf`](./provider.tf) | `hashicorp/aws ~> 6.0`, `tls ~> 4.0`, and `local ~> 2.5` pointed at `http://localhost:4566` |
| [`variables.tf`](./variables.tf) | Input variables for networking, `arm64` AMI/instance type, SSH key, and PostgreSQL bootstrap |
| [`main.tf`](./main.tf) | VPC, IGW, public subnet, route table, security group (`22`, `5432`), ED25519 key pair, and `aws_instance.postgres` |
| [`outputs.tf`](./outputs.tf) | Resource IDs, IPs, SSH key path, and helper commands for logs, ports, and `psql` |
| [`scripts/user-data-postgres.sh.tftpl`](./scripts/user-data-postgres.sh.tftpl) | Non-`systemd` bootstrap script installing PostgreSQL, configuring `listen_addresses = '*'`, `pg_hba.conf`, and creating the database/user |
| [`scripts/import-sql.sh`](./scripts/import-sql.sh) | Standalone script to stream `.sql` or `.sql.gz` dumps into PostgreSQL over TCP (uses local `psql` or Docker `postgres:17-alpine`) |

## Key Input Variables

| Variable | Default | Description |
|---|---|---|
| `floci_endpoint` | `http://localhost:4566` | Local Floci API endpoint |
| `aws_region` | `us-east-1` | Target AWS region in Floci |
| `project_name` | `floci-pg` | Prefix for resource names and tags |
| `vpc_cidr` | `10.20.0.0/16` | VPC CIDR (avoids Docker `172.17.0.0/16` and Floci default `172.31.0.0/16`) |
| `public_subnet_cidr` | `10.20.1.0/24` | Public subnet CIDR |
| `ami_id` | `ami-ubuntu2404-arm64` | Floci `arm64` Ubuntu 24.04 catalog AMI (native on M1) |
| `instance_type` | `t4g.small` | Graviton2 `arm64` instance type (2 vCPU / 2 GiB RAM) matching `ami_id` |
| `ssh_public_key` | `""` | Optional SSH public key; when empty, generates `.ssh/floci-ec2-postgres.pem` |
| `allowed_postgres_cidr` | `0.0.0.0/0` | Ingress CIDR for TCP `5432` (host binding stays on `127.0.0.1` via Compose) |
| `bootstrap_postgres` | `true` | Toggle PostgreSQL installation & startup via `UserData` |
| `db_name` | `appdb` | Database name created during bootstrap |
| `db_user` | `appuser` | Login role created during bootstrap |
| `db_password` | `localdevpassword` | Password for `db_user` (`sensitive = true`) |

## Outputs

| Output | Description |
|---|---|
| `vpc_id` / `subnet_id` / `security_group_id` | IDs of created networking resources |
| `instance_id` | EC2 instance ID |
| `instance_private_ip` | Private IP (directly reachable from macOS under OrbStack) |
| `instance_public_ip` | Reported public IP (`127.0.0.1` with `FLOCI_SERVICES_EC2_CONTAINER_IPS_ROUTABLE=false`) |
| `ssh_private_key_path` | Path to generated `.ssh/floci-ec2-postgres.pem` (or `null` if `ssh_public_key` was supplied) |
| `discover_ports_command` | Command to find host-published SSH (`2200–2299`) and PostgreSQL `socat` (`30000–30999`) ports |
| `check_bootstrap_log_command` | Command to view `/var/log/cloud-init-output.log` inside the container |
| `orbstack_direct_psql_example` | Example `psql` command via OrbStack direct container IP routing |
| `host_forwarded_psql_example` | Example `psql` command via loopback `socat` port |
| `import_sql_command` | Command to import a `.sql` or `.sql.gz` dump into PostgreSQL using `scripts/import-sql.sh` |

## Usage

### 1. Ensure Floci Is Running

From the repository root:

```bash
docker compose -f ../docker-compose.yml up -d
```

### 2. Initialize and Apply (from `ec2/`)

```bash
terraform init
terraform plan
terraform apply
```

Common overrides:

```bash
# Custom database password
TF_VAR_db_password='my-local-password' terraform apply

# Launch bare EC2 instance without installing PostgreSQL
terraform apply -var="bootstrap_postgres=false"
```

### 3. Check PostgreSQL Bootstrap Progress

`UserData` runs asynchronously after container startup (~20–40s). Because default Floci EC2 containers run `tail -f /dev/null` as PID 1 instead of `systemd`, [`scripts/user-data-postgres.sh.tftpl`](./scripts/user-data-postgres.sh.tftpl) uses `pg_ctlcluster` with detached stdio.

```bash
eval "$(terraform output -raw check_bootstrap_log_command)"
```

Wait for:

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

**Via Floci's loopback `socat` host port (`30000–30999`):**

```bash
PGPASSWORD='localdevpassword' psql \
  "host=127.0.0.1 port=<SOCAT_HOST_PORT_30000_30999> dbname=appdb user=appuser"
```

**Via OrbStack direct container IP routing (`5432`):**

```bash
PGPASSWORD='localdevpassword' psql \
  "host=$(terraform output -raw instance_private_ip) port=5432 dbname=appdb user=appuser"
```

**Via Docker (if `psql` is not installed on macOS):**

```bash
docker run --rm -it -e PGPASSWORD='localdevpassword' postgres:17-alpine \
  psql -h host.docker.internal -p <SOCAT_HOST_PORT_30000_30999> -U appuser -d appdb
```

### 6. Import Sample / Custom `.sql` Data

Keep Terraform focused on infrastructure and stream any `.sql` or `.sql.gz` dump into PostgreSQL afterwards with [`scripts/import-sql.sh`](./scripts/import-sql.sh). It automatically reads `instance_id` from `terraform output`, waits for PostgreSQL and Floci's `socat` forwarder if `UserData` is still finishing, and uses local `psql` (or `docker run --rm -i postgres:17-alpine psql` if `psql` is not installed). Because it connects directly as `appuser`, imported tables belong to `appuser` automatically — and swapping data never rebuilds EC2.

```bash
# Default: imports ec2/b2b_invoices.sql (gitignored via *.sql)
./scripts/import-sql.sh

# Import a custom .sql or .sql.gz dump
./scripts/import-sql.sh /path/to/custom_dump.sql

# Drop & recreate schema 'public' before reloading (fast ~3-5s reset)
./scripts/import-sql.sh --reset ./b2b_invoices.sql
```

Override defaults with standard PostgreSQL environment variables when needed: `PGHOST`, `PGPORT`, `PGDATABASE` (`appdb`), `PGUSER` (`appuser`), `PGPASSWORD` (`localdevpassword`), or `POSTGRES_CLIENT_IMAGE` (`postgres:17-alpine`).

### 7. SSH into the Instance

Terraform generates an ED25519 private key inside `ec2/.ssh/floci-ec2-postgres.pem` (gitignored) unless `var.ssh_public_key` is set:

```bash
ssh -i .ssh/floci-ec2-postgres.pem -p <SSH_HOST_PORT_2200_2299> root@127.0.0.1
```

*(Path is relative to `ec2/`, i.e. `ec2/.ssh/floci-ec2-postgres.pem` from the repo root.)*

(Under OrbStack you can also connect to port `22` directly on `$(terraform output -raw instance_private_ip)`.)

### 8. Destroy

```bash
terraform destroy
```

To also stop Floci afterwards:

```bash
docker compose -f ../docker-compose.yml down
```
