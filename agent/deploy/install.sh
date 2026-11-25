#!/usr/bin/env bash
set -euo pipefail

# Installs compiled sentinel-agent binary and systemd units on Ubuntu Server.
sudo install -m 0755 ./sentinel-agent /usr/local/bin/sentinel-agent
sudo mkdir -p /etc/sentinel /var/lib/sentinel

if [ ! -f /etc/sentinel/agent.env ]; then
  sudo tee /etc/sentinel/agent.env >/dev/null <<'EOF'
SENTINEL_CLOUD_URL=https://sentinel-cloud.example.workers.dev
SENTINEL_AGENT_TOKEN=change-me
SENTINEL_NODE_ID=dell-inspiron-01
SENTINEL_INTERVAL_SEC=15
EOF
  sudo chmod 600 /etc/sentinel/agent.env
  echo "Created /etc/sentinel/agent.env — update tokens before starting."
fi

sudo install -m 0644 ./deploy/sentinel-agent.service /etc/systemd/system/sentinel-agent.service
sudo install -m 0644 ./deploy/sentinel-postmortem.service /etc/systemd/system/sentinel-postmortem.service
sudo systemctl daemon-reload
sudo systemctl enable --now sentinel-agent.service sentinel-postmortem.service
