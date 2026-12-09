#!/bin/bash
set -e

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

cd "$PROJECT_ROOT"

if [ ! -f ".env" ]; then
    echo "ERROR: .env file not found."
    echo "Create it using .env.example as a template."
    exit 1
fi

echo "Starting Docker containers..."

docker compose \
    --env-file .env \
    -f docker/docker-compose.yml \
    up -d

echo "Containers started successfully!"

docker compose \
    --env-file .env \
    -f docker/docker-compose.yml \
    ps