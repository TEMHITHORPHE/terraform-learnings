output "vpc_id" {
  description = "ID of the VPC created in Floci."
  value       = aws_vpc.main.id
}

output "subnet_id" {
  description = "ID of the public subnet."
  value       = aws_subnet.public.id
}

output "security_group_id" {
  description = "ID of the EC2 security group."
  value       = aws_security_group.postgres_ec2.id
}

output "instance_id" {
  description = "ID of the EC2 instance."
  value       = aws_instance.postgres.id
}

output "instance_private_ip" {
  description = "Private IP of the EC2 instance (directly reachable on OrbStack from macOS)."
  value       = aws_instance.postgres.private_ip
}

output "instance_public_ip" {
  description = "Reported public IP of the EC2 instance (127.0.0.1 with FLOCI_SERVICES_EC2_CONTAINER_IPS_ROUTABLE=false)."
  value       = aws_instance.postgres.public_ip
}

output "ssh_private_key_path" {
  description = "Path to the generated ED25519 SSH private key (null when var.ssh_public_key is supplied)."
  value       = var.ssh_public_key == "" ? local_sensitive_file.ssh_private_key[0].filename : null
}

output "discover_ports_command" {
  description = "Command to find the host-published SSH (2200-2299) and PostgreSQL socat (30000-30999) ports."
  value       = "docker logs floci-terraform 2>&1 | grep -E \"Published EC2 instance ${aws_instance.postgres.id}|SSH\"; docker ps --format \"table {{.Names}}\\t{{.Image}}\\t{{.Ports}}\" | grep -E \"${aws_instance.postgres.id}|socat\""
}

output "orbstack_direct_psql_example" {
  description = "Example psql command using OrbStack's direct container IP routing from macOS."
  value       = "psql \"host=${aws_instance.postgres.private_ip} port=5432 dbname=${var.db_name} user=${var.db_user}\""
}

output "host_forwarded_psql_example" {
  description = "Example psql command using Floci's loopback-bound socat host port (replace <SOCAT_HOST_PORT_30000_30999>)."
  value       = "psql \"host=127.0.0.1 port=<SOCAT_HOST_PORT_30000_30999> dbname=${var.db_name} user=${var.db_user}\""
}

output "check_bootstrap_log_command" {
  description = "Command to inspect PostgreSQL UserData bootstrap output inside the EC2 container."
  value       = "docker exec $(docker ps -qf \"label=io.floci.resource-id=${aws_instance.postgres.id}\") cat /var/log/cloud-init-output.log"
}

output "import_sql_command" {
  description = "Command (from ec2/) to import a .sql or .sql.gz dump into PostgreSQL after bootstrap."
  value       = "./scripts/import-sql.sh ./b2b_invoices.sql"
}
