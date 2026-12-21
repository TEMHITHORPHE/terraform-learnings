# Floci Configuration & macOS M1 (OrbStack) EC2 Guide

Dedicated reference for how [Floci](https://floci.io/floci/) is configured in [`docker-compose.yml`](./docker-compose.yml) and the **macOS Apple Silicon (M1) + OrbStack** issues documented in the [Floci EC2 service docs](https://floci.io/floci/services/ec2/).

For the Terraform workflow, PostgreSQL bootstrap script, and connection commands, see [`README.md`](./README.md).

---

## 1. `docker-compose.yml` Configuration Reference

Floci is configured exclusively via `FLOCI_*` environment variables when running the published Docker image (`floci/floci:latest`).

| Variable | Value in this repo | Default | Purpose |
|---|---|---|---|
| `FLOCI_DEFAULT_REGION` | `us-east-1` | `us-east-1` | Default AWS region used in ARNs and responses |
| `FLOCI_STORAGE_MODE` | `hybrid` | `memory` | Fast in-memory state with async disk persistence under `./.floci` (`/app/data`) |
| `FLOCI_SERVICES_EC2_ENABLED` | `true` | `true` | Enable the EC2 service |
| `FLOCI_SERVICES_EC2_MOCK` | `false` | `false` | Launch **real Docker containers** on `RunInstances` instead of metadata-only mocks |
| `FLOCI_SERVICES_EC2_CONTAINER_IPS_ROUTABLE` | `false` | auto-detect | Explicitly report `127.0.0.1` as `PublicIpAddress` when Floci itself runs inside Docker (see [section 3.5](#35-container-ip-routability-when-floci-runs-in-docker)) |
| `FLOCI_SERVICES_EC2_PUBLISH_SECURITY_GROUP_PORTS` | `true` | `true` | Spawn `alpine/socat` sidecars to publish CIDR-sourced TCP ingress rules (e.g. PostgreSQL `5432`) on the host |
| `FLOCI_SERVICES_EC2_APP_PORT_RANGE_START` / `_END` | `30000` / `30999` | `30000` / `30999` | Host port range for published app ports (`socat` sidecars) |
| `FLOCI_SERVICES_EC2_SSH_PORT_RANGE_START` / `_END` | `2200` / `2299` | `2200` / `2299` | Host port range for EC2 SSH (`22`) |
| `FLOCI_SERVICES_EC2_VPC_NETWORKS_ENABLED` | `true` | `true` | Back each VPC with a dedicated Docker bridge network |
| `FLOCI_SERVICES_EC2_ALLOW_PRIVILEGED_INSTANCES` | `false` | `false` | Keep EC2 instance containers unprivileged by default (see [sections 3.3](#33-non-systemd-default-runtime-vs-systemd-guests-on-orbstack) and [3.4](#34-ebs-data-volumes-devxvdf-vs-unprivileged-containers)) |
| `FLOCI_SERVICES_EC2_INSTANCE_RESOURCE_LIMITS` | `true` | `true` | Bound EC2 containers to the vCPU/RAM defined in Floci's instance-type catalog (set `false` to ignore limits locally) |

### Volume Mounts

- `./.floci:/app/data` — Persists Floci's emulated state across container restarts.
- `/var/run/docker.sock:/var/run/docker.sock` — **Required** so Floci can spawn and manage real EC2 instance containers, `alpine/socat` port-forwarding sidecars, VPC networks, and helper containers.

> [!IMPORTANT]
> The mounted Docker socket grants root-equivalent access to the OrbStack Linux VM daemon. Keep port `4566` bound strictly to `127.0.0.1` (`"127.0.0.1:4566:4566"`).

---

## 2. Critical Port Mapping Rule (`ports:` in `docker-compose.yml`)

Do **not** map `2200-2299` or `30000-30999` under `ports:` on the `floci` service in `docker-compose.yml`.

Floci uses two different port-exposure patterns:

| Pattern | Services | Where the port binds | `docker-compose.yml` mapping needed? |
|---|---|---|---|
| **Proxy-in-Floci** | ElastiCache (`6379–6399`), MemoryDB (`6400–6419`), RDS (`7001–7099`), Neptune (`8182–8282`), MWAA (`8700–8799`), OpenSearch FGAC (`9500–9599`) | Inside the `floci` container | **Yes** |
| **Direct container binding** | **EC2 SSH (`2200–2299`)**, **EC2 SG app ports (`30000–30999`)**, EKS (`6500–6599`), OpenSearch (`9400–9499`), Amazon MQ (`5672–5699`, `15672–15699`) | Directly on the host by Docker for the spawned container / `socat` sidecar | **No** (mapping them on `floci` would conflict!) |

### How loopback binding propagates

Because `docker-compose.yml` publishes Floci's API on `"127.0.0.1:4566:4566"` (loopback only), Floci automatically restricts all directly bound ports it creates — including EC2 SSH (`2200–2299`) and `socat` app forwards (`30000–30999`) — to `127.0.0.1` as well. Changing it to `"4566:4566"` would widen spawned ports to all interfaces. (Override explicitly with `FLOCI_DOCKER_PUBLISHED_PORT_BIND_ADDRESS` if ever needed.)

### IMDS Port (`9169`)

The EC2 Instance Metadata Service (IMDS) runs on port `9169` inside Floci and is proxied to `169.254.169.254` inside each EC2 container via a helper container. You only need to publish `9169:9169` if you run EC2 containers outside the default Docker networking setup.

---

## 3. macOS Apple Silicon (M1) + OrbStack Issues & Caveats

All items below come from Floci's [EC2 service documentation](https://floci.io/floci/services/ec2/), [Docker configuration docs](https://floci.io/floci/configuration/docker/), and [Ports reference](https://floci.io/floci/configuration/ports/).

### 3.1 AMI & Instance Type Architecture Enforcement (`arm64` vs `x86_64`)

`RunInstances` enforces AWS architecture matching and fails with `InvalidParameterValue` if an `x86_64` AMI is paired with an `arm64` (Graviton) instance type (or vice versa).

On **Apple Silicon M1**, prefer native `arm64` pairs to avoid Rosetta/QEMU overhead:

- **Default in this repo:** `ami-ubuntu2404-arm64` (alias `ami-ubuntu2404`) + `t4g.small` (2 vCPU, 2 GiB RAM)
- **Other `arm64` catalog AMIs:** `ami-amazonlinux2023-arm64`, `ami-ubuntu2404-cloud-arm64` (`systemd`, see 3.3)
- **Other `arm64` instance types:** `t4g.micro`, `t4g.small`, `t4g.medium`, `m6g.*` (`c6g.*`, `m7g.*`, `m8g.*`, `r6g.*` in Floci `main` / newer releases)
- If you want to emulate a large instance type without hitting host CPU/RAM caps, set `FLOCI_SERVICES_EC2_INSTANCE_RESOURCE_LIMITS=false`.

### 3.2 No Cross-VPC Network Isolation on OrbStack

With `FLOCI_SERVICES_EC2_VPC_NETWORKS_ENABLED=true`, Floci backs each VPC with its own Docker bridge network so instances get real private IPs from your declared subnet CIDR (`10.20.1.0/24`).

However, Floci explicitly documents an OrbStack limitation:

- Between-VPC isolation normally relies on Docker's `DOCKER-ISOLATION-STAGE` iptables rules.
- **OrbStack does not apply those rules** (measured on OrbStack 29.4.0): two containers on separate Docker networks — including `--internal` networks — can reach each other in both directions.
- On OrbStack, VPCs act as an **addressing boundary only**, not a firewall boundary.

If you need real packet filtering between instances, Floci offers opt-in `FLOCI_NETWORK_SECURITY_GROUP_ENFORCEMENT_ENABLED=true` (uses a per-instance `nftables` network namespace helper). Trade-offs to know before enabling it:
- Host-published application ports are only created for rules open to `0.0.0.0/0` or `::/0`.
- Instances stay unprivileged (cannot open EBS loop device nodes).
- VPC peering and Transit Gateway routing are not supported for SG-enforced instances.
- Terminate existing EC2 instances before toggling it and restart Floci.

### 3.3 Non-`systemd` Default Runtime vs `systemd` Guests on OrbStack

- **Default catalog AMIs (including `ami-ubuntu2404-arm64`):** Floci keeps the container alive with `tail -f /dev/null`. There is **no PID 1 `systemd`**, so `systemctl start postgresql` in `UserData` fails. This repo's [`ec2/scripts/user-data-postgres.sh.tftpl`](./ec2/scripts/user-data-postgres.sh.tftpl) uses `pg_ctlcluster` instead and redirects stdio (`</dev/null >/var/log/postgresql-boot.log 2>&1`) so background `postgres` worker processes do not hold open Floci's `docker exec` `UserData` stream.
- **Experimental `systemd` cloud-image AMIs (`ami-ubuntu2404-cloud-arm64` / `ami-ubuntu2404-cloud`):**
  1. Requires building `floci/ami-ubuntu:24.04-arm64` locally using Floci's `AmiImageTool`.
  2. Requires `FLOCI_SERVICES_EC2_ALLOW_PRIVILEGED_INSTANCES=true` (otherwise `RunInstances` refuses it with `UnsupportedOperation`).
  3. **OrbStack kernel modules caveat:** Floci bind-mounts `/lib/modules/<KernelVersion>` read-only from the **OrbStack Linux VM** into `systemd` guests. On OrbStack (and Docker Desktop), that directory may not hold modules matching the VM's running kernel, so `modprobe` can fail — and because the mount is read-only, installing `linux-modules` inside the guest cannot write to it.
  4. **Shared kernel warning:** A privileged `systemd` guest can remount `/lib/modules/<KernelVersion>` read-write and load modules into **OrbStack's shared Linux VM kernel**, not an isolated guest VM. Only enable privileged instances for trusted local `UserData`.
  5. **Cgroup v2 note:** Private cgroup namespaces work on OrbStack (cgroup v2), and Floci's IMDS proxy moves itself into `/sys/fs/cgroup/floci`, though background processes spawned by your own `UserData` stay in the root cgroup.

### 3.4 EBS Data Volumes (`/dev/xvdf`) vs Unprivileged Containers

With `FLOCI_SERVICES_EC2_VOLUME_BLOCK_DEVICES=true` (Floci's default), attached EBS data volumes are backed by sparse raw files and `losetup` loop devices managed by `floci-aws-ec2-volume-helper`, creating device nodes like `/dev/xvdf` inside the container.

- **Unprivileged (this repo's default, `FLOCI_SERVICES_EC2_ALLOW_PRIVILEGED_INSTANCES=false`):**
  - Docker's device rules **refuse to open `/dev/xvdf`**, so you cannot `mkfs` / `mount` a separate EBS data volume.
  - PostgreSQL stores `PGDATA` on the instance's logical root filesystem (`/dev/xvda` / container rootfs), which works unprivileged, persists across `StopInstances`/`StartInstances`, and is deleted on `TerminateInstances`.
- **Dedicated EBS data volume (`/dev/xvdf`):**
  - Requires `FLOCI_SERVICES_EC2_ALLOW_PRIVILEGED_INSTANCES=true` (with `FLOCI_NETWORK_SECURITY_GROUP_ENFORCEMENT_ENABLED=false`) so the guest can open the loop device node, format it (e.g. `ext4`), and mount it for `PGDATA`.

### 3.5 Container IP Routability When Floci Runs in Docker

`FLOCI_SERVICES_EC2_CONTAINER_IPS_ROUTABLE` controls whether `DescribeInstances` reports the container's bridge IP or `127.0.0.1` as `PublicIpAddress`:

- Floci's docs advise setting this explicitly when Floci itself runs inside a container (rather than relying on its throwaway TCP connect auto-detection).
- Setting `FLOCI_SERVICES_EC2_CONTAINER_IPS_ROUTABLE=false` guarantees `PublicIpAddress` is `127.0.0.1`, matching the loopback-bound `socat` (`30000–30999`) and SSH (`2200–2299`) host ports.
- **OrbStack bonus:** Unlike Docker Desktop for macOS, OrbStack natively routes Docker container subnet IPs to the macOS host, so `instance_private_ip` (`10.20.1.x:5432`) is typically reachable directly from macOS as well.

### 3.6 Security Group Port Forwarding (`alpine/socat`) Pitfalls

- **Bind address inside the guest:** PostgreSQL (or any app) **must** listen on `0.0.0.0` (`listen_addresses = '*'`), not `127.0.0.1`, because `alpine/socat` forwards traffic to the container's bridge IP.
- **Source CIDR rules:** Only CIDR-sourced TCP ingress rules are published as host ports (referenced security groups and prefix lists are not). SSH (`22`) is never re-forwarded through `socat`.
- **Port cap:** `max-published-ports-per-instance` defaults to `20` (both total published ports and maximum single-rule port span).
- **Stop / Start behavior:** `StopInstances` tears down `socat` forwards, and `StartInstances` does **not** automatically recreate them. After stopping and starting an instance, either re-run `authorize-security-group-ingress`, restart Floci (which reconciles running instances' forwards against their SG rules), or recreate the instance.

---

## 4. AWS CLI, SDK & Terraform Setup

Floci accepts any non-empty credentials and defaults to account ID `000000000000`.

### Shell Environment Variables (AWS CLI & SDKs)

```bash
export AWS_ENDPOINT_URL=http://localhost:4566
export AWS_DEFAULT_REGION=us-east-1
export AWS_ACCESS_KEY_ID=test
export AWS_SECRET_ACCESS_KEY=test
```

> [!TIP]
> The default `floci/floci:latest` native image does **not** include the `aws` CLI or `boto3`. If you do not have `aws` installed on macOS and want to run AWS CLI commands inside the container, switch the image in `docker-compose.yml` to `floci/floci:latest-compat`.

### Terraform Provider Settings

Every AWS service used by Terraform must be listed under `endpoints {}` in `provider "aws"` along with:

```hcl
skip_credentials_validation = true
skip_metadata_api_check     = true
skip_requesting_account_id  = true
s3_use_path_style           = true
```

See [`ec2/provider.tf`](./ec2/provider.tf) for the exact configuration used in this project.

### Optional: S3 + DynamoDB Terraform State Backend in Floci

This repo uses Terraform's default local state backend. If you want state stored in Floci as well, create the bucket (`tfstate`) and lock table (`tflock`) first, then add:

```hcl
terraform {
  backend "s3" {
    bucket                      = "tfstate"
    key                         = "terraform.tfstate"
    region                      = "us-east-1"
    endpoint                    = "http://localhost:4566"
    dynamodb_endpoint           = "http://localhost:4566"
    dynamodb_table              = "tflock"
    access_key                  = "test"
    secret_key                  = "test"
    skip_credentials_validation = true
    skip_region_validation      = true
    use_path_style              = true
  }
}
```

---

## 5. References

- [Floci README](https://github.com/floci-io/floci/blob/main/README.md)
- [Floci EC2 Service Documentation](https://floci.io/floci/services/ec2/) ([source](https://github.com/floci-io/floci/blob/main/docs/services/ec2.md))
- [Floci Services Overview](https://github.com/floci-io/floci/blob/main/docs/services/index.md)
- [Floci Quick Start](https://floci.io/floci/getting-started/quick-start/)
- [Terraform with Floci](https://floci.io/floci/getting-started/terraform/)
- [AWS CLI & SDK Setup](https://floci.io/floci/getting-started/aws-setup/)
- [Floci Ports Reference](https://floci.io/floci/configuration/ports/)
- [Floci Docker Configuration](https://floci.io/floci/configuration/docker/)
