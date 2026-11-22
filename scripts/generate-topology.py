"""Render the reviewed AndesLog deployment design (SVG and PNG, no cloud calls).

Requires Pillow. Run from any directory: python scripts/generate-topology.py
Facts are sourced from the Terraform roots and iniciar.ps1, reviewed 2026-11-18.
The diagram describes the deployment recipe, not a live inventory.
"""
from pathlib import Path
from html import escape
import math
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "docs"
WIDTH, HEIGHT = 3900, 2600
BG, INK, SUB = "#f5f7fb", "#17324d", "#405770"
AWS, AZ, GREEN, PURPLE = "#c56a10", "#1269ac", "#077e71", "#7251a3"
REG = Path("C:/Windows/Fonts/arial.ttf")
BOLD = Path("C:/Windows/Fonts/arialbd.ttf")
if not REG.exists():
    REG = Path("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf")
    BOLD = Path("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf")

img = Image.new("RGB", (WIDTH, HEIGHT), BG)
draw = ImageDraw.Draw(img)
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{WIDTH}" height="{HEIGHT}" viewBox="0 0 {WIDTH} {HEIGHT}">',
       f'<rect width="{WIDTH}" height="{HEIGHT}" fill="{BG}"/>']


def font(size, bold=False):
    return ImageFont.truetype(str(BOLD if bold else REG), size)


def text(x, y, value, size=25, bold=False, color=INK):
    # Arial on Windows does not contain every circled digit; keep both outputs
    # legible without depending on an emoji or fallback font.
    for symbol, number in zip("①②③④⑤", range(1, 6)):
        value = value.replace(symbol, f"({number})")
    draw.text((x, y), value, font=font(size, bold), fill=color)
    svg.append(f'<text x="{x}" y="{y + size * 0.91:.1f}" fill="{color}" font-family="Arial, sans-serif" font-size="{size}" font-weight="{700 if bold else 400}">{escape(value)}</text>')


def rect(x, y, w, h, fill="white", stroke="#cbd6e3", radius=18, width=2):
    draw.rounded_rectangle((x, y, x + w, y + h), radius=radius, fill=fill, outline=stroke, width=width)
    svg.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{radius}" fill="{fill}" stroke="{stroke}" stroke-width="{width}"/>')


def lines(x, y, values, width, size=25, gap=35, color=SUB):
    for line in values:
        if draw.textlength(line, font=font(size)) > width:
            raise ValueError(f"Text overflow: {line}")
        text(x, y, line, size=size, color=color)
        y += gap


def card(x, y, w, h, title, body, color=AZ, size=25):
    rect(x, y, w, h, stroke=color)
    if draw.textlength(title, font=font(29, True)) > w-40:
        raise ValueError(f"Title overflow: {title}")
    text(x+20, y+14, title, 29, True, color)
    if 62 + len(body) * (size + 10) > h + 4:
        raise ValueError(f"Vertical overflow: {title}")
    lines(x+20, y+60, body, w-40, size, size+10)


def arrow(points, color=GREEN, dashed=False, width=5):
    # Orthogonal paths are deliberately routed through empty corridors.
    for p, q in zip(points, points[1:]):
        if dashed:
            dx, dy = q[0]-p[0], q[1]-p[1]
            dist = math.hypot(dx, dy)
            for start in range(0, int(dist), 20):
                end = min(start+11, dist)
                draw.line((p[0]+dx*start/dist, p[1]+dy*start/dist,
                           p[0]+dx*end/dist, p[1]+dy*end/dist), fill=color, width=width)
        else:
            draw.line((p, q), fill=color, width=width, joint="curve")
    points_text = " ".join(f"{x},{y}" for x,y in points)
    dash = ' stroke-dasharray="11 9"' if dashed else ''
    svg.append(f'<polyline points="{points_text}" fill="none" stroke="{color}" stroke-width="{width}" stroke-linejoin="round"{dash}/>')
    p, q = points[-2:]
    ang = math.atan2(q[1]-p[1], q[0]-p[0])
    tip = [q, (q[0]-17*math.cos(ang-.5), q[1]-17*math.sin(ang-.5)),
           (q[0]-17*math.cos(ang+.5), q[1]-17*math.sin(ang+.5))]
    draw.polygon(tip, fill=color)
    svg.append('<polygon points="'+' '.join(f'{x:.1f},{y:.1f}' for x,y in tip)+f'" fill="{color}"/>')


text(80, 40, "ANDESLOG  |  Topología multicloud y resistencia a fallos", 52, True)
text(80, 108, "Arquitectura definida para iniciar.ps1 · revisión 18/11/2026 · AWS + Azure · la evidencia de ejecución se documenta por separado", 28, color=SUB)

card(80, 180, 600, 145, "Usuarios del ERP", ["Navegador · dominio público", "andeslog-erp.wimiline.com"], GREEN)
card(760, 180, 950, 145, "DNS externo + Azure Traffic Manager", ["CNAME estable → perfil trafficmanager.net", "DNS Priority / TTL 30 s; no transporta tráfico web"], PURPLE)
arrow([(680, 250), (760, 250)], PURPLE, dashed=True)
card(1790, 180, 1150, 145, "① Acceso web cifrado", ["El cliente conecta directamente al ALB de AWS por HTTPS 443", "Traffic Manager comprueba readiness HTTPS:8443; no es un proxy"], GREEN)
arrow([(1710, 250), (1790, 250)], PURPLE, dashed=True)
card(3020, 180, 800, 145, "② Personal corporativo · Windows", ["Azure VPN Client + Microsoft Entra ID", "Pool remoto 172.30.60.0/24 → Azure Files"], AZ)

# AWS two-zone network.
rect(80, 390, 1670, 1670, "#fff9f1", AWS, width=3)
text(120, 418, "AWS · us-east-1 · VPC 10.10.0.0/16", 37, True, AWS)
card(140, 490, 1550, 175, "① ALB público + certificado ACM", [
    "Subredes públicas: 10.10.1.0/24 y 10.10.2.0/24 · Internet Gateway",
    "HTTPS 443; HTTP 80 redirige · SG limita origen autorizado · targets HTTP:8080",
    "Health check /api/health/live; readiness y alarmas verifican también PostgreSQL"], AWS)

for x, zone, subnet, public, ip in [
    (140, "AZ A", "10.10.11.0/24", "10.10.1.0/24", "10.10.11.250"),
    (950, "AZ B", "10.10.12.0/24", "10.10.2.0/24", "10.10.12.250")]:
    rect(x, 740, 740, 710, "#fffefb", "#e8bd87")
    text(x+20, 758, zone + " · zona seleccionada por AWS", 28, True, AWS)
    card(x+30, 820, 680, 165, "EC2 privado · ERP Docker + worker", [subnet + " · ASG común a ambas zonas",
         "Flota total: mínimo 2 / inicial 2 / máximo 3", "Outbox en PostgreSQL; cookies de sesión firmadas"], AWS, 24)
    arrow([(x+660, 665), (x+660, 820)], AWS)
    card(x+30, 1045, 680, 145, "NAT Gateway propio de esta AZ", ["NAT en " + public + " · IP pública Elastic",
        "Egreso: ECR, actualizaciones, APIs y eventos"], AWS, 24)
    arrow([(x+370, 985), (x+370, 1045)], AWS)
    card(x+30, 1250, 680, 145, "③ Router Tailscale privado", ["t3.micro · " + ip + " · administración SSM",
        "Tránsito limitado al endpoint Files TCP:445"], GREEN, 24)

# Application data arrows use empty inter-zone corridor, not NAT boxes.
arrow([(850, 906), (900, 906), (900, 1480), (470, 1480), (470, 1520)], AWS)
arrow([(980, 946), (930, 946), (930, 1498), (1310, 1498), (1310, 1520)], AWS)
card(140, 1520, 1550, 180, "RDS PostgreSQL · Multi-AZ · 5432 solo desde el SG del ERP", [
    "Primario + standby síncrono en AZ distintas · subredes 10.10.21.0/24 y 10.10.22.0/24",
    "Privado · almacenamiento cifrado · credenciales maestras administradas · backup 7 días",
    "Datos de negocio y outbox; el standby no sirve lecturas ni duplica el ERP"], AWS)
card(140, 1740, 1550, 110, "Auto Scaling y recuperación de red", [
    "CPU media objetivo 60%; reemplazo por salud ELB · EventBridge/Lambda vigilan ambos routers"], AWS, 25)
card(140, 1885, 355, 130, "ECR privado", ["Imagen Docker ERP", "Descarga por NAT"], AWS, 23)
card(530, 1885, 355, 130, "IAM + Secrets", ["Roles / SSM / secretos", "EBS y RDS cifrados"], AWS, 23)
card(920, 1885, 355, 130, "CloudWatch + SNS", ["Dashboard, logs, alertas", "CPU, 5xx, latencia, HA"], AWS, 23)
card(1310, 1885, 380, 130, "S3 opcional", ["No activo en esta sesión", "Versionado / retención"], AWS, 23)

# Corporate and application resources in Azure.
rect(1850, 390, 1970, 1670, "#f1f8fe", AZ, width=3)
text(1890, 418, "AZURE · red corporativa, integración y datos", 37, True, AZ)
text(1900, 512, "Chile Central · andeslog-lab-vnet · 10.20.0.0/16", 31, True, AZ)
card(1900, 595, 600, 170, "② VPN Gateway VpnGw1AZ", [
    "Activo-activo / redundancia zonal",
    "GatewaySubnet 10.20.255.0/27",
    "P2S OpenVPN + Entra; 3 IP Standard"], AZ, 24)
card(2540, 595, 610, 170, "DNS privado + Private Resolver", [
    "Inbound: 10.20.254.4",
    "Subred 10.20.254.0/28",
    "privatelink.file.core.windows.net"], AZ, 24)
card(3190, 595, 570, 170, "②③⑤ Azure Files ZRS", [
    "Share andeslog · cuota 10 GiB",
    "PE fijo 10.20.11.4 · SMB:445",
    "Red pública OFF; clave SMB aparte"], AZ, 24)
arrow([(3415, 325), (3415, 355), (3850, 355), (3850, 570), (2200, 570), (2200, 595)], AZ)
arrow([(2200, 765), (2200, 810), (3475, 810), (3475, 765)], AZ)
text(2360, 778, "② Acceso privado a la carpeta por SMB", 24, color=AZ)
card(1900, 875, 1860, 185, "③ Tres routers Tailscale · snet 10.20.30.0/27", [
    "A: 10.20.30.4 (sin zona fijada) · B: 10.20.30.5 (zona 1) · C: 10.20.30.6 (zona 2)",
    "Misma ruta 10.20.11.4/32; SNAT hacia Files · claves y rutas aprobadas en la consola Tailscale",
    "ACL: solo TCP 445 desde routers AWS · NSG de endpoints deniega otros orígenes"], GREEN, 24)
arrow([(1660, 1330), (1795, 1330), (1795, 965), (1900, 965)], GREEN)
arrow([(3475, 875), (3475, 840), (3650, 840), (3650, 765)], GREEN)
text(1910, 1100, "③ Tailscale/WireGuard: prueba y tránsito SMB; los eventos ERP usan el flujo HTTPS inferior.", 26, True, GREEN)

text(1900, 1215, "West US 2 · integración privada · VNet 10.30.0.0/16", 31, True, AZ)
card(1900, 1290, 650, 175, "④ Azure Function Flex / Python", [
    "Entrada HTTPS + firma HMAC",
    "HTTP: 2 always-ready; balanceo zonal",
    "Bajo demanda: máximo 3 por grupo"], AZ, 24)
card(2600, 1290, 370, 175, "Private Endpoint", [
    "Subred 10.30.1.0/27",
    "Blob privado",
    "DNS privatelink.blob"], AZ, 24)
card(3020, 1290, 740, 175, "④ Blob ZRS · erp-events", [
    "Eventos de inventario, pedidos y viajes",
    "UUID idempotente · rol limitado al contenedor",
    "Red pública OFF · Shared Key OFF"], AZ, 24)
arrow([(1660, 885), (1765, 885), (1765, 1375), (1900, 1375)], GREEN)
arrow([(2550, 1380), (2600, 1380)], GREEN)
arrow([(2970, 1380), (3020, 1380)], GREEN)
card(1900, 1510, 1070, 130, "⑤ Timer AzureFilesDisasterRecoverySync", [
    "Cada minuto · FileREST HTTPS privado a origen y réplica",
    "VNet integration 10.30.0.0/27; identidad dedicada / OAuth"], AZ, 24)
card(3020, 1510, 740, 130, "Azure Monitor + Application Insights", [
    "Trazas, excepciones, atraso de copia y Action Group",
    "Host Function: Blob ZRS separado del archivo ERP"], AZ, 24)

text(1900, 1710, "Mexico Central · VNet de recuperación 10.22.0.0/16", 31, True, AZ)
card(1900, 1780, 1070, 175, "⑤ Azure Files DR · copia independiente ZRS", [
    "Share andeslog · PE en 10.22.11.0/24 · red pública OFF",
    "Peering global con Chile y West US 2; DNS privado común",
    "Copia unidireccional; promoción de la réplica manual"], AZ, 24)
card(3020, 1780, 740, 175, "Blob de respaldo · Chile Central", [
    "Contenedor backups · ZRS · acceso OAuth",
    "Red pública ON; contenedor privado; Shared Key OFF",
    "Carga de copias bajo operación explícita"], AZ, 23)

card(80, 2120, 1670, 180, "Oregon · us-west-2 · copias regionales de RDS", [
    "iniciar.ps1 habilita copia de backups automáticos cifrados · retención 7 días",
    "KMS + monitor de antigüedad recuperable; restaurar para recuperar el servicio",
    "No existe un segundo ERP activo por defecto; una copia no implica failover regional automático"], AWS, 25)
card(1850, 2120, 1970, 180, "Operación y seguridad transversal", [
    "Terraform + HCP: estados remotos; ejecución local · iniciar.ps1 / detener.ps1",
    "SG / NSG, redes separadas, TLS, identidades y secretos; ni claves ni datos sensibles en Git",
    "Baja normal: conserva datos. Baja total: elimina datos con autorización explícita."], PURPLE, 26)
rect(80, 2350, 3740, 170, "#ecf0f6", "#b8c7d8")
text(105, 2370, "Lectura del diagrama y alcance", 30, True)
lines(105, 2420, [
    "① Web   ② Carpeta corporativa   ③ Tránsito privado SMB   ④ Evento de negocio ERP→Azure   ⑤ Copia de archivos",
    "Línea verde: datos / tránsito; naranja: tráfico en AWS; azul: acceso corporativo; discontinua morada: resolución DNS.",
    "Opcionales fuera del inicio estándar: VPN S2S IPsec, CloudFront/WAF, BackupAudit/Event Grid, ERP regional y gateway P2S DR."], 3690, 25, 34)
text(80, 2545, "IPs privadas = valores configurados. IPs públicas, IDs de recursos y direcciones Tailscale 100.x se verifican tras desplegar. Multi-AZ no sustituye recuperación regional.", 24, color=SUB)

svg.append("</svg>")
OUT.mkdir(parents=True, exist_ok=True)
(OUT / "TOPOLOGIA_FINAL_2026-11-18.svg").write_text("\n".join(svg), encoding="utf-8")
img.save(OUT / "TOPOLOGIA_FINAL_2026-11-18.png")
print("Generated SVG and PNG:", OUT / "TOPOLOGIA_FINAL_2026-11-18")
