#!/usr/bin/env bash
set -euo pipefail

# Installs compiled sentinel-agent binary and systemd units on Ubuntu Server.
sudo install -m 0755 ./sentinel-agent /usr/local/bin/sentinel-agent
sudo mkdir -p /etc/sentinel /var/lib/sentinel

NEW_ENV=0
if [ ! -f /etc/sentinel/agent.env ]; then
  sudo tee /etc/sentinel/agent.env >/dev/null <<'EOF'
SENTINEL_CLOUD_URL=https://sentinel-cloud.example.workers.dev
SENTINEL_AGENT_TOKEN=change-me
SENTINEL_NODE_ID=dell-inspiron-01
SENTINEL_INTERVAL_SEC=15
SENTINEL_DISK_DEVICE=/dev/sda
EOF
  sudo chmod 600 /etc/sentinel/agent.env
  NEW_ENV=1
  echo "Created /etc/sentinel/agent.env — update tokens before starting."
fi

sudo install -m 0644 ./deploy/sentinel-agent.service /etc/systemd/system/sentinel-agent.service
sudo install -m 0644 ./deploy/sentinel-postmortem.service /etc/systemd/system/sentinel-postmortem.service
sudo systemctl daemon-reload
sudo systemctl enable sentinel-agent.service sentinel-postmortem.service
if [ "$NEW_ENV" -eq 0 ]; then
  sudo systemctl restart sentinel-agent.service
else
  echo "Edit /etc/sentinel/agent.env, then run: sudo systemctl start sentinel-agent.service"
fi
