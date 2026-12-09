#!/bin/bash

set -e

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TERRAFORM_DIR="$PROJECT_ROOT/infrastructure/terraform"

echo "Starting AWS infrastructure deployment..."

cd "$TERRAFORM_DIR"

terraform init

terraform validate

terraform plan

terraform apply

echo "Infrastructure successfully created!"

terraform output