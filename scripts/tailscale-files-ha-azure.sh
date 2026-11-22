#!/bin/bash
set -euo pipefail
files_ip="$1"
if ! timeout 300s cloud-init status --wait >/dev/null 2>&1; then
  echo 'cloud-init did not finish successfully before configuring Tailscale' >&2
  exit 1
fi
systemctl is-active --quiet tailscaled || { echo 'tailscaled is not active' >&2; exit 1; }
python3 -c 'import ipaddress,sys; a=ipaddress.ip_address(sys.argv[1]); assert a in ipaddress.ip_network("10.20.11.0/24")' "$files_ip"
install -d -m 0755 /usr/local/sbin
cat > /usr/local/sbin/andeslog-tailscale-files-ha <<'SCRIPT'
#!/bin/bash
set -euo pipefail
files_ip="$1"
for source in 10.10.11.0/24 10.10.12.0/24 100.64.0.0/10; do
  iptables -t nat -C POSTROUTING -s "$source" -d "$files_ip/32" -p tcp --dport 445 -j MASQUERADE 2>/dev/null || \
    iptables -t nat -A POSTROUTING -s "$source" -d "$files_ip/32" -p tcp --dport 445 -j MASQUERADE
done
iptables -t mangle -C FORWARD -o tailscale0 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null || \
  iptables -t mangle -A FORWARD -o tailscale0 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
# A standby router accepts the peer's identical Tailscale route. Prefer the
# local VNet for Files so that a standby does not forward through the primary.
if ip -4 rule show | grep -q '^5100:'; then
  ip -4 rule show | grep -Eq "^5100:.* to ${files_ip}(/32)? lookup main" || { echo 'routing priority 5100 already in use' >&2; exit 1; }
else
  ip -4 rule add priority 5100 to "$files_ip/32" lookup main
fi
SCRIPT
chmod 0755 /usr/local/sbin/andeslog-tailscale-files-ha
cat > /etc/systemd/system/andeslog-tailscale-files-ha.service <<EOF
[Unit]
Description=AndesLog HA Azure Files routes and SNAT
After=network-online.target tailscaled.service
Wants=network-online.target
Requires=tailscaled.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/andeslog-tailscale-files-ha $files_ip
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now andeslog-tailscale-files-ha.service
systemctl restart andeslog-tailscale-files-ha.service
