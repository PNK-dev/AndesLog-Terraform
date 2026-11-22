from pathlib import Path
from PIL import Image, ImageDraw, ImageFont


OUT = Path(__file__).parent / "diagramas_informe_2026-11-22"
W, H = 1800, 1080
BG = "#F5F7FB"
INK = "#152338"
MUTED = "#526278"
AWS = "#F59E0B"
AZURE = "#1684D6"
GREEN = "#12805C"
PURPLE = "#7356C9"
RED = "#C04444"
CARD = "#FFFFFF"
LINE = "#BAC6D4"

FONT_DIR = Path(r"C:\Windows\Fonts")
FONT_REG = FONT_DIR / "segoeui.ttf"
FONT_BOLD = FONT_DIR / "seguisb.ttf"


def font(size, bold=False):
    p = FONT_BOLD if bold else FONT_REG
    return ImageFont.truetype(str(p), size=size)


def new_canvas(title, subtitle):
    im = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(im)
    d.text((60, 38), title, font=font(38, True), fill=INK)
    d.text((62, 91), subtitle, font=font(22), fill=MUTED)
    d.line((60, 137, W - 60, 137), fill="#D8E0E9", width=2)
    return im, d


def wrap(draw, text, fnt, max_width):
    result = []
    for paragraph in text.split("\n"):
        if not paragraph:
            result.append("")
            continue
        words = paragraph.split()
        line = ""
        for word in words:
            candidate = word if not line else f"{line} {word}"
            if draw.textbbox((0, 0), candidate, font=fnt)[2] <= max_width:
                line = candidate
            else:
                if line:
                    result.append(line)
                line = word
        if line:
            result.append(line)
    return result


def card(draw, x, y, w, h, title, body, accent=AZURE, tag=None, body_size=21):
    draw.rounded_rectangle((x, y, x + w, y + h), radius=22, fill=CARD, outline="#D5DEE8", width=2)
    draw.rounded_rectangle((x, y, x + 12, y + h), radius=8, fill=accent)
    tx = x + 30
    title_size = 25
    if tag:
        f = font(15, True)
        tw = draw.textbbox((0, 0), tag, font=f)[2] + 24
        draw.rounded_rectangle((x + w - tw - 16, y + 17, x + w - 16, y + 47), radius=14, fill="#EFF4F9")
        draw.text((x + w - tw - 4, y + 22), tag, font=f, fill=MUTED)
        title_max = w - tw - 78
    else:
        title_max = w - 55
    while title_size > 17 and draw.textbbox((0, 0), title, font=font(title_size, True))[2] > title_max:
        title_size -= 1
    draw.text((tx, y + 20), title, font=font(title_size, True), fill=INK)
    f = font(body_size)
    lines = wrap(draw, body, f, w - 55)
    yy = y + 62
    line_h = body_size + 9
    for line in lines:
        draw.text((tx, yy), line, font=f, fill=MUTED)
        yy += line_h


def group(draw, x, y, w, h, title, color, fill="#F9FBFD"):
    draw.rounded_rectangle((x, y, x + w, y + h), radius=26, fill=fill, outline=color, width=3)
    draw.rounded_rectangle((x + 18, y + 13, x + w - 18, y + 55), radius=18, fill=color)
    size = 23
    while size > 17 and draw.textbbox((0, 0), title, font=font(size, True))[2] > w - 70:
        size -= 1
    draw.text((x + 34, y + 19), title, font=font(size, True), fill="#FFFFFF")


def arrow(draw, start, end, color=LINE, width=6, dashed=False):
    x1, y1 = start
    x2, y2 = end
    if dashed:
        dx, dy = x2 - x1, y2 - y1
        length = max(1, (dx * dx + dy * dy) ** 0.5)
        ux, uy = dx / length, dy / length
        at = 0
        while at < length - 18:
            stop = min(at + 16, length - 18)
            draw.line((x1 + ux * at, y1 + uy * at, x1 + ux * stop, y1 + uy * stop), fill=color, width=width)
            at += 27
    else:
        draw.line((x1, y1, x2, y2), fill=color, width=width)
    import math
    ang = math.atan2(y2 - y1, x2 - x1)
    size = 18
    p1 = (x2, y2)
    p2 = (x2 - size * math.cos(ang - 0.48), y2 - size * math.sin(ang - 0.48))
    p3 = (x2 - size * math.cos(ang + 0.48), y2 - size * math.sin(ang + 0.48))
    draw.polygon((p1, p2, p3), fill=color)


def label(draw, x, y, text, color, size=17):
    f = font(size, True)
    box = draw.textbbox((0, 0), text, font=f)
    ww = box[2] + 24
    draw.rounded_rectangle((x, y, x + ww, y + 32), radius=14, fill="#FFFFFF", outline="#DEE6EF", width=1)
    draw.text((x + 12, y + 5), text, font=f, fill=color)


def footer(draw, text):
    draw.text((62, H - 43), text, font=font(17), fill=MUTED)


def save(im, name):
    OUT.mkdir(parents=True, exist_ok=True)
    im.save(OUT / name, format="PNG", optimize=True)


def logical():
    im, d = new_canvas("Arquitectura lógica", "Servicios y flujos principales observados al 22/11/2026")
    card(d, 65, 188, 230, 124, "Usuarios", "Navegador y cliente VPN", PURPLE)
    card(d, 350, 188, 250, 124, "DNS + TM", "andeslog-erp.wimiline.com", PURPLE, "1 destino activo", 19)
    card(d, 655, 188, 220, 124, "ALB", "HTTPS 443 · readiness 8443", AWS, "AWS", 18)
    card(d, 930, 188, 270, 124, "ERP Auto Scaling", "2 EC2 en AZ distintas · worker outbox", AWS, "AWS", 19)
    card(d, 1265, 188, 235, 124, "RDS PostgreSQL", "Multi-AZ · cifrado · 7 días", AWS, "AWS", 19)
    arrow(d, (295, 250), (350, 250), PURPLE)
    arrow(d, (600, 250), (655, 250), PURPLE)
    arrow(d, (875, 250), (930, 250), AWS)
    arrow(d, (1200, 250), (1265, 250), AWS)

    group(d, 620, 382, 930, 282, "FLUJO DE EVENTOS", AZURE, "#F8FCFF")
    card(d, 665, 455, 230, 126, "Outbox ERP", "Evento guardado junto a la transacción", AWS, body_size=18)
    card(d, 970, 455, 245, 126, "Azure Function", "HTTPS + HMAC · identidad administrada", AZURE, body_size=18)
    card(d, 1290, 455, 210, 126, "Blob erp-events", "Privado por PE", AZURE, body_size=18)
    arrow(d, (895, 518), (970, 518), GREEN)
    arrow(d, (1215, 518), (1290, 518), GREEN)

    group(d, 65, 700, 1485, 260, "FLUJO DE ARCHIVOS", PURPLE, "#FBFAFF")
    card(d, 105, 748, 305, 80, "Cliente Windows", "VPN P2S · 172.30.60.0/24", PURPLE, body_size=17)
    card(d, 515, 748, 305, 80, "Azure Files PE", "10.20.11.4 · SMB TCP 445", AZURE, body_size=17)
    card(d, 925, 748, 300, 80, "Share andeslog", "Chile Central · ZRS", AZURE, body_size=17)
    arrow(d, (410, 788), (515, 788), PURPLE)
    arrow(d, (820, 788), (925, 788), AZURE)
    card(d, 105, 850, 305, 78, "Routers AWS", "10.10.11/12 · Tailscale", AWS, body_size=17)
    card(d, 515, 850, 305, 78, "Mesh Tailscale", "2 AWS + 3 Azure routers", PURPLE, body_size=17)
    card(d, 925, 850, 300, 78, "Routers Azure", "Rutas 10.20.11.4/32", AZURE, body_size=17)
    arrow(d, (410, 889), (515, 889), AWS)
    arrow(d, (820, 889), (925, 889), PURPLE)
    arrow(d, (1075, 850), (660, 828), AZURE, 3)
    footer(d, "La continuidad regional de RDS y Files requiere restauración o activación manual; Traffic Manager mantiene un único endpoint AWS.")
    save(im, "figura_01_arquitectura_logica.png")


def physical():
    im, d = new_canvas("Arquitectura física / cloud", "Distribución regional de los recursos desplegados; redundancia y rutas se detallan en las figuras siguientes")
    card(d, 565, 166, 670, 125, "Entrada pública", "DNS autoritativo → andeslog-erp-20261122-7f9c6e.trafficmanager.net → ALB AWS", PURPLE, body_size=19)
    group(d, 62, 315, 522, 610, "AWS · us-east-1", AWS, "#FFFCF6")
    group(d, 610, 315, 520, 610, "AZURE · CHILE CENTRAL", AZURE, "#F6FBFF")
    group(d, 1155, 315, 282, 610, "AZURE · WEST US 2", AZURE, "#F6FBFF")
    group(d, 1462, 315, 275, 610, "AZURE · MÉXICO CENTRAL", AZURE, "#F6FBFF")
    # AWS
    card(d, 92, 392, 220, 152, "AZ us-east-1a", "EC2 ERP + router\nsubred privada app-a", AWS, body_size=18)
    card(d, 333, 392, 220, 152, "AZ us-east-1b", "EC2 ERP + router\nsubred privada app-b", AWS, body_size=18)
    card(d, 92, 575, 461, 130, "ALB + NAT Gateway ×2", "Subredes públicas; targets privados en dos AZ", AWS, body_size=18)
    card(d, 92, 735, 461, 140, "RDS PostgreSQL 16.15", "Multi-AZ privado · backup regional us-west-2", AWS, body_size=18)
    # Chile
    card(d, 638, 392, 462, 118, "VNet 10.20.0.0/16", "VPN Gateway P2S activo-activo", AZURE, body_size=18)
    card(d, 638, 535, 462, 126, "Azure Files primario", "ZRS · PE 10.20.11.4 · público deshabilitado", AZURE, body_size=18)
    card(d, 638, 687, 462, 158, "Routers Tailscale", "10.20.30.4/.5/.6\nA: B2als_v2 · B/C: DS1_v2", AZURE, body_size=18)
    # West
    card(d, 1181, 392, 230, 150, "VNet 10.30/16", "Flex Function + Files DR Timer\nsubred 10.30.0.0/27", AZURE, body_size=17)
    card(d, 1181, 570, 230, 175, "Blob de eventos", "ZRS · Private Endpoint\nShared Key off\ncontenedor privado", AZURE, body_size=18)
    card(d, 1181, 776, 230, 96, "Backup Blob", "ZRS · OAuth · privado", AZURE, body_size=18)
    # Mexico
    card(d, 1485, 392, 229, 155, "VNet 10.22/16", "Share de recuperación\nZRS · activación manual", AZURE, body_size=18)
    card(d, 1485, 575, 229, 155, "Files DR PE", "Approved\nred pública deshabilitada", AZURE, body_size=18)
    card(d, 1485, 758, 229, 114, "Destino réplica", "Share ZRS; promoción manual", AZURE, body_size=17)
    arrow(d, (312, 468), (333, 468), AWS, 4)
    arrow(d, (875, 661), (875, 687), PURPLE, 4)
    arrow(d, (1295, 542), (1295, 570), AZURE, 4)
    arrow(d, (1598, 730), (1598, 758), AZURE, 4)
    footer(d, "Los respaldos de RDS se replican a Oregon (us-west-2); no hay cómputo ERP regional activo allí.")
    save(im, "figura_02_arquitectura_fisica.png")


def aws_arch():
    im, d = new_canvas("Arquitectura AWS", "VPC productiva del laboratorio · us-east-1 · corte de verificación: 22/11/2026")
    group(d, 62, 176, 1674, 735, "VPC ANDESLOG-LAB · 10.10.0.0/16", AWS, "#FFFCF6")
    # public lane
    group(d, 92, 258, 1606, 160, "SUBREDES PÚBLICAS", "#D98609", "#FFFDF8")
    card(d, 126, 324, 330, 74, "ALB · 80 / 443 / 8443", "", AWS, body_size=17)
    card(d, 572, 324, 330, 74, "NAT Gateway · AZ-a", "", AWS, body_size=17)
    card(d, 1018, 324, 330, 74, "NAT Gateway · AZ-b", "", AWS, body_size=17)
    label(d, 1390, 343, "IGW", AWS)
    # app lane
    group(d, 92, 444, 1606, 205, "SUBREDES PRIVADAS DE APLICACIÓN", "#E3A52A", "#FFFEFA")
    card(d, 126, 510, 600, 111, "AZ us-east-1a · app-a 10.10.11.0/24", "ERP EC2 · router Tailscale AWS-a · IPs privadas no fijas para ASG", AWS, body_size=18)
    card(d, 1064, 510, 600, 111, "AZ us-east-1b · app-b 10.10.12.0/24", "ERP EC2 · router Tailscale AWS-b · IPs privadas no fijas para ASG", AWS, body_size=18)
    # database lane
    group(d, 92, 675, 1010, 178, "SUBREDES PRIVADAS DE DATOS", "#B87507", "#FFFEFA")
    card(d, 130, 737, 910, 91, "RDS PostgreSQL 16.15 · db.t3.micro · Multi-AZ", "data-a 10.10.21.0/24 + data-b 10.10.22.0/24 · no público · cifrado · retención 7 días", AWS, body_size=18)
    card(d, 1147, 692, 515, 145, "RECUPERACIÓN REGIONAL", "Backup automático replicado a us-west-2.\nLa métrica de edad superó 300 s al verificar.", RED, body_size=18)
    # connection arrows / labels
    arrow(d, (290, 398), (290, 510), AWS, 5)
    arrow(d, (470, 398), (470, 510), AWS, 5)
    arrow(d, (1220, 398), (1220, 510), AWS, 5)
    arrow(d, (1450, 398), (1450, 510), AWS, 5)
    arrow(d, (426, 621), (426, 737), AWS, 5)
    arrow(d, (1360, 621), (930, 737), AWS, 5)
    footer(d, "ASG: min=2 / desired=2 / max=3. Los IP del ASG rotan; ambas instancias estaban InService y saludables en AZ distintas.")
    save(im, "figura_03_arquitectura_aws.png")


def azure_arch():
    im, d = new_canvas("Arquitectura Azure", "Recursos, red y controles observados en la suscripción de laboratorio al 22/11/2026")
    group(d, 62, 183, 570, 725, "CHILE CENTRAL · VNET 10.20/16", AZURE, "#F6FBFF")
    group(d, 662, 183, 550, 725, "WEST US 2 · VNET 10.30/16", AZURE, "#F6FBFF")
    group(d, 1242, 183, 495, 725, "MÉXICO CENTRAL · VNET 10.22/16", AZURE, "#F6FBFF")
    # Chile
    card(d, 94, 261, 505, 124, "VPN Gateway andeslog-lab-vpngw", "VpnGw1AZ · P2S OpenVPN/Entra ID · active-active", AZURE, body_size=18)
    card(d, 94, 410, 505, 139, "Azure Files andeslogfs051e827322d", "Share andeslog · ZRS · público off · PE 10.20.11.4", AZURE, body_size=18)
    card(d, 94, 573, 505, 152, "Routers Tailscale · 10.20.30.4–.6", "A Standard_B2als_v2 · B/C Standard_DS1_v2\nSubnet 10.20.30.0/27", AZURE, body_size=18)
    card(d, 94, 749, 505, 105, "Blob backups", "andeslog051e827322d34 · ZRS · OAuth · container privado", GREEN, body_size=17)
    # West
    card(d, 694, 261, 486, 143, "ERP Function Flex", "andesloglab-erp-051e8273 · HTTPS/HMAC + Timer Files DR · identidad administrada", AZURE, body_size=17)
    card(d, 694, 430, 486, 185, "Eventos Blob", "andesloge051e827322d · ZRS\nRed pública off · Shared Key off\nPE aprobado · erp-events privado", AZURE, body_size=18)
    card(d, 694, 641, 486, 132, "Function host storage", "andeslogh051e827322d · requerido para el runtime\nRed y Shared Key habilitadas", GREEN, body_size=17)
    # Mexico
    card(d, 1274, 261, 431, 156, "Azure Files DR", "andesldr5bbe914cee071930\nShare andeslog · ZRS · público off", AZURE, body_size=18)
    card(d, 1274, 443, 431, 142, "Private Endpoint", "Approved · DNS privado\nred pública deshabilitada", AZURE, body_size=18)
    card(d, 1274, 611, 431, 161, "Recuperación manual", "La Function de West US 2 actualiza este share por FileREST/OAuth. La activación requiere un procedimiento manual.", PURPLE, body_size=17)
    arrow(d, (938, 404), (938, 430), AZURE, 5)
    arrow(d, (599, 480), (694, 330), PURPLE, 5)
    arrow(d, (350, 573), (350, 549), PURPLE, 5)
    arrow(d, (1180, 330), (1274, 330), PURPLE, 5)
    footer(d, "Los recursos Blob de respaldo y de eventos tienen perfiles de red distintos; el acceso a Files usa Shared Key por SMB a través de red privada.")
    save(im, "figura_04_arquitectura_azure.png")


def multicloud():
    im, d = new_canvas("Arquitectura multicloud final", "Tres flujos separados: entrada web, eventos de negocio y archivos compartidos")
    # Cloud boundaries
    group(d, 95, 185, 705, 715, "AWS · us-east-1", AWS, "#FFFCF6")
    group(d, 1000, 185, 710, 715, "AZURE", AZURE, "#F6FBFF")
    card(d, 405, 154, 955, 105, "DNS wimiline → Traffic Manager nuevo", "Autoritativo apunta al perfil nuevo; cachés públicos aún diferían. 1 endpoint AWS Online.", PURPLE, body_size=18)
    card(d, 135, 298, 270, 124, "ALB HTTPS", "443 · 8443 probe", AWS, body_size=18)
    card(d, 465, 298, 286, 124, "ERP ×2 + RDS", "2 AZ · PostgreSQL Multi-AZ", AWS, body_size=18)
    arrow(d, (405, 360), (465, 360), AWS, 5)
    arrow(d, (882, 258), (270, 298), PURPLE, 5)
    arrow(d, (751, 360), (1000, 360), GREEN, 5)
    label(d, 787, 322, "Evento HTTPS + HMAC", GREEN, 15)
    card(d, 1053, 298, 278, 124, "Function Flex", "HTTPS · identidad administrada", AZURE, body_size=18)
    card(d, 1372, 298, 286, 124, "Blob erp-events", "PE · privado · Shared Key off", AZURE, body_size=18)
    arrow(d, (1331, 360), (1372, 360), GREEN, 5)

    card(d, 135, 525, 270, 132, "Routers AWS", "10.10.11/24 + .12/24", PURPLE, body_size=18)
    card(d, 465, 525, 286, 132, "Tailscale mesh", "Rutas aprobadas\nWireGuard cifrado", PURPLE, body_size=18)
    card(d, 1053, 525, 278, 132, "Routers Azure", "10.20.30.4–.6", PURPLE, body_size=18)
    card(d, 1372, 525, 286, 132, "Azure Files PE", "10.20.11.4 · TCP 445", AZURE, body_size=18)
    arrow(d, (405, 590), (465, 590), PURPLE, 5)
    arrow(d, (751, 590), (1053, 590), PURPLE, 5)
    arrow(d, (1331, 590), (1372, 590), PURPLE, 5)
    label(d, 808, 548, "SMB 3.02", PURPLE, 15)

    card(d, 135, 744, 616, 110, "Personal remoto", "Cliente Windows → Azure VPN P2S → Files PE 10.20.11.4", PURPLE, body_size=18)
    arrow(d, (751, 800), (1000, 800), PURPLE, 5)
    card(d, 1053, 744, 605, 110, "Share corporativo", "Share andeslog · autenticación SMB · Files ZRS", AZURE, body_size=18)
    footer(d, "No existe failover regional automático del ERP: el backup de RDS requiere restauración y el share de México requiere activación manual.")
    save(im, "figura_05_arquitectura_multicloud.png")


def topology():
    im, d = new_canvas("Topología de red y direccionamiento", "CIDR vigentes en Terraform; flechas muestran los caminos de aplicación y administración")
    group(d, 60, 185, 510, 725, "AWS VPC · 10.10.0.0/16", AWS, "#FFFCF6")
    group(d, 630, 185, 480, 725, "AZURE CHILE · 10.20.0.0/16", AZURE, "#F6FBFF")
    group(d, 1170, 185, 280, 725, "AZURE WEST · 10.30/16", AZURE, "#F6FBFF")
    group(d, 1510, 185, 230, 725, "MÉXICO · 10.22.0.0/16", AZURE, "#F6FBFF")
    # AWS
    card(d, 91, 260, 448, 117, "Públicas · 10.10.1/24 + 10.10.2/24", "ALB · NAT por AZ", AWS, body_size=17)
    card(d, 91, 402, 448, 132, "App-a / App-b · 10.10.11/24 + 10.10.12/24", "ERP y routers AWS · TCP 8080 desde ALB", AWS, body_size=16)
    card(d, 91, 559, 448, 132, "Datos · 10.10.21/24 + 10.10.22/24", "RDS Multi-AZ · TCP 5432 desde SG app", AWS, body_size=17)
    # Azure Chile
    card(d, 659, 260, 422, 111, "GatewaySubnet · 10.20.255.0/27", "VPN P2S · pool 172.30.60.0/24", AZURE, body_size=17)
    card(d, 659, 394, 422, 111, "Files PE · 10.20.11.4", "SMB TCP 445 · DNS privatelink.file.core.windows.net", AZURE, body_size=16)
    card(d, 659, 528, 422, 111, "Routers · 10.20.30.0/27", "Azure .4–.6 · rutas Tailscale aprobadas", PURPLE, body_size=17)
    card(d, 659, 662, 422, 111, "DNS inbound · 10.20.254.4", "Azure Private DNS Resolver", AZURE, body_size=17)
    # Integration and DR
    card(d, 1192, 260, 236, 156, "Function subnet", "10.30.0.0/27\nFlex Consumption", AZURE, body_size=17)
    card(d, 1192, 442, 236, 170, "Blob PE subnet", "10.30.1.0/27\nEvents Blob private", AZURE, body_size=17)
    card(d, 1530, 260, 190, 156, "Files DR VNet", "Share ZRS\nPrivate Endpoint", AZURE, body_size=17)
    card(d, 1530, 442, 190, 170, "DNS + peering", "10.22/16\npeered to primary", AZURE, body_size=17)
    # Network paths
    arrow(d, (539, 468), (659, 582), PURPLE, 6)
    arrow(d, (870, 528), (870, 505), PURPLE, 5)
    arrow(d, (570, 162), (1192, 162), GREEN, 5)
    label(d, 807, 142, "HTTPS / HMAC", GREEN, 15)
    arrow(d, (1110, 700), (1170, 515), AZURE, 4, dashed=True)
    arrow(d, (1450, 515), (1510, 515), AZURE, 4, dashed=True)
    footer(d, "El tráfico AWS–Azure de negocio usa HTTPS; SMB usa routers Tailscale. No dibujar una VPN IPsec entre nubes: no forma parte del camino activo.")
    save(im, "figura_06_topologia_red.png")


if __name__ == "__main__":
    logical()
    physical()
    aws_arch()
    azure_arch()
    multicloud()
    topology()
    print(f"Diagramas generados en: {OUT}")
