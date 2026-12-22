# Terraform Learnings (Local AWS with Floci)

Hands-on Terraform stacks running locally against [Floci](https://floci.io/floci/) on **macOS Apple Silicon (M1) with OrbStack**.

> [!NOTE]
> **Floci Configuration:** Floci runs locally via [`docker-compose.yml`](./docker-compose.yml) with environment variables tuned for local AWS emulation on macOS M1 / OrbStack. All Floci-specific configuration details, port mapping rules, and documented OrbStack caveats live in **[`README-floci.md`](./README-floci.md)**.

## Repository Structure

| Path | Purpose |
|---|---|
| [`docker-compose.yml`](./docker-compose.yml) | Shared local Floci AWS emulator (`http://127.0.0.1:4566`) |
| [`README-floci.md`](./README-floci.md) | Floci configuration details, port mapping rules, and macOS M1 / OrbStack notes |
| [`ec2/`](./ec2/README.md) | EC2 + PostgreSQL stack (see [`ec2/README.md`](./ec2/README.md) for architecture, variables, usage, and connection commands) |

## Prerequisites

- [OrbStack](https://orbstack.dev/) running on macOS (Apple Silicon M1/M2/M3/M4)
- Docker Compose v2 (`docker compose`)
- Terraform `>= 1.5.0` (tested with `v1.17.2`)

## General Usage

### 1. Start Floci

From the repository root:

```bash
docker compose up -d
```

See [`README-floci.md`](./README-floci.md) before changing `ports:` or `environment:` in `docker-compose.yml`.

### 2. Run a Terraform Stack

Enter the stack directory (for example, [`ec2/`](./ec2/README.md)) and follow its README:

```bash
cd ec2
terraform init
terraform plan
terraform apply
```

### 3. Teardown

Destroy resources from inside the stack directory:

```bash
terraform destroy
```

Stop Floci from the repository root (preserves persisted state in `./.floci`):

```bash
cd ..
docker compose down
```
