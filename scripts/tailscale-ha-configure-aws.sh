#!/bin/bash
set -euo pipefail
files_ip="$1"
python3 -c 'import ipaddress,sys; a=ipaddress.ip_address(sys.argv[1]); assert a in ipaddress.ip_network("10.20.11.0/24")' "$files_ip"
install -d -m 0755 /usr/local/sbin
cat > /usr/local/sbin/andeslog-tailscale-local-vpc <<'SCRIPT'
#!/bin/bash
set -euo pipefail
files_ip="$1"
# Bypass the peer's identical subnet routes for destinations in the local VPC.
if ip -4 rule show | grep -q '^5100:'; then
  ip -4 rule show | grep -Eq '^5100:.* to 10\.10\.0\.0/16 lookup main' || { echo 'routing priority 5100 already in use' >&2; exit 1; }
else
  ip -4 rule add priority 5100 to 10.10.0.0/16 lookup main
fi
# Two routers advertise the same prefixes, but Tailscale selects one peer per
# prefix. SNAT the limited Files flow to this router's own Tailscale identity so
# that either router can send traffic without a conflicting source prefix.
for source in 10.10.11.0/24 10.10.12.0/24; do
  iptables -t nat -C POSTROUTING -o tailscale0 -s "$source" -d "$files_ip/32" -p tcp --dport 445 -j MASQUERADE 2>/dev/null || \
    iptables -t nat -A POSTROUTING -o tailscale0 -s "$source" -d "$files_ip/32" -p tcp --dport 445 -j MASQUERADE
done
SCRIPT
chmod 0755 /usr/local/sbin/andeslog-tailscale-local-vpc
cat > /etc/systemd/system/andeslog-tailscale-local-vpc.service <<EOF
[Unit]
Description=AndesLog Tailscale HA local VPC routing
After=network-online.target tailscaled.service
Wants=network-online.target
Requires=tailscaled.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/andeslog-tailscale-local-vpc $files_ip
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now andeslog-tailscale-local-vpc.service
systemctl restart andeslog-tailscale-local-vpc.service
