# EC2 + PostgreSQL (Terraform on Floci)

Terraform stack that provisions a Docker-backed **EC2 instance** (`ami-ubuntu2404-arm64` on `t4g.small`) in a dedicated VPC (`10.20.0.0/16`) inside Floci, opens TCP `22` (SSH) and `5432` (PostgreSQL), generates an ED25519 SSH key pair, and bootstraps **PostgreSQL** via `UserData` without requiring `systemd`.

> [!NOTE]
> **Floci Configuration:** For `docker-compose.yml` environment variables, port-publishing mechanics, and macOS Apple Silicon (M1) / OrbStack caveats, see [`../README-floci.md`](../README-floci.md).

## Files

| Path | Purpose |
|---|---|
| [`provider.tf`](./provider.tf) | `hashicorp/aws ~> 6.0`, `tls ~> 4.0`, and `local ~> 2.5` pointed at `http://localhost:4566` |
| [`variables.tf`](./variables.tf) | Input variables for networking, `arm64` AMI/instance type, SSH key, and PostgreSQL bootstrap |
| [`main.tf`](./main.tf) | VPC, IGW, public subnet, route table, security group (`22`, `5432`), ED25519 key pair, and `aws_instance.postgres` |
| [`outputs.tf`](./outputs.tf) | Resource IDs, IPs, SSH key path, and helper commands for logs, ports, and `psql` |
| [`scripts/user-data-postgres.sh.tftpl`](./scripts/user-data-postgres.sh.tftpl) | Non-`systemd` bootstrap script installing PostgreSQL, configuring `listen_addresses = '*'`, `pg_hba.conf`, and creating the database/user |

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

```bash
eval "$(terraform output -raw discover_ports_command)"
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

### 6. SSH into the Instance

```bash
ssh -i .ssh/floci-ec2-postgres.pem -p <SSH_HOST_PORT_2200_2299> root@127.0.0.1
```

(Under OrbStack you can also connect to port `22` directly on `$(terraform output -raw instance_private_ip)`.)

### 7. Destroy

```bash
terraform destroy
```

To also stop Floci afterwards:

```bash
docker compose -f ../docker-compose.yml down
```
