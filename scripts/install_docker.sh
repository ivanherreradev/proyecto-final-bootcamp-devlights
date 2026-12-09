#!/bin/bash
set -e

echo "Updating system..."
sudo dnf update -y

echo "Installing Docker..."
sudo dnf install -y docker

echo "Starting Docker..."
sudo systemctl enable --now docker

echo "Adding ec2-user to Docker group..."
sudo usermod -aG docker ec2-user

echo "Installing Docker Compose plugin..."
sudo mkdir -p /usr/local/lib/docker/cli-plugins

sudo curl -fsSL \
  "https://github.com/docker/compose/releases/latest/download/docker-compose-linux-$(uname -m)" \
  -o /usr/local/lib/docker/cli-plugins/docker-compose

sudo chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

echo "Docker installation completed."
echo "Reconnect through SSH before using Docker without sudo."