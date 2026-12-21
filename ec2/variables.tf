variable "floci_endpoint" {
  description = "Local Floci endpoint URL for emulated AWS APIs."
  type        = string
  default     = "http://localhost:4566"
}

variable "aws_region" {
  description = "AWS region to target in Floci."
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Prefix used for EC2 resource names and tags."
  type        = string
  default     = "floci-pg"
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC (chosen to avoid colliding with Docker's 172.17.0.0/16 and Floci's default VPC 172.31.0.0/16)."
  type        = string
  default     = "10.20.0.0/16"
}

variable "public_subnet_cidr" {
  description = "CIDR block for the public subnet."
  type        = string
  default     = "10.20.1.0/24"
}

variable "availability_zone" {
  description = "Availability zone for the public subnet."
  type        = string
  default     = "us-east-1a"
}

variable "ami_id" {
  description = "Floci catalog AMI ID (defaults to arm64 Ubuntu 24.04 for native Apple Silicon M1 execution under OrbStack)."
  type        = string
  default     = "ami-ubuntu2404-arm64"
}

variable "instance_type" {
  description = "EC2 instance type (defaults to Graviton2 arm64 t4g.small with 2 vCPUs / 2 GiB RAM to match ami-ubuntu2404-arm64)."
  type        = string
  default     = "t4g.small"
}

variable "ssh_public_key" {
  description = "Optional SSH public key material to import. When empty, Terraform generates an ED25519 key pair under .ssh/floci-ec2-postgres.pem."
  type        = string
  default     = ""
}

variable "allowed_postgres_cidr" {
  description = "CIDR allowed to access TCP/5432. Floci binds published socat ports to 127.0.0.1 when port 4566 is loopback-bound; 0.0.0.0/0 also remains compatible if FLOCI_NETWORK_SECURITY_GROUP_ENFORCEMENT_ENABLED=true is enabled later."
  type        = string
  default     = "0.0.0.0/0"
}

variable "bootstrap_postgres" {
  description = "Whether to install and start PostgreSQL via UserData on instance boot."
  type        = bool
  default     = true
}

variable "db_name" {
  description = "PostgreSQL database name created during bootstrap."
  type        = string
  default     = "appdb"
}

variable "db_user" {
  description = "PostgreSQL login role created during bootstrap."
  type        = string
  default     = "appuser"
}

variable "db_password" {
  description = "Password for the PostgreSQL login role created during bootstrap (override via TF_VAR_db_password or a .tfvars file)."
  type        = string
  default     = "localdevpassword"
  sensitive   = true
}
