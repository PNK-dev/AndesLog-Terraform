#!/bin/bash
set -euo pipefail
files_ip="$1"
if ! timeout 300s cloud-init status --wait >/dev/null 2>&1; then
  echo 'cloud-init did not finish successfully before configuring Tailscale' >&2
  exit 1
fi
systemctl is-active --quiet tailscaled || { echo 'tailscaled is not active' >&2; exit 1; }
if ! [[ "$files_ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then exit 1; fi
install -d -m 0755 /usr/local/sbin
cat > /usr/local/sbin/andeslog-tailscale-files-test <<'SCRIPT'
#!/bin/bash
set -euo pipefail
files_ip="$1"
iptables -t nat -C POSTROUTING -s 10.10.11.0/24 -d "$files_ip/32" -p tcp --dport 445 -j MASQUERADE 2>/dev/null || \
  iptables -t nat -A POSTROUTING -s 10.10.11.0/24 -d "$files_ip/32" -p tcp --dport 445 -j MASQUERADE
iptables -t mangle -C FORWARD -o tailscale0 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null || \
  iptables -t mangle -A FORWARD -o tailscale0 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
SCRIPT
chmod 0755 /usr/local/sbin/andeslog-tailscale-files-test
cat > /etc/systemd/system/andeslog-tailscale-files-test.service <<EOF
[Unit]
Description=AndesLog limited Azure Files SNAT and MSS test
After=network-online.target tailscaled.service
Wants=network-online.target
Requires=tailscaled.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/andeslog-tailscale-files-test $files_ip
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now andeslog-tailscale-files-test.service
systemctl restart andeslog-tailscale-files-test.service
