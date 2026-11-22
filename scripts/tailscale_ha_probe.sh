set -eu
timeout 5s tailscale status --json | python3 -c 'import json,sys; sys.exit(0 if json.load(sys.stdin).get("BackendState") == "Running" else 1)'
python3 - <<'PY'
import ipaddress, socket, struct
target = "__FILES_IP__"
with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as route:
    route.connect(("169.254.169.254", 80))
    local = route.getsockname()[0]
if not any(ipaddress.ip_address(local) in ipaddress.ip_network(net) for net in ("10.10.11.0/24", "10.10.12.0/24")):
    raise RuntimeError("unexpected router source")
header = struct.pack('<4sHHIHHIIQIIQ16s', b'\xfeSMB', 64, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, bytes(16))
body = struct.pack('<HHHHI16sIHH', 36, 1, 1, 0, 0, bytes(16), 0, 0, 0) + struct.pack('<H', 0x0302)
payload = header + body
with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
    sock.settimeout(6)
    sock.bind((local, 0))
    sock.connect((target, 445))
    sock.sendall(struct.pack('>I', len(payload)) + payload)
    def read_exact(count):
        data = b''
        while len(data) < count:
            part = sock.recv(count - len(data))
            if not part:
                raise RuntimeError("incomplete SMB response")
            data += part
        return data
    length = struct.unpack('>I', read_exact(4))[0]
    if length > 65536:
        raise RuntimeError("oversized SMB response")
    response = read_exact(length)
    if len(response) < 70 or response[:4] != b'\xfeSMB' or struct.unpack_from('<I', response, 8)[0] != 0:
        raise RuntimeError("SMB negotiation failed")
print("ANDESLOG_SMB_NEGOTIATE_OK")
PY
