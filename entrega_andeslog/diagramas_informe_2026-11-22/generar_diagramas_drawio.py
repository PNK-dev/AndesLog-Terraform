"""Build editable diagrams.net files and matching SVG previews for the AndesLog report.

The provider icons are copied from the official AWS and Microsoft Azure icon packs.
The diagrams themselves are authored here and remain editable in diagrams.net.
"""
from __future__ import annotations

import base64
import html
import re
import zipfile
from dataclasses import dataclass, field
from pathlib import Path
from typing import Iterable
from xml.etree import ElementTree as ET


HERE = Path(__file__).resolve().parent
ICON_DIR = HERE / "iconos_oficiales"
TEMP_ICONS = Path.home() / "AppData/Local/Temp/andeslog_icons"
WIDTH, HEIGHT = 1600, 900

AWS_ZIP = TEMP_ICONS / "aws-icons.zip"
AZURE_ZIP = TEMP_ICONS / "azure-icons.zip"

ICON_SPECS = {
    "aws_ec2": (AWS_ZIP, "Arch_Amazon-EC2_64.svg", "AWS"),
    "aws_asg": (AWS_ZIP, "Arch_Amazon-EC2-Auto-Scaling_64.svg", "AWS"),
    "aws_alb": (AWS_ZIP, "Arch_Elastic-Load-Balancing_64.svg", "AWS"),
    "aws_rds": (AWS_ZIP, "Arch_Amazon-RDS_64.svg", "AWS"),
    "aws_cloudwatch": (AWS_ZIP, "Arch_Amazon-CloudWatch_64.svg", "AWS"),
    "aws_lambda": (AWS_ZIP, "Arch_AWS-Lambda_64.svg", "AWS"),
    "aws_s2s_vpn": (AWS_ZIP, "Arch_AWS-Site-to-Site-VPN_64.svg", "AWS"),
    "aws_client_vpn": (AWS_ZIP, "Arch_AWS-Client-VPN_64.svg", "AWS"),
    "aws_nat": (AWS_ZIP, "Res_Amazon-VPC_NAT-Gateway_48.svg", "AWS"),
    "aws_igw": (AWS_ZIP, "Res_Amazon-VPC_Internet-Gateway_48.svg", "AWS"),
    "azure_vnet": (AZURE_ZIP, "10061-icon-service-Virtual-Networks.svg", "Azure"),
    "azure_vpngw": (AZURE_ZIP, "10063-icon-service-Virtual-Network-Gateways.svg", "Azure"),
    "azure_storage": (AZURE_ZIP, "10086-icon-service-Storage-Accounts.svg", "Azure"),
    "azure_private_endpoint": (AZURE_ZIP, "02579-icon-service-Private-Endpoints.svg", "Azure"),
    "azure_traffic_manager": (AZURE_ZIP, "10065-icon-service-Traffic-Manager-Profiles.svg", "Azure"),
    "azure_function": (AZURE_ZIP, "10029-icon-service-Function-Apps.svg", "Azure"),
    "azure_files": (AZURE_ZIP, "10838-icon-service-Storage-Azure-Files.svg", "Azure"),
    "azure_blob": (AZURE_ZIP, "10780-icon-service-Blob-Block.svg", "Azure"),
    "azure_vm": (AZURE_ZIP, "10021-icon-service-Virtual-Machine.svg", "Azure"),
}

THEMES = {
    "aws": {"stroke": "#E79A16", "fill": "#FFF7E8", "head": "#FFF0D3", "text": "#9A5B00"},
    "azure": {"stroke": "#1382D1", "fill": "#F1F8FE", "head": "#E5F2FC", "text": "#075A97"},
    "violet": {"stroke": "#7955C7", "fill": "#F7F3FF", "head": "#EEE7FC", "text": "#5634A2"},
    "green": {"stroke": "#29865B", "fill": "#F1FAF5", "head": "#E4F4EB", "text": "#176440"},
    "slate": {"stroke": "#687B90", "fill": "#F5F7FA", "head": "#EAF0F5", "text": "#34485D"},
}


def extract_icons() -> dict[str, Path]:
    ICON_DIR.mkdir(parents=True, exist_ok=True)
    result: dict[str, Path] = {}
    for key, (archive, filename, provider) in ICON_SPECS.items():
        target = ICON_DIR / f"{key}.svg"
        if not target.exists():
            if not archive.exists():
                raise FileNotFoundError(f"Official icon package not found: {archive}")
            with zipfile.ZipFile(archive) as zf:
                candidates = [name for name in zf.namelist() if name.lower().endswith(filename.lower()) and "__macosx" not in name.lower()]
                if not candidates:
                    raise FileNotFoundError(f"{filename} not found in {archive.name}")
                target.write_bytes(zf.read(candidates[0]))
        result[key] = target
    (ICON_DIR / "README.txt").write_text(
        "Provider architecture icons are embedded in each .drawio file.\n"
        "AWS assets: AWS Architecture Icon Package 07312026, from https://aws.amazon.com/architecture/icons/\n"
        "Azure assets: Azure Public Service Icons V25, from https://learn.microsoft.com/azure/architecture/icons/\n"
        "The icons are used in an architecture diagram for an academic project.\n",
        encoding="utf-8",
    )
    return result


ICONS = extract_icons()


def svg_icon_data(key: str) -> str:
    return base64.b64encode(ICONS[key].read_bytes()).decode("ascii")


@dataclass
class Panel:
    name: str
    x: int
    y: int
    w: int
    h: int
    theme: str = "slate"
    subtitle: str = ""


@dataclass
class Node:
    ident: str
    title: str
    subtitle: str
    x: int
    y: int
    w: int
    h: int
    icon: str | None = None
    theme: str = "slate"


@dataclass
class Edge:
    source: str
    target: str
    label: str = ""
    theme: str = "slate"
    dashed: bool = False
    points: list[tuple[int, int]] = field(default_factory=list)
    source_side: str = "right"
    target_side: str = "left"


class Diagram:
    def __init__(self, filename: str, title: str, subtitle: str, note: str):
        self.filename = filename
        self.title = title
        self.subtitle = subtitle
        self.note = note
        self.panels: list[Panel] = []
        self.nodes: list[Node] = []
        self.edges: list[Edge] = []
        self.labels: list[tuple[str, int, int, int, str]] = []

    def panel(self, name: str, x: int, y: int, w: int, h: int, theme: str = "slate", subtitle: str = ""):
        self.panels.append(Panel(name, x, y, w, h, theme, subtitle))

    def node(self, ident: str, title: str, subtitle: str, x: int, y: int, w: int, h: int = 102, icon: str | None = None, theme: str = "slate"):
        self.nodes.append(Node(ident, title, subtitle, x, y, w, h, icon, theme))

    def edge(self, source: str, target: str, label: str = "", theme: str = "slate", dashed: bool = False, points: Iterable[tuple[int, int]] = (), source_side: str = "right", target_side: str = "left"):
        # Port and protocol details live in the cards; blank edge labels keep
        # connectors from colliding with compact service icons or card titles.
        self.edges.append(Edge(source, target, "", theme, dashed, list(points), source_side, target_side))

    def label(self, text: str, x: int, y: int, width: int = 300, color: str = "#586A7C"):
        self.labels.append((text, x, y, width, color))

    def render_svg(self, path: Path):
        pieces = [f'''<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="{WIDTH}" height="{HEIGHT}" viewBox="0 0 {WIDTH} {HEIGHT}">
<defs>
  <marker id="arrow" markerWidth="12" markerHeight="12" refX="10" refY="6" orient="auto"><path d="M1,1 L11,6 L1,11 Z" fill="context-stroke"/></marker>
  <filter id="soft" x="-10%" y="-10%" width="120%" height="120%"><feDropShadow dx="0" dy="2" stdDeviation="3" flood-color="#17324D" flood-opacity=".08"/></filter>
</defs>
<rect width="1600" height="900" fill="#FFFFFF"/>
<text x="58" y="58" font-family="Arial, sans-serif" font-size="31" font-weight="700" fill="#15324B">{html.escape(self.title)}</text>
<text x="60" y="91" font-family="Arial, sans-serif" font-size="17" fill="#607386">{html.escape(self.subtitle)}</text>
<line x1="60" y1="112" x2="1540" y2="112" stroke="#DCE4EB" stroke-width="1.5"/>
''']
        for p in self.panels:
            th = THEMES[p.theme]
            pieces.append(f'<rect x="{p.x}" y="{p.y}" width="{p.w}" height="{p.h}" rx="18" fill="{th["fill"]}" stroke="{th["stroke"]}" stroke-width="2"/>')
            pieces.append(f'<path d="M {p.x+18} {p.y} H {p.x+p.w-18} Q {p.x+p.w} {p.y} {p.x+p.w} {p.y+18} V {p.y+53} H {p.x} V {p.y+18} Q {p.x} {p.y} {p.x+18} {p.y} Z" fill="{th["head"]}"/>')
            pieces.append(f'<text x="{p.x+19}" y="{p.y+34}" font-family="Arial, sans-serif" font-size="17" font-weight="700" fill="{th["text"]}">{html.escape(p.name)}</text>')
            if p.subtitle:
                pieces.append(f'<text x="{p.x+p.w-16}" y="{p.y+33}" text-anchor="end" font-family="Arial, sans-serif" font-size="12" fill="#627589">{html.escape(p.subtitle)}</text>')
        # Draw connectors behind the cards.
        nmap = {n.ident: n for n in self.nodes}
        for e in self.edges:
            a, b = nmap[e.source], nmap[e.target]
            def anchor(n: Node, side: str):
                if side == "top": return (n.x+n.w/2, n.y)
                if side == "bottom": return (n.x+n.w/2, n.y+n.h)
                if side == "left": return (n.x, n.y+n.h/2)
                return (n.x+n.w, n.y+n.h/2)
            start, end = anchor(a, e.source_side), anchor(b, e.target_side)
            if e.points:
                coords = [start, *e.points, end]
            elif e.source_side == "bottom" and e.target_side == "top":
                mid_y = (start[1] + end[1]) / 2
                coords = [start, (start[0], mid_y), (end[0], mid_y), end]
            elif e.source_side == "top" and e.target_side == "bottom":
                mid_y = (start[1] + end[1]) / 2
                coords = [start, (start[0], mid_y), (end[0], mid_y), end]
            elif e.source_side == "bottom" and e.target_side == "bottom":
                mid_y = max(start[1], end[1]) + 20
                coords = [start, (start[0], mid_y), (end[0], mid_y), end]
            elif b.x >= a.x + a.w:
                coords = [start, end]
            elif b.y >= a.y + a.h:
                mid_y = (start[1] + end[1]) / 2
                coords = [start, (start[0], mid_y), (end[0], mid_y), end]
            else:
                mid_y = (start[1] + end[1]) / 2
                coords = [start, (start[0], mid_y), (end[0], mid_y), end]
            path_d = "M " + " L ".join(f"{x:g} {y:g}" for x, y in coords)
            th = THEMES[e.theme]
            dash = ' stroke-dasharray="8 7"' if e.dashed else ""
            pieces.append(f'<path d="{path_d}" fill="none" stroke="{th["stroke"]}" stroke-width="2.6"{dash} marker-end="url(#arrow)"/>')
        for n in self.nodes:
            th = THEMES[n.theme]
            pieces.append(f'<rect x="{n.x}" y="{n.y}" width="{n.w}" height="{n.h}" rx="14" fill="#FFFFFF" stroke="{th["stroke"]}" stroke-width="1.7" filter="url(#soft)"/>')
            if n.icon:
                data = svg_icon_data(n.icon)
                ix, iy = n.x+14, n.y+(n.h-58)//2
                pieces.append(f'<image x="{ix}" y="{iy}" width="58" height="58" href="data:image/svg+xml;base64,{data}"/>')
                text_x = n.x+84
                text_w = n.w-99
            else:
                text_x = n.x+18
                text_w = n.w-32
            title_lines = n.title.split("\n")
            subtitle_lines = n.subtitle.split("\n")
            total = 21*len(title_lines) + 17*len(subtitle_lines)
            y0 = n.y + (n.h-total)/2 + 17
            for i, line in enumerate(title_lines):
                pieces.append(f'<text x="{text_x}" y="{y0+i*21}" font-family="Arial, sans-serif" font-size="15" font-weight="700" fill="#18344D">{html.escape(line)}</text>')
            sy = y0 + len(title_lines)*21 + 1
            for i, line in enumerate(subtitle_lines):
                pieces.append(f'<text x="{text_x}" y="{sy+i*17}" font-family="Arial, sans-serif" font-size="11.5" fill="#627589">{html.escape(line)}</text>')
        for label, x, y, width, color in self.labels:
            pieces.append(f'<text x="{x}" y="{y}" text-anchor="start" font-family="Arial, sans-serif" font-size="13" font-weight="700" letter-spacing=".5" fill="{color}">{html.escape(label.upper())}</text>')
        pieces.append(f'<line x1="60" y1="857" x2="1540" y2="857" stroke="#E2E8EE"/><text x="60" y="881" font-family="Arial, sans-serif" font-size="11" fill="#718296">{html.escape(self.note)}</text><text x="1540" y="881" text-anchor="end" font-family="Arial, sans-serif" font-size="11" fill="#718296">AndesLog · 22/11/2026</text></svg>')
        path.write_text("\n".join(pieces), encoding="utf-8")

    def render_drawio(self, path: Path):
        mxfile = ET.Element("mxfile", {"host": "app.diagrams.net", "modified": "2026-11-22T12:00:00.000Z", "agent": "AndesLog", "version": "24.7.17", "type": "device"})
        diagram = ET.SubElement(mxfile, "diagram", {"id": re.sub(r"[^a-z0-9]+", "-", self.filename.lower()).strip("-"), "name": self.title})
        model = ET.SubElement(diagram, "mxGraphModel", {"dx": "1600", "dy": "900", "grid": "1", "gridSize": "10", "guides": "1", "tooltips": "1", "connect": "1", "arrows": "1", "fold": "1", "page": "1", "pageScale": "1", "pageWidth": str(WIDTH), "pageHeight": str(HEIGHT), "math": "0", "shadow": "0"})
        root = ET.SubElement(model, "root")
        ET.SubElement(root, "mxCell", {"id": "0"})
        ET.SubElement(root, "mxCell", {"id": "1", "parent": "0"})
        def vertex(ident: str, value: str, style: str, x: int, y: int, w: int, h: int):
            cell = ET.SubElement(root, "mxCell", {"id": ident, "value": value, "style": style, "vertex": "1", "parent": "1"})
            ET.SubElement(cell, "mxGeometry", {"x": str(x), "y": str(y), "width": str(w), "height": str(h), "as": "geometry"})
        vertex("title", html.escape(self.title), "text;html=1;align=left;verticalAlign=middle;fontSize=24;fontStyle=1;fontColor=#15324B;", 58, 20, 1200, 45)
        vertex("subtitle", html.escape(self.subtitle), "text;html=1;align=left;verticalAlign=middle;fontSize=14;fontColor=#607386;", 60, 62, 1440, 35)
        # Regions first so they remain behind connectors and cards.
        for i, p in enumerate(self.panels):
            th = THEMES[p.theme]
            text = f"<b>{html.escape(p.name)}</b>" + (f"<br><font color='#627589' style='font-size:11px'>{html.escape(p.subtitle)}</font>" if p.subtitle else "")
            style = f"rounded=1;whiteSpace=wrap;html=1;fillColor={th['fill']};strokeColor={th['stroke']};strokeWidth=2;verticalAlign=top;align=left;spacingTop=10;spacingLeft=15;fontSize=16;fontColor={th['text']};fontStyle=1;"
            vertex(f"panel{i+1}", text, style, p.x, p.y, p.w, p.h)
        # Edges are graph objects and can be rerouted or restyled in diagrams.net.
        for i, e in enumerate(self.edges):
            th = THEMES[e.theme]
            exits = {"right": (1, .5), "left": (0, .5), "top": (.5, 0), "bottom": (.5, 1)}
            ex, ey = exits[e.source_side]
            ix, iy = exits[e.target_side]
            style = f"edgeStyle=orthogonalEdgeStyle;rounded=1;orthogonalLoop=1;jettySize=auto;html=1;strokeColor={th['stroke']};strokeWidth=2;endArrow=block;endFill=1;exitX={ex};exitY={ey};entryX={ix};entryY={iy};{'dashed=1;' if e.dashed else ''}fontSize=11;fontColor={th['text']};labelBackgroundColor=#FFFFFF;"
            cell = ET.SubElement(root, "mxCell", {"id": f"edge{i+1}", "value": "", "style": style, "edge": "1", "parent": "1", "source": e.source, "target": e.target})
            geom = ET.SubElement(cell, "mxGeometry", {"relative": "1", "as": "geometry"})
            if e.points:
                arr = ET.SubElement(geom, "Array", {"as": "points"})
                for x, y in e.points:
                    ET.SubElement(arr, "mxPoint", {"x": str(x), "y": str(y)})
        for n in self.nodes:
            th = THEMES[n.theme]
            title = "<b>" + "<br>".join(html.escape(s) for s in n.title.split("\n")) + "</b>"
            subtitle = "<br><font color='#627589' style='font-size:10px'>" + "<br>".join(html.escape(s) for s in n.subtitle.split("\n")) + "</font>" if n.subtitle else ""
            value = title + subtitle
            style = f"rounded=1;whiteSpace=wrap;html=1;fillColor=#FFFFFF;strokeColor={th['stroke']};strokeWidth=2;align=left;verticalAlign=middle;spacingLeft={76 if n.icon else 16};spacingRight=10;fontSize=13;fontColor=#18344D;"
            vertex(n.ident, value, style, n.x, n.y, n.w, n.h)
            if n.icon:
                data = svg_icon_data(n.icon)
                imgstyle = f"shape=image;image=data:image/svg+xml;base64,{data};aspect=fixed;imageAspect=0;verticalLabelPosition=bottom;verticalAlign=top;"
                vertex(n.ident+"_icon", "", imgstyle, n.x+12, n.y+(n.h-58)//2, 58, 58)
        for i, (text, x, y, width, color) in enumerate(self.labels):
            vertex(f"label{i+1}", html.escape(text.upper()), f"text;html=1;align=left;verticalAlign=middle;fontSize=11;fontStyle=1;fontColor={color};", x, y-18, width, 25)
        vertex("footer", html.escape(self.note + " · AndesLog · 22/11/2026"), "text;html=1;align=left;verticalAlign=middle;fontSize=9;fontColor=#718296;", 60, 858, 1450, 24)
        ET.indent(mxfile, space="  ")
        ET.ElementTree(mxfile).write(path, encoding="utf-8", xml_declaration=True)

    def save(self):
        svg = HERE / f"{self.filename}.svg"
        drawio = HERE / f"{self.filename}.drawio"
        self.render_svg(svg)
        self.render_drawio(drawio)
        return svg, drawio


def make_diagrams() -> list[Diagram]:
    ds: list[Diagram] = []

    d = Diagram("figura_01_arquitectura_logica", "Arquitectura lógica y flujos", "ERP AndesLog · servicios y caminos principales observados al 22/11/2026", "Los colores distinguen AWS, Azure y las rutas privadas. La comprobación funcional de eventos/SMB corresponde a pruebas del 19/11/2026.")
    d.label("01 · Acceso y datos", 68, 139)
    d.node("usuario", "Usuarios", "HTTPS / navegación y VPN", 70, 160, 250, 110, None, "slate")
    d.node("tm", "Azure Traffic Manager", "Perfil nuevo · endpoint AWS activo", 370, 160, 250, 110, "azure_traffic_manager", "azure")
    d.node("alb", "ALB", "andeslog-lab-alb · 80/443\nprobe 8443 · targets 8080", 670, 160, 250, 110, "aws_alb", "aws")
    d.node("erp", "ERP Auto Scaling", "2 × t3.micro · 2 AZ\nHTTP 8080", 970, 160, 250, 110, "aws_asg", "aws")
    d.node("rds", "RDS PostgreSQL", "16.15 · Multi-AZ\nprivado · retención 7 d", 1270, 160, 250, 110, "aws_rds", "aws")
    d.edge("usuario", "tm", "DNS / HTTPS")
    d.edge("tm", "alb", "un endpoint AWS", "azure")
    d.edge("alb", "erp", "targets saludables", "aws")
    d.edge("erp", "rds", "TCP 5432", "aws")
    d.label("02 · Integración de eventos", 68, 344, 380, "#176440")
    d.node("outbox", "Outbox y worker ERP", "Evento persistido en PostgreSQL", 80, 365, 320, 110, "aws_ec2", "aws")
    d.node("function", "Azure Function Flex", "HTTPS + HMAC\nidentidad administrada", 455, 365, 320, 110, "azure_function", "azure")
    d.node("blob", "Blob de eventos", "West US 2 · ZRS · PE\nShared Key deshabilitada", 830, 365, 320, 110, "azure_blob", "azure")
    d.node("telemetry", "Observabilidad", "CloudWatch / Azure Monitor · alertas", 1205, 365, 320, 110, "aws_cloudwatch", "slate")
    d.edge("outbox", "function", "HTTPS / HMAC", "green")
    d.edge("function", "blob", "red privada", "green")
    d.edge("blob", "telemetry", "métricas y errores", "slate", True)
    d.label("03 · Archivos por rutas autorizadas", 68, 554, 500, "#5634A2")
    d.node("access", "Acceso remoto", "VPN Gateway P2S\npool 172.30.60.0/24", 90, 580, 300, 110, "azure_vpngw", "azure")
    d.node("routers", "Routers de subred", "AWS ×2 + Azure ×3\nrutas aprobadas", 440, 580, 300, 110, "aws_ec2", "violet")
    d.node("tailnet", "Tailscale", "Ruta privada a Azure Files\nSMB TCP 445", 790, 580, 300, 110, "azure_vm", "violet")
    d.node("pe", "Private Link", "PE 10.20.11.4\nsubnet privada", 1140, 580, 210, 110, "azure_private_endpoint", "azure")
    d.node("files", "Azure Files", "share andeslog\nSMB", 1380, 580, 180, 110, "azure_files", "azure")
    d.edge("access", "pe", "P2S", "violet", True, [(390, 730), (1135, 730)], "bottom", "bottom")
    d.edge("routers", "tailnet", "subnet routes", "violet", True)
    d.edge("tailnet", "pe", "Tailscale", "violet", True)
    d.edge("pe", "files", "SMB", "azure")
    ds.append(d)

    d = Diagram("figura_02_arquitectura_fisica", "Arquitectura física multirregional", "Distribución de servicios por proveedor, región y alcance de recuperación al 22/11/2026", "AWS replica los backups de RDS a us-west-2; Azure Files DR en México requiere activación manual. Traffic Manager solo tiene un endpoint AWS activo.")
    d.node("tm2", "Traffic Manager", "Endpoint AWS único", 72, 130, 236, 105, "azure_traffic_manager", "azure")
    d.panel("AWS · us-east-1", 50, 270, 280, 500, "aws", "2 AZ")
    d.panel("AWS · us-west-2", 350, 270, 250, 500, "aws", "DR RDS")
    d.panel("Azure · Chile Central", 620, 270, 300, 500, "azure", "red corporativa")
    d.panel("Azure · West US 2", 940, 270, 290, 500, "azure", "ingesta")
    d.panel("Azure · México Central", 1250, 270, 300, 500, "azure", "Files DR")
    d.node("alb2", "ALB + ERP ASG", "2 EC2 · AZ a/b\n2/2 saludables", 72, 345, 236, 100, "aws_alb", "aws")
    d.node("rds2", "RDS PostgreSQL", "Multi-AZ · datos privados", 72, 490, 236, 100, "aws_rds", "aws")
    d.node("router2", "Routers AWS", "Tailscale · subredes de aplicación", 72, 635, 236, 100, "aws_ec2", "aws")
    d.node("rdsrep", "Backups RDS", "Copia regional\nedad observada >300 s", 363, 430, 224, 120, "aws_rds", "aws")
    d.node("vpn3", "VPN Gateway", "P2S activo-activo · S2S configurado", 640, 345, 260, 100, "azure_vpngw", "azure")
    d.node("files3", "Azure Files primario", "PE 10.20.11.4 · público deshabilitado", 640, 485, 260, 100, "azure_files", "azure")
    d.node("routers3", "Routers Tailscale", "3 Linux VM · 10.20.30.4–.6", 640, 625, 260, 100, "azure_vm", "azure")
    d.node("func3", "Function Flex", "Event ingest + Timer Files DR\nVNet · identidad administrada", 955, 345, 260, 100, "azure_function", "azure")
    d.node("blob3", "Blob erp-events", "ZRS · PE aprobado\nShared Key off", 955, 485, 260, 100, "azure_blob", "azure")
    d.node("host3", "Storage runtime", "Cuenta host · acceso del servicio", 955, 625, 260, 100, "azure_storage", "azure")
    d.node("filesdr", "Share secundario", "ZRS / sincronización\nactivación manual", 1270, 430, 260, 115, "azure_files", "azure")
    d.node("pedr", "Private Endpoint DR", "10.22.11.0/24\npúblico deshabilitado", 1270, 600, 260, 110, "azure_private_endpoint", "azure")
    d.edge("tm2", "alb2", "endpoint AWS", "azure", False, [(318, 240), (318, 335)], "bottom", "top")
    d.edge("rds2", "rdsrep", "replicación de backup", "aws", True, [(305, 540), (340, 540)])
    d.edge("router2", "routers3", "Tailscale / SMB 445", "violet", True, [(320, 775), (610, 775), (610, 675)])
    d.edge("func3", "blob3", "HTTPS + identidad", "green", False, (), "bottom", "top")
    d.edge("files3", "func3", "Timer Files DR", "azure", True, [(920, 535), (920, 395)])
    d.edge("func3", "filesdr", "Files REST / OAuth", "azure", True)
    ds.append(d)

    d = Diagram("figura_03_arquitectura_aws", "Arquitectura AWS del ERP", "VPC andeslog-lab · us-east-1 · configuración observada al 22/11/2026", "Las subredes privadas no reciben tráfico directo desde Internet. La réplica regional permite restaurar datos; no constituye failover automático de la aplicación.")
    d.panel("VPC andeslog-lab · 10.10.0.0/16", 45, 145, 1050, 650, "aws", "us-east-1")
    d.panel("Zona us-east-1a", 75, 320, 480, 430, "slate", "AZ a")
    d.panel("Zona us-east-1b", 585, 320, 480, 430, "slate", "AZ b")
    d.panel("Recuperación regional", 1130, 260, 415, 300, "slate", "us-west-2")
    d.node("alb4", "ALB · andeslog-lab-alb", "listeners 80 → 443 · probe 8443\ntargets privados 8080", 365, 210, 410, 95, "aws_alb", "aws")
    d.node("pub_a", "Subred pública", "10.10.1.0/24\nALB / NAT", 105, 375, 200, 80, "aws_igw", "aws")
    d.node("nat_a", "NAT A", "egress app-a", 330, 375, 200, 80, "aws_nat", "aws")
    d.node("pub_b", "Subred pública", "10.10.2.0/24\nALB / NAT", 615, 375, 200, 80, "aws_igw", "aws")
    d.node("nat_b", "NAT B", "egress app-b", 840, 375, 200, 80, "aws_nat", "aws")
    d.node("app_a", "Aplicación privada", "app-a · 10.10.11.0/24\nERP EC2 + router Tailscale", 105, 490, 425, 105, "aws_asg", "aws")
    d.node("app_b", "Aplicación privada", "app-b · 10.10.12.0/24\nERP EC2 + router Tailscale", 615, 490, 425, 105, "aws_asg", "aws")
    d.node("db_a", "RDS writer / endpoint", "data-a · 10.10.21.0/24\nPostgreSQL 16.15 · cifrado", 105, 625, 425, 110, "aws_rds", "aws")
    d.node("db_b", "RDS standby", "data-b · 10.10.22.0/24\nMulti-AZ · sin IP pública", 615, 625, 425, 110, "aws_rds", "aws")
    d.node("regionaldb", "Automated backup replication", "RDS recovery point en us-west-2\nAlarma si edad supera 300 s", 1155, 345, 365, 125, "aws_rds", "aws")
    d.node("cw4", "CloudWatch", "ASG · ALB · RDS · VPN\nalarma de antigüedad regional", 1155, 610, 365, 110, "aws_cloudwatch", "slate")
    d.edge("alb4", "app_a", "", "aws", False, [(570, 460), (317, 460)], "bottom", "top")
    d.edge("alb4", "app_b", "", "aws", False, [(570, 460), (827, 460)], "bottom", "top")
    d.edge("app_a", "db_a", "", "aws", False, (), "bottom", "top")
    d.edge("app_b", "db_a", "", "aws", False, [(827, 610), (317, 610)], "bottom", "top")
    d.edge("db_a", "db_b", "", "aws", True)
    d.edge("db_b", "regionaldb", "", "aws", True, [(1095, 680), (1095, 520)])
    d.edge("regionaldb", "cw4", "", "slate", True, (), "bottom", "top")
    ds.append(d)

    d = Diagram("figura_04_arquitectura_azure", "Arquitectura Azure por región", "Redes, almacenamiento privado, integración de eventos y recuperación de Files al 22/11/2026", "Shared Key permanece activa en Files para SMB. En Blob de eventos está deshabilitada. La recuperación del share secundario en México es manual y su prueba funcional está pendiente.")
    d.panel("Chile Central", 45, 150, 490, 640, "azure", "VNet 10.20.0.0/16")
    d.panel("West US 2", 555, 150, 490, 640, "azure", "VNet 10.30.0.0/16")
    d.panel("México Central", 1065, 150, 490, 640, "azure", "VNet 10.22.0.0/16")
    d.node("azgw", "VPN Gateway activo-activo", "GatewaySubnet 10.20.255.0/27\nP2S 172.30.60.0/24", 70, 245, 440, 105, "azure_vpngw", "azure")
    d.node("azfiles", "Azure Files · andeslog", "PE 10.20.11.4 · subnet 10.20.11.0/24\nRed pública deshabilitada · ZRS", 70, 390, 440, 110, "azure_files", "azure")
    d.node("azrouters", "Routers Tailscale", "Subnet 10.20.30.0/27 · IP .4–.6\n3 Linux VM · TCP 445 a Files", 70, 545, 440, 105, "azure_vm", "azure")
    d.node("backupblob4", "Azure Blob de respaldos", "OAuth-only · ZRS · contenedor privado\nAcceso de red habilitado para la carga", 70, 690, 440, 75, "azure_storage", "green")
    d.node("function4", "Function Flex + Timer Files DR", "Subnet 10.30.0.0/27 · HMAC\nidentidad administrada", 580, 245, 440, 105, "azure_function", "azure")
    d.node("blob4", "Blob de eventos", "Cuenta andesloge… · ZRS\nPE · público off · Shared Key off", 580, 390, 440, 110, "azure_blob", "azure")
    d.node("eventpe", "Private Endpoint Blob", "Subnet 10.30.1.0/27\nConexión Approved", 580, 545, 440, 105, "azure_private_endpoint", "azure")
    d.node("host4", "Storage host de Function", "Cuenta runtime · contenedor despliegue\nRed y Shared Key para el host", 580, 690, 440, 75, "azure_storage", "slate")
    d.node("drfiles4", "Azure Files secundario", "Cuenta andesldr… · share andeslog\nSincronización según configuración", 1090, 300, 440, 115, "azure_files", "azure")
    d.node("drpe4", "Private Endpoint DR", "Subnet 10.22.11.0/24\nConexión Approved · público off", 1090, 475, 440, 105, "azure_private_endpoint", "azure")
    d.node("drnote4", "Operación de recuperación", "Activación / montaje manual\nRTO y restauración no medidos", 1090, 640, 440, 100, None, "violet")
    d.edge("function4", "blob4", "HTTPS / Blob", "green", False, (), "bottom", "top")
    d.edge("blob4", "eventpe", "Private Link", "azure", False, (), "bottom", "top")
    d.edge("azfiles", "function4", "Timer reads Files", "azure", True, [(535, 445), (535, 297)])
    d.edge("function4", "drfiles4", "Timer writes Files DR", "azure", True)
    d.edge("drfiles4", "drpe4", "acceso privado", "azure", False, (), "bottom", "top")
    d.edge("drpe4", "drnote4", "conmutación manual", "violet", True, (), "bottom", "top")
    ds.append(d)

    d = Diagram("figura_05_arquitectura_multicloud", "Flujos multicloud y límites de continuidad", "Rutas de usuario, aplicación, archivos y recuperación entre AWS y Azure", "Estado al 22/11/2026: eventos y SMB se probaron el 19/11; restauración RDS, failover de Files, RTO y escala bajo carga siguen pendientes. No hay failover regional automático.")
    d.panel("01 · Servicio web y datos · AWS", 50, 145, 1500, 160, "aws", "Traffic Manager tiene un solo destino activo")
    d.node("tm5", "Traffic Manager", "perfil Online\nendpoint AWS", 85, 190, 250, 95, "azure_traffic_manager", "azure")
    d.node("alb5", "ALB", "HTTPS 443 · health probe", 430, 190, 230, 95, "aws_alb", "aws")
    d.node("erp5", "ERP EC2 ×2", "Auto Scaling · AZ a/b", 755, 190, 230, 95, "aws_asg", "aws")
    d.node("rds5", "RDS Multi-AZ", "PostgreSQL · datos", 1080, 190, 230, 95, "aws_rds", "aws")
    d.node("drdb5", "Copia DR", "us-west-2\nrestore manual\nRPO >300 s", 1350, 190, 175, 95, "aws_rds", "aws")
    d.edge("tm5", "alb5", "endpoint único", "azure")
    d.edge("alb5", "erp5", "HTTPS → HTTP privado", "aws")
    d.edge("erp5", "rds5", "TCP 5432", "aws")
    d.edge("rds5", "drdb5", "backup / RPO observado >300 s", "aws", True)
    d.panel("02 · Eventos de negocio · AWS → Azure West US 2", 50, 345, 1500, 150, "green", "HTTPS firmado con HMAC")
    d.node("outbox5", "ERP outbox / worker", "evento guardado en PostgreSQL", 110, 380, 300, 90, "aws_ec2", "aws")
    d.node("func5", "Function Flex", "identidad administrada", 520, 380, 300, 90, "azure_function", "azure")
    d.node("blob5", "Blob erp-events", "ZRS · privado · PE", 930, 380, 300, 90, "azure_blob", "azure")
    d.node("evid5", "Prueba histórica", "evento persistido · 19/11", 1285, 380, 225, 90, None, "green")
    d.edge("outbox5", "func5", "HTTPS + HMAC", "green")
    d.edge("func5", "blob5", "Blob API privada", "green")
    d.edge("blob5", "evid5", "confirmado", "green", True)
    d.panel("03 · Archivos corporativos · acceso privado", 50, 535, 1500, 145, "violet", "Azure Files Chile Central")
    d.node("clients5", "Usuarios VPN P2S", "pool 172.30.60.0/24", 90, 570, 275, 90, "azure_vpngw", "azure")
    d.node("routes5", "Routers AWS + Azure", "Tailscale · rutas aprobadas", 455, 570, 275, 90, "aws_ec2", "violet")
    d.node("pe5", "Private Link", "PE 10.20.11.4", 820, 570, 250, 90, "azure_private_endpoint", "azure")
    d.node("files5", "Azure Files", "SMB TCP 445 · share andeslog", 1160, 570, 315, 90, "azure_files", "azure")
    d.edge("clients5", "pe5", "VPN privada", "violet", True, [(390, 695), (785, 695)], "bottom", "bottom")
    d.edge("routes5", "pe5", "Tailnet", "violet", True)
    d.edge("pe5", "files5", "SMB", "azure")
    d.panel("04 · Recuperación y operación", 50, 715, 1500, 105, "slate", "pendientes y límites declarados")
    d.node("filesdr5", "Azure Files DR · México", "Share secundario · failover manual", 90, 730, 390, 75, "azure_files", "azure")
    d.node("restore5", "Restauración RDS", "Procedimiento disponible · prueba pendiente", 540, 730, 390, 75, "aws_rds", "aws")
    d.node("alerts5", "Monitorización", "Alarma AWS probada · test Azure bloqueado en plan Free", 990, 730, 490, 75, "aws_cloudwatch", "slate")
    d.label("La disponibilidad de los componentes no equivale a una prueba de recuperación integral.", 68, 845, 1150, "#8B4B35")
    ds.append(d)

    d = Diagram("figura_06_topologia_ip", "Topología IP y rutas autorizadas", "CIDR y segmentos relevantes · corte 22/11/2026", "Archivos desde AWS usan Tailscale y SMB 445. La sincronización a México usa peering; la activación de Files DR es manual. No hay túnel IPsec AWS–Azure activo.")
    d.panel("AWS · us-east-1", 45, 145, 520, 650, "aws", "VPC 10.10.0.0/16")
    d.panel("Azure · Chile Central", 585, 145, 465, 650, "azure", "VNet 10.20.0.0/16")
    d.panel("West US 2", 1070, 145, 250, 650, "azure", "10.30.0.0/16")
    d.panel("México", 1340, 145, 215, 650, "azure", "10.22.0.0/16")
    d.node("public6", "Públicas", "10.10.1.0/24\n10.10.2.0/24 · ALB/NAT", 70, 245, 220, 105, "aws_alb", "aws")
    d.node("app6a", "App-a privada", "10.10.11.0/24 · us-east-1a\nERP + router AWS A", 315, 245, 220, 105, "aws_ec2", "aws")
    d.node("app6b", "App-b privada", "10.10.12.0/24 · us-east-1b\nERP + router AWS B", 70, 410, 220, 105, "aws_ec2", "aws")
    d.node("data6", "Datos privados", "10.10.21.0/24\n10.10.22.0/24 · RDS 5432", 315, 410, 220, 105, "aws_rds", "aws")
    d.node("routers6", "Routers Tailscale", "10.20.30.0/27 · .4–.6\nTCP 445 a Files", 610, 245, 415, 105, "azure_vm", "violet")
    d.node("files6", "Azure Files PE", "Subnet 10.20.11.0/24\nIP 10.20.11.4 · SMB 445", 610, 415, 415, 105, "azure_private_endpoint", "azure")
    d.node("vpn6", "GatewaySubnet", "10.20.255.0/27\nP2S pool 172.30.60.0/24", 610, 585, 415, 105, "azure_vpngw", "azure")
    d.node("function6", "Function", "Subnet 10.30.0.0/27\ndelegada · HTTPS", 1095, 245, 200, 105, "azure_function", "azure")
    d.node("blobpe6", "Blob PE subnet", "10.30.1.0/27\nPrivate Link", 1095, 415, 200, 105, "azure_private_endpoint", "azure")
    d.node("mexpe6", "Files DR PE", "10.22.11.0/24\nSMB / recovery manual", 1360, 385, 175, 125, "azure_private_endpoint", "azure")
    d.edge("app6a", "files6", "Tailscale route", "violet", True, [(550, 300), (575, 370)])
    d.edge("routers6", "files6", "TCP 445", "violet", True, (), "bottom", "top")
    d.edge("vpn6", "files6", "private DNS / P2S", "azure", True, (), "top", "bottom")
    d.edge("function6", "blobpe6", "HTTPS", "green", False, (), "bottom", "top")
    d.edge("files6", "mexpe6", "peering / sync", "azure", True, [(817, 735), (1447, 735)], "bottom", "bottom")
    ds.append(d)
    return ds


def main():
    results = []
    for diagram in make_diagrams():
        results.extend(diagram.save())
    for path in results:
        print(path)


if __name__ == "__main__":
    main()
