#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# Install the official signed Ubuntu repository; no tailnet credential is
# embedded in user data. Enrolment is a separate, operator-approved step.
timeout 180s apt-get -o Acquire::Retries=2 -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 update
timeout 180s apt-get -o Acquire::Retries=2 -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 install -y ca-certificates curl
install -d -m 0755 /usr/share/keyrings
curl -fsSL --connect-timeout 10 --max-time 60 --retry 2 https://pkgs.tailscale.com/stable/ubuntu/noble.noarmor.gpg -o /usr/share/keyrings/tailscale-archive-keyring.gpg
curl -fsSL --connect-timeout 10 --max-time 60 --retry 2 https://pkgs.tailscale.com/stable/ubuntu/noble.tailscale-keyring.list -o /etc/apt/sources.list.d/tailscale.list
timeout 180s apt-get -o Acquire::Retries=2 -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 update
timeout 180s apt-get -o Acquire::Retries=2 -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 install -y tailscale
printf '%s\n' 'net.ipv4.ip_forward = 1' > /etc/sysctl.d/99-andeslog-tailscale.conf
sysctl --system
systemctl enable --now tailscaled
