output "ec2_public_ip" {
  description = "Public IP of EC2 instance"
  value       = aws_instance.project_ec2.public_ip
}

output "ec2_public_dns" {
  description = "Public DNS of EC2 instance"
  value       = aws_instance.project_ec2.public_dns
}

output "security_group_id" {
  description = "Created Security Group ID"
  value       = aws_security_group.project_sg.id
}

output "ssh_command" {
  description = "SSH connection command"
  value       = "ssh -i <PRIVATE_KEY_PATH> ec2-user@${aws_instance.project_ec2.public_ip}"
}

output "s3_bucket_name" {
  description = "S3 bucket name for raw dataset and backups"
  value       = aws_s3_bucket.raw_data.bucket
}

output "s3_bucket_arn" {
  description = "S3 bucket ARN"
  value       = aws_s3_bucket.raw_data.arn
}