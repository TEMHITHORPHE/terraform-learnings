resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-vpc"
  }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.project_name}-igw"
  }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.public_subnet_cidr
  availability_zone       = var.availability_zone
  map_public_ip_on_launch = true

  tags = {
    Name = "${var.project_name}-public-subnet"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "${var.project_name}-public-rt"
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# Inline ingress/egress blocks match Floci's tested Terraform v6 EC2 compatibility pattern.
resource "aws_security_group" "postgres_ec2" {
  name        = "${var.project_name}-ec2-sg"
  description = "Allow SSH and PostgreSQL ingress to the local Floci EC2 instance"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "SSH access (published by Floci on host port 2200-2299)"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "PostgreSQL access (published by Floci via alpine/socat on host port 30000-30999)"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = [var.allowed_postgres_cidr]
  }

  egress {
    description = "Allow all outbound traffic (needed for apt-get during UserData bootstrap)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-ec2-sg"
  }
}

resource "tls_private_key" "ssh" {
  count     = var.ssh_public_key == "" ? 1 : 0
  algorithm = "ED25519"
}

resource "local_sensitive_file" "ssh_private_key" {
  count                = var.ssh_public_key == "" ? 1 : 0
  content              = tls_private_key.ssh[0].private_key_openssh
  filename             = "${path.module}/.ssh/floci-ec2-postgres.pem"
  file_permission      = "0600"
  directory_permission = "0700"
}

resource "aws_key_pair" "ec2" {
  key_name   = "${var.project_name}-key"
  public_key = var.ssh_public_key != "" ? var.ssh_public_key : trimspace(tls_private_key.ssh[0].public_key_openssh)
}

resource "aws_instance" "postgres" {
  ami                         = var.ami_id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.postgres_ec2.id]
  associate_public_ip_address = true
  key_name                    = aws_key_pair.ec2.key_name
  user_data_replace_on_change = true

  user_data = var.bootstrap_postgres ? templatefile(
    "${path.module}/scripts/user-data-postgres.sh.tftpl",
    {
      db_name     = var.db_name
      db_user     = var.db_user
      db_password = var.db_password
    }
  ) : null

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  root_block_device {
    volume_size           = 20
    volume_type           = "gp3"
    delete_on_termination = true
  }

  tags = {
    Name = "${var.project_name}-ec2"
    Role = "postgresql"
  }
}
