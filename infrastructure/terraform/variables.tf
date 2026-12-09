variable "aws_region" {
  description = "AWS region where infrastructure will be deployed"
  type        = string
  default     = "us-east-1"
}

variable "instance_type" {
  description = "EC2 instance type"
  type        = string
  default     = "t3.small"
}

variable "project_name" {
  description = "Project name used for resource tagging"
  type        = string
  default     = "proyecto-final-btcmp-devlights"
}

variable "ssh_allowed_cidr" {
  description = "Public IP allowed to connect through SSH"
  type        = string
}

variable "public_key_path" {
  description = "Path to the SSH public key"
  type        = string
}