# Get latest Amazon Linux 2023 AMI
data "aws_ami" "amazon_linux" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023*-x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

data "aws_caller_identity" "current" {}

resource "aws_key_pair" "project_key" {
  key_name   = "${var.project_name}-key"
  public_key = file(var.public_key_path)

  tags = {
    Project = var.project_name
  }
}

# Get available subnets from default VPC
data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

# Private S3 bucket for raw dataset and backups
resource "aws_s3_bucket" "raw_data" {
  bucket = "${var.project_name}-data-${data.aws_caller_identity.current.account_id}"

  tags = {
    Name    = "${var.project_name}-raw-data"
    Project = var.project_name
  }
}

resource "aws_s3_bucket_public_access_block" "raw_data" {
  bucket = aws_s3_bucket.raw_data.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "raw_data" {
  bucket = aws_s3_bucket.raw_data.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# IAM role for EC2 to read from the S3 bucket (no AWS keys stored on the instance)
resource "aws_iam_role" "ec2_s3_read_role" {
  name = "${var.project_name}-ec2-s3-read-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })

  tags = {
    Project = var.project_name
  }
}

resource "aws_iam_role_policy" "ec2_s3_read_policy" {
  name = "${var.project_name}-s3-readonly"
  role = aws_iam_role.ec2_s3_read_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ListBucket"
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = aws_s3_bucket.raw_data.arn
      },
      {
        Sid      = "GetObjects"
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = "${aws_s3_bucket.raw_data.arn}/*"
      }
    ]
  })
}

resource "aws_iam_instance_profile" "ec2_s3_read_profile" {
  name = "${var.project_name}-ec2-s3-read-profile"
  role = aws_iam_role.ec2_s3_read_role.name
}

# Create EC2 instance
resource "aws_instance" "project_ec2" {
  ami           = data.aws_ami.amazon_linux.id
  instance_type = var.instance_type

  subnet_id                   = data.aws_subnets.default.ids[0]
  associate_public_ip_address = true

  key_name             = aws_key_pair.project_key.key_name
  iam_instance_profile = aws_iam_instance_profile.ec2_s3_read_profile.name

  vpc_security_group_ids = [
    aws_security_group.project_sg.id
  ]

  tags = {
    Name    = "${var.project_name}-ec2"
    Project = var.project_name
  }
}