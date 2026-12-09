#!/bin/bash

set -e

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TERRAFORM_DIR="$PROJECT_ROOT/infrastructure/terraform"

echo "Destroying AWS infrastructure..."

cd "$TERRAFORM_DIR"

terraform destroy

echo "Infrastructure successfully destroyed!"