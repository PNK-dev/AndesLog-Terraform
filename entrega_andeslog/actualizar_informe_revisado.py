from pathlib import Path

from docx import Document
from docx.enum.table import WD_CELL_VERTICAL_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml import OxmlElement
from docx.shared import Inches, Pt
from docx.text.paragraph import Paragraph


SOURCE = Path(r"C:\Users\USUARIO\Desktop\UPeU\Ciclo 8\Cloud Computing\Grand Finale\Informe final Vilca.docx")
OUTPUT = SOURCE.with_name("Informe final Vilca - Revisado 2026-11-22.docx")
FIGURES = Path(__file__).parent / "diagramas_informe_2026-11-22"


def set_paragraph(paragraph, text):
    runs = paragraph.runs
    if not runs:
        paragraph.add_run(text)
        return
    runs[0].text = text
    for run in runs[1:]:
        run.text = ""


def find_paragraph(document, startswith):
    for p in document.paragraphs:
        if p.text.strip().startswith(startswith):
            return p
    raise ValueError(f"No se encontró el párrafo: {startswith}")


def set_by_prefix(document, startswith, text):
    set_paragraph(find_paragraph(document, startswith), text)


def delete_paragraph(paragraph):
    element = paragraph._element
    element.getparent().remove(element)
    paragraph._p = paragraph._element = None


def insert_paragraph_after(anchor, text="", style="Normal", bold_prefix=None):
    element = OxmlElement("w:p")
    anchor._p.addnext(element)
    paragraph = Paragraph(element, anchor._parent)
    try:
        paragraph.style = style
    except KeyError:
        paragraph.style = "Normal"
    if bold_prefix and text.startswith(bold_prefix):
        paragraph.add_run(bold_prefix).bold = True
        paragraph.add_run(text[len(bold_prefix):])
    else:
        paragraph.add_run(text)
    return paragraph


def insert_paragraph_before(anchor, text="", style="Normal", bold_prefix=None):
    element = OxmlElement("w:p")
    anchor._p.addprevious(element)
    paragraph = Paragraph(element, anchor._parent)
    try:
        paragraph.style = style
    except KeyError:
        paragraph.style = "Normal"
    if bold_prefix and text.startswith(bold_prefix):
        paragraph.add_run(bold_prefix).bold = True
        paragraph.add_run(text[len(bold_prefix):])
    else:
        paragraph.add_run(text)
    return paragraph


def insert_figure_after(anchor, filename, caption):
    image_p = insert_paragraph_after(anchor)
    image_p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    image_p.paragraph_format.keep_together = True
    image_p.add_run().add_picture(str(FIGURES / filename), width=Inches(6.15))
    caption_p = insert_paragraph_after(image_p, caption, style="Caption")
    caption_p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    caption_p.paragraph_format.keep_with_next = True
    return caption_p


def set_cell(cell, text, font_size=8.5):
    if not cell.paragraphs:
        p = cell.add_paragraph()
    else:
        p = cell.paragraphs[0]
    set_paragraph(p, text)
    for extra in cell.paragraphs[1:]:
        set_paragraph(extra, "")
    cell.vertical_alignment = WD_CELL_VERTICAL_ALIGNMENT.CENTER
    for p in cell.paragraphs:
        p.paragraph_format.space_after = Pt(2)
        for run in p.runs:
            run.font.size = Pt(font_size)


def set_repeat_header(row):
    tr_pr = row._tr.get_or_add_trPr()
    tbl_header = OxmlElement("w:tblHeader")
    tbl_header.set("{http://schemas.openxmlformats.org/wordprocessingml/2006/main}val", "true")
    tr_pr.append(tbl_header)


def prevent_row_split(row):
    tr_pr = row._tr.get_or_add_trPr()
    cant_split = OxmlElement("w:cantSplit")
    tr_pr.append(cant_split)


def remove_embedded_screenshots(document):
    for paragraph in list(document.paragraphs):
        has_image = bool(paragraph._p.xpath(".//a:blip"))
        if not has_image:
            continue
        for run in list(paragraph.runs):
            if run._r.xpath(".//a:blip"):
                run._r.getparent().remove(run._r)
        if not paragraph.text.strip() and not paragraph._p.xpath(".//w:drawing"):
            delete_paragraph(paragraph)


def update_test_matrix(document):
    table = next(t for t in document.tables if t.rows and t.rows[0].cells[0].text.strip() == "ID")
    rows = [
        ["ID", "Prueba", "Resultado esperado", "Evidencia observada / fecha", "Estado y alcance"],
        ["PF01", "ERP por HTTPS", "HTTP 200 y DB ready", "22/11: /api/health/ready devolvió 200; database=ok.", "Verificado 22/11"],
        ["HA01", "Targets, AZ y sustitución", "Dos targets sanos y capacidad recuperada por ASG", "22/11: 2/2 InService y Healthy en us-east-1a/b. Reemplazo controlado documentado el 20/11.", "Verificado; reemplazo probado 20/11"],
        ["PC01", "Evento AWS→Azure", "Function archiva evento en Blob", "19/11: evento 2ceff4e8-b97b-4a03-963e-2c5bb8a67d31 en erp-events.", "Verificado en prueba histórica"],
        ["PC02", "SMB a Files", "Conectividad privada TCP 445", "19/11: SMB 3.02 desde routers AWS; DNS privado 10.20.11.4 y TCP 445 desde VPN.", "Verificado en prueba histórica"],
        ["PN01", "VPN y Private Endpoints", "Gateway activo-activo y endpoints aprobados", "22/11: VPN Gateway Succeeded/active-active; Files, eventos y Files DR: Approved.", "Verificado 22/11"],
        ["PM01", "Monitoreo y alertas", "Alarmas y canal de notificación operativos", "AWS SNS entregó correo de prueba previamente; alarma RDS está en ALARM. Azure Action Group existe con receptor, pero no se ejecutó prueba de entrega.", "Verificado AWS (alarma/SNS) y configuración Azure; entrega Azure pendiente"],
        ["PR01", "Backups RDS", "Retención y copia regional disponibles", "22/11: RDS available, cifrado, Multi-AZ, 7 días; CloudWatch informa edad del punto regional >300 s.", "Verificado: backups, copia y alarma; RPO >5 min en la muestra"],
        ["DR01", "Restauración RDS", "Restaurar punto y validar ERP/datos", "No se ejecutó restauración aislada del backup ni prueba de integridad del ERP restaurado.", "No verificado"],
        ["DR02", "Azure Files DR", "Sincronización y recuperación de share", "Share ZRS en México y PE Approved; Timer/FileREST/OAuth configurado. No se comprobó hoy la última ejecución ni montaje/restauración.", "Configurado; prueba funcional pendiente"],
        ["PS01", "Controles de almacenamiento", "Red e identidad según el propósito de cada cuenta", "22/11: Files primario/DR y eventos con red pública deshabilitada; endpoints aprobados; contenedores privados; eventos y backups OAuth/Shared Key off. Backups: red habilitada con OAuth; usuarios locales deshabilitados por Terraform. Host Function mantiene red/Shared Key requeridas por runtime.", "Verificado 22/11; alcance descrito en §11"],
        ["PE01", "Auto Scaling", "Capacidad base y política CPU", "22/11: min=2, desired=2, max=3 y target CPU 60%; 2/2 nodos saludables. No se generó carga para escalar.", "Configuración verificada; scale-out por carga pendiente"],
        ["TM01", "DNS y Traffic Manager", "Dominio usa el perfil actual y destino saludable", "22/11: autoritativos y Google apuntan al perfil nuevo Online; 1.1.1.1 aún devolvía el CNAME anterior dentro del TTL.", "Parcial; propagación de cachés en curso"],
        ["RC01", "RTO/RPO", "RTO ≤30 min y RPO ≤5 min medidos", "No se midió RTO. La métrica regional RDS siguió sobre 300 s; la alarma está en ALARM.", "No cumplido / no medido"],
        ["CST01", "Costos", "Importe real y total de 24 h", "Tarifas públicas permiten solo un subtotal parcial; Cost Explorer devolvió datos incompletos y Cost Management respondió 429.", "Parcial; total facturado pendiente"],
    ]
    while len(table.rows) < len(rows):
        table.add_row()
    while len(table.rows) > len(rows):
        last = table.rows[-1]._tr
        last.getparent().remove(last)
    for ri, values in enumerate(rows):
        for ci, value in enumerate(values):
            set_cell(table.rows[ri].cells[ci], value, font_size=8.1 if ri else 8.5)
        prevent_row_split(table.rows[ri])
    set_repeat_header(table.rows[0])
    table.autofit = True
    return table


def update_cost_table(document):
    table = next(t for t in document.tables if t.rows and t.rows[0].cells[0].text.strip() == "Servicio" and len(t.rows) == 9)
    rows = [
        ["Servicio", "Supuesto de tarifa pública", "USD / mes"],
        ["AWS EC2 · 4 × t3.micro", "4 × 730 h × 0.0104 USD/h", "30.37"],
        ["AWS NAT Gateway · 2", "2 × 730 h × 0.045 USD/h; sin GB procesados", "65.70"],
        ["AWS ALB · tarifa base", "1 × 730 h × 0.0225 USD/h; sin LCU", "16.43"],
        ["AWS RDS PostgreSQL · Multi-AZ", "1 × 730 h × 0.036 USD/h; sin almacenamiento", "26.28"],
        ["Azure router · 1 × B2als_v2", "1 × 730 h × 0.0526 USD/h; no incluye discos", "38.40"],
        ["Azure VPN Gateway · VpnGw1AZ", "1 × 730 h × 0.21 USD/h; sin conexiones P2S", "153.30"],
        ["Subtotal fijo conocido · parcial", "Tarifas consultadas 22/11/2026; 730 h/mes", "330.47 / mes (10.86 / 24 h)"],
        ["No incluido / sin precio verificado", "2 routers DS1_v2, DNS Resolver, IPs, Private Endpoints, Files/Blob ZRS, backups y réplica RDS, LCU, NAT/data transfer, Functions, Monitor, Traffic Manager, impuestos y descuentos", "No es el costo total"],
    ]
    for ri, values in enumerate(rows):
        for ci, value in enumerate(values):
            set_cell(table.rows[ri].cells[ci], value, font_size=8.3 if ri else 8.5)
        prevent_row_split(table.rows[ri])
    set_repeat_header(table.rows[0])
    table.autofit = True


def main():
    if not SOURCE.exists():
        raise FileNotFoundError(SOURCE)
    for name in [
        "figura_01_arquitectura_logica.png",
        "figura_02_arquitectura_fisica.png",
        "figura_03_arquitectura_aws.png",
        "figura_04_arquitectura_azure.png",
        "figura_05_arquitectura_multicloud.png",
        "figura_06_topologia_red.png",
    ]:
        if not (FIGURES / name).exists():
            raise FileNotFoundError(FIGURES / name)

    doc = Document(SOURCE)
    doc.core_properties.title = "Informe técnico AndesLog Perú S.A.C. — revisión 22/11/2026"
    doc.core_properties.subject = "Arquitectura multicloud, operación, pruebas y pendientes de verificación"

    # The embedded captures showed a former Azure subscription and old resources.
    # Remove them instead of presenting them as current evidence.
    remove_embedded_screenshots(doc)

    # Cover, scope and executive summary.
    set_by_prefix(doc, "FECHA:", "FECHA:  22 de noviembre de 2026")
    set_paragraph(doc.tables[1].cell(0, 0).paragraphs[0], "Corte de evaluación: 22/11/2026. Recursos y configuración revisados en AWS y Azure al 22/11/2026; las pruebas funcionales y SMB citadas conservan sus fechas originales.")
    set_by_prefix(doc, "AndesLog Perú S.A.C. coordina", "El caso de estudio AndesLog Perú S.A.C. plantea una operación logística B2B para almacenes, inventario, pedidos y transporte. El ERP y PostgreSQL se ejecutan en AWS; Azure provee acceso remoto, archivos corporativos y recepción de eventos.")
    set_by_prefix(doc, "Al 20/11/2026,", "Al 22/11/2026, el ERP respondió por HTTPS con PostgreSQL disponible; el ASG mantuvo dos nodos sanos en AZ distintas y RDS operó en Multi-AZ. El perfil Traffic Manager nuevo está Online y el DNS autoritativo ya lo anuncia, aunque algunas cachés públicas aún resolvían el destino anterior. El indicador de recuperación regional RDS superó 300 s y activó la alarma; por ello no se afirma que el objetivo RPO de cinco minutos esté logrado.")
    set_by_prefix(doc, "Las comprobaciones operativas confirmaron", "Las pruebas fechadas confirmaron readiness 200/database=ok, registro de un evento de inventario en Blob, negociación SMB 3.02 desde routers AWS y reemplazo automático de un nodo web detenido. La prueba de DNS y las verificaciones de restauración, RTO/RPO, notificación Azure y costo total conservan pendientes que se detallan en las secciones 22 y 27.")

    # Identify assumptions as assumptions rather than verified company facts.
    set_by_prefix(doc, "AndesLog Perú S.A.C. brinda logística B2B", "El caso de estudio considera servicios B2B de recepción, almacenamiento, despacho y coordinación de pedidos y viajes. Para dimensionar la solución se asumieron 60 trabajadores, tres sedes (Lima, Arequipa y Trujillo), hasta 20 usuarios ERP concurrentes y operación de lunes a sábado de 06:00 a 22:00; estas cifras requieren validación del dueño de la empresa.")

    # Current architecture narrative and diagrams.
    set_by_prefix(doc, "Flujo principal:", "Flujo principal: usuario → HTTPS/DNS/Traffic Manager → ALB → ERP EC2 ×2 → RDS Multi-AZ.")
    set_by_prefix(doc, "Flujo operativo:", "Flujo de eventos: outbox en PostgreSQL → worker ERP → HTTPS/HMAC → Azure Function → Blob privado. Flujo de archivos: Azure VPN P2S o Tailscale → Azure Files mediante Private Endpoint.")
    old_caption = find_paragraph(doc, "Figura 1.")
    delete_paragraph(old_caption)
    set_by_prefix(doc, "AWS: us-east-1;", "AWS: us-east-1, VPC 10.10.0.0/16 con ERP en us-east-1a/b y RDS Multi-AZ privado; los backups se replican a us-west-2. Azure: Chile Central para VPN, Files y routers; West US 2 para Function/Blob; México Central para la réplica Files. Traffic Manager es global y conserva un único endpoint AWS habilitado.")
    set_by_prefix(doc, "VPC 10.10.0.0/16 con", "VPC 10.10.0.0/16 con subredes públicas y privadas de aplicación/datos en dos AZ. ALB escucha 80/443 y 8443; entrega a targets privados por 8080. RDS PostgreSQL 16.15 está en data-a/data-b, cifrado y sin IP pública.")
    set_by_prefix(doc, "Azure Portal:", "En Chile Central, andeslog-lab-rg contiene VPN, Azure Files, Private DNS y routers. El share andeslog usa la cuenta andeslogfs051e827322d y PE 10.20.11.4; su red pública está deshabilitada y Shared Key permanece activa para SMB. En West US 2, la Function andesloglab-erp-051e8273 escribe en andesloge051e827322d (ZRS, red pública deshabilitada, Shared Key off, PE aprobado) y en el contenedor privado erp-events. La cuenta de respaldos andeslog051e827322d34 es ZRS y OAuth-only, con contenedor privado; mantiene red pública habilitada para la ruta de carga autenticada. La cuenta host andeslogh051e827322d conserva red/Shared Key para el runtime. La réplica Files de México usa andesldr5bbe914cee071930 y PE aprobado, con red pública deshabilitada.")
    set_by_prefix(doc, "CAPTURA PARA ANEXAR:", "Para conseguir la captura de Azure: en Azure Portal abre la suscripción activa y el grupo andeslog-lab-rg. Captura VPN Gateway → andeslog-lab-vpngw (Succeeded y active-active); Storage accounts → andeslogfs051e827322d → Networking (red pública Disabled) y Private endpoint connections (Approved, 10.20.11.4); repite el estado Approved para andeslog-lab-erp-events-pe y andeslog-lab-files-dr-pe. Para Blob, muestra erp-events con acceso privado y la cuenta de respaldos con OAuth/Shared Key deshabilitada. En Function App muestra el nombre y estado, sin abrir Configuration ni revelar claves, firmas o correos.")
    set_by_prefix(doc, "Hay dos comunicaciones multicloud", "Hay dos comunicaciones multicloud entre servicios y una ruta de usuario: el worker envía eventos firmados desde AWS a la Function/Blob; routers AWS establecen SMB por Tailscale hacia Azure Files; el personal se conecta mediante VPN P2S. La réplica RDS necesita restauración y el share de México activación manual: no hay failover regional automático del ERP o de Files.")
    set_by_prefix(doc, "La Figura 1 distingue", "La Figura 1 resume la arquitectura lógica; la Figura 5 muestra los tres caminos multicloud y sus límites de recuperación.")
    set_by_prefix(doc, "Direccionamiento observado el 19/11/2026", "Direccionamiento contrastado con Terraform y consolas al 22/11/2026. Las IP de EC2 del ASG pueden cambiar al reemplazarse; el PE de Files conserva 10.20.11.4.")
    set_by_prefix(doc, "La topología muestra los CIDR", "La topología muestra los CIDR de la tabla 9.1, las subredes AWS, routers Tailscale, VPN P2S, Private Endpoints y peering Azure.")
    set_by_prefix(doc, "La Figura 1 resume la topología", "La Figura 6 presenta la topología de red con CIDR, subredes y caminos autorizados. No representa una VPN IPsec AWS–Azure activa: el camino SMB observado usa Tailscale.")
    set_by_prefix(doc, "Hay dos EC2 del ERP", "Al 22/11 hay dos EC2 ERP t3.micro en us-east-1a/b, dos routers EC2 t3.micro y tres routers Azure Chile Central (A Standard_B2als_v2; B/C Standard_DS1_v2). La Function es Flex Consumption administrada. Las IP del ASG son dinámicas; las direcciones de la tabla son una observación fechada, no reservas.")

    # Compute inventory table, replacing stale IPs/SKUs and Tailscale overlay addresses.
    compute_table = doc.tables[7]
    compute_rows = [
        ["Nombre", "Función", "Proveedor", "SO", "vCPU / RAM o SKU", "IP / subred"],
        ["ERP ASG ×2", "ERP / worker", "AWS us-east-1", "Ubuntu 24.04", "t3.micro: 2 / 1 GiB", "10.10.11.238 AZ-a; 10.10.12.241 AZ-b (22/11; dinámicas)"],
        ["andeslog-lab-tailscale-aws-a/b", "Ruta SMB", "AWS us-east-1", "Ubuntu 24.04", "t3.micro: 2 / 1 GiB", "10.10.11.250; 10.10.12.250"],
        ["andeslog-lab-tailscale-az-a/b/c", "Ruta SMB", "Azure Chile Central", "Ubuntu 24.04", "A: Standard_B2als_v2; B/C: Standard_DS1_v2", "10.20.30.4–.6; subnet 10.20.30.0/27"],
        ["Azure Function Flex", "Ingesta eventos", "Azure West US 2", "Administrado", "Flex Consumption", "VNet 10.30.0.0/16; subnet Function 10.30.0.0/27"],
        ["RDS PostgreSQL", "Datos ERP", "AWS us-east-1", "Administrado", "PostgreSQL 16.15 · db.t3.micro · Multi-AZ", "data-a/data-b privadas; sin IP pública"],
    ]
    for ri, values in enumerate(compute_rows):
        for ci, value in enumerate(values):
            set_cell(compute_table.rows[ri].cells[ci], value, font_size=8.3)
        prevent_row_split(compute_table.rows[ri])
    set_repeat_header(compute_table.rows[0])

    set_by_prefix(doc, "EBS cifrado y ECR", "EBS cifrado y ECR alojan sistema e imagen; RDS administra datos y backups. Azure Files primario y secundario usan el share andeslog de 10 GiB y ZRS, con red pública deshabilitada y PE; Shared Key sigue habilitada para SMB. Azure Blob de eventos es ZRS, privado, red pública deshabilitada y Shared Key deshabilitada. La cuenta de respaldos andeslog051e827322d34 es ZRS, con contenedor privado, OAuth, Shared Key off y usuarios locales deshabilitados por Terraform; su acceso de red pública está habilitado para cargas autenticadas. La cuenta host andeslogh051e827322d tiene red pública y Shared Key habilitadas para el runtime de la Function.")
    set_by_prefix(doc, "Amazon RDS andeslog-lab-postgres", "Amazon RDS andeslog-lab-postgres ejecuta PostgreSQL 16.15, clase db.t3.micro, estado available, cifrado activo, Multi-AZ true y acceso público deshabilitado. El ERP se conecta por 5432 desde SG de aplicación; credenciales en Secrets Manager.")
    set_by_prefix(doc, "Retención automática RDS:", "Retención automática RDS: siete días; la copia regional de us-west-2 existe. El 22/11 CloudWatch midió una edad de recuperación por encima de 300 s y la alarma regional quedó en ALARM. Esto comprueba el monitoreo y evidencia que no se puede confirmar RPO ≤5 minutos; no se ejecutó una restauración aislada.")
    set_by_prefix(doc, "Azure Files permite Shared Key", "Azure Files permite Shared Key para autenticación SMB; la cuenta y su réplica tienen red pública deshabilitada y Private Endpoints. Las claves permanecen fuera del documento y del repositorio.")
    set_by_prefix(doc, "Traffic Manager andeslog-erp-13fdbba3", "Traffic Manager andeslog-erp-20261122-7f9c6e está Enabled; el endpoint aws-primary está Online y apunta al ALB de us-east-1. Los DNS autoritativos de wimiline.com y Google resolvían el CNAME nuevo; 1.1.1.1 todavía conservaba andeslog-erp-13fdbba3.trafficmanager.net durante el TTL. El perfil solo tiene un endpoint AWS, así que no ofrece failover regional. El ALB recibe HTTP 80 (redirect), HTTPS 443 y probe HTTPS 8443; reenvía a EC2 por 8080. Health checks /api/health/live y /api/health/ready; el endpoint respondió 200/database=ok el 22/11; el SG limita el ALB al CIDR administrativo /32.")
    set_by_prefix(doc, "ASG andeslog-lab-web-asg", "ASG andeslog-lab-web-asg tiene min=2, desired=2, max=3 y Target Tracking sobre ASGAverageCPUUtilization con objetivo 60 %. El 22/11 había 2/2 instancias InService/Healthy en AZ distintas; el reemplazo de una instancia detenida se probó el 20/11. No se generó carga para medir scale-out.")
    set_by_prefix(doc, "AWS: dashboard andeslog-lab-overview", "AWS: dashboard andeslog-lab-overview; alarmas ALB 5xx/p95/targets, RDS CPU/espacio, ASG y routers. SNS tiene suscripción confirmada y entregó una notificación de prueba previamente. La alarma de edad de recuperación RDS estaba en ALARM el 22/11 (>300 s).")
    set_by_prefix(doc, "Azure: Application Insights", "Azure: Application Insights, Log Analytics, Azure Monitor y el Action Group andeslog-lab-email-alerts existen. El receptor está configurado; no se ejecutó una prueba de entrega Azure ni se confirmó recepción en el buzón.")
    set_by_prefix(doc, "Las alarmas regionales y de calidad", "El 22/11 se verificó el estado de la alarma RDS regional y la antigüedad de sus métricas; su estado ALARM detecta una edad recuperable superior al umbral. La observación no demuestra que el RPO requerido se cumpla.")
    tf_paragraphs = [p for p in doc.paragraphs if p.text.startswith("Terraform administra los roots AWS")]
    if len(tf_paragraphs) >= 2:
        set_paragraph(tf_paragraphs[0], "Terraform administra los roots AWS, Azure, DNS y recuperación; HCP Terraform mantiene el estado remoto. Docker crea la imagen y los scripts PowerShell coordinan despliegue, validación y baja. Tailscale requiere autorización de routers/rutas en consola.")
        set_paragraph(tf_paragraphs[1], "Verificación 22/11: `terraform test` de Azure pasó 29 pruebas; el plan completo, con el receptor de notificación actual cargado en memoria y sin imprimirlo, devolvió ‘No changes’. Se aplicó únicamente el cambio in-place de la cuenta Blob de respaldos para deshabilitar usuarios locales: 0 recursos creados y 0 destruidos. No se modificaron las alertas.")

    set_by_prefix(doc, "Objetivo de continuidad definido: RTO", "Objetivo de continuidad: RTO ≤30 minutos para el servicio integral. No se midió con una restauración completa; debe tratarse como meta, no como resultado probado.")
    set_by_prefix(doc, "Objetivo de protección de datos definido:", "Objetivo de protección: RPO ≤5 minutos. La métrica regional consultada el 22/11 superó 300 s y activó la alarma; el objetivo no está demostrado y quedó incumplido en esa muestra.")
    set_by_prefix(doc, "RDS conserva backups automáticos", "RDS conserva backups automáticos durante siete días y existe copia regional en us-west-2; la edad del punto recuperable superó el umbral de cinco minutos el 22/11. Azure Files dispone de un share secundario andeslog en México Central con ZRS y Private Endpoint; todavía no se probó su montaje de recuperación.")
    set_by_prefix(doc, "Procedimiento de recuperación:", "Procedimiento de recuperación documentado: declarar incidente, suspender escrituras, elegir punto recuperable, restaurar RDS en red privada, validar datos/TLS, actualizar conexión ERP, comprobar login/transacción y evento Azure. Para Files, seleccionar la réplica regional y validar contenido/permisos antes de habilitar escritura. Ninguno de estos ejercicios de restauración integral se ejecutó en esta revisión.")
    set_by_prefix(doc, "Evento de negocio:", "Evento de negocio probado el 19/11: outbox PostgreSQL en AWS → worker ERP → HTTPS/TLS + HMAC → Azure Function Flex → Blob ZRS privado por Private Endpoint. Evento: 2ceff4e8-b97b-4a03-963e-2c5bb8a67d31.")
    set_by_prefix(doc, "Archivos:", "Archivos: routers AWS andeslog-lab-tailscale-aws-a/b → Tailscale/WireGuard → routers Azure andeslog-lab-tailscale-az-a/b/c → 10.20.11.4:445. La prueba histórica observó SMB dialecto 0x0302 desde ambos routers AWS. VPN P2S sirve al personal Windows; no es una VPN IPsec intercloud.")

    # Replace stale monthly cost claim with a reproducible, explicitly partial baseline.
    set_by_prefix(doc, "Subtotal mensual de referencia:", "Tarifas públicas consultadas el 22/11/2026. El subtotal verificable es parcial, no una factura ni el costo total: solo incluye servicios horarios cuya tarifa y cantidad se pudieron contrastar.")
    cost_note = find_paragraph(doc, "Para costo real, consultar AWS Cost Explorer")
    set_paragraph(cost_note, "AWS Cost Explorer devolvió USD 0 en solo cuatro servicios para el 21/11 y Azure Cost Management respondió HTTP 429; esos datos no representan un total. La estimación total previa se retira porque usaba tres routers B2als_v2 cuando el despliegue actual tiene uno y omitía RDS y varios cargos. Dos VM DS1_v2, DNS Resolver, discos, almacenamiento, Private Endpoints, copias, LCU y transferencia quedan fuera.")
    insert_paragraph_after(cost_note, "Para conseguir la captura de costos: AWS Console → Billing and Cost Management → Cost Explorer → rango 21–22/11/2026, agrupado por Service y región; Azure Portal → Cost Management → Cost analysis → suscripción/grupo andeslog-lab-rg, mismo rango, agrupado por servicio. Descarga el desglose si la consola lo permite y oculta datos de pago, cuentas y suscripciones.")
    update_cost_table(doc)

    # Section 22: make the verification matrix a section-wide index, not content
    # misplaced under 22.6 (monitoring).
    set_by_prefix(doc, "Los resultados operativos se presentan", "Los resultados operativos se presentan con su fecha y distinguen pruebas completadas de configuraciones pendientes. La matriz siguiente resume toda la verificación del 22/11/2026 y conserva explícitos los incumplimientos y pruebas no ejecutadas.")
    test_table = update_test_matrix(doc)
    heading_221 = find_paragraph(doc, "22.1 Pruebas funcionales")
    heading_221._p.addprevious(test_table._tbl)
    monitor_table = next(t for t in doc.tables if t.rows and t.rows[0].cells[0].text.strip().startswith("Prueba de monitoreo"))
    set_cell(monitor_table.rows[0].cells[0], "Prueba de monitoreo / Verificado en AWS: CloudWatch detectó edad regional RDS >300 s y dejó la alarma en ALARM; el indicador funciona y el RPO ≤5 min no está logrado en la muestra. SNS había entregado una notificación de prueba. El Action Group Azure está configurado, pero su entrega no se comprobó.")
    heading_23 = find_paragraph(doc, "23. Resultados")
    insert_paragraph_before(heading_23, "Para conseguir la captura de monitoreo: AWS Console → CloudWatch → Alarms → andeslog-lab-rds-regional-recovery-age → History y Metrics, mostrando el umbral 300 s y el estado/horario; Azure Portal → Monitor → Action groups → andeslog-lab-email-alerts, mostrando Enabled y el receptor sin revelar su dirección. Si se ejecuta una notificación de prueba Azure, capture también el resultado del test y oculte datos personales.")

    set_by_prefix(doc, "Estado observado el 19/11:", "Verificación al 22/11: readiness HTTPS 200/database=ok; ASG 2/2 InService/Healthy en us-east-1a/b; Traffic Manager nuevo Online y DNS autoritativo actualizado con propagación de caché aún parcial; VPN Gateway Succeeded/active-active; tres Private Endpoints Approved; controles de almacenamiento verificados. Las pruebas de evento, SMB y sustitución de nodo son históricas (19–20/11). La edad del punto de recuperación RDS superó 300 s y activó la alarma. No se probaron restauración RDS, failover de Files, RTO, scale-out bajo carga ni entrega del Action Group Azure.")
    set_by_prefix(doc, "La infraestructura funciona en AWS y Azure", "El servicio ERP estaba disponible durante esta revisión y sus controles principales están desplegados en AWS y Azure. Se probaron previamente el flujo de evento AWS→Function→Blob, SMB privado por Tailscale y el reemplazo automático del ASG. La réplica regional RDS tiene backups, pero la edad observada superó el objetivo RPO; no se ha ejecutado una recuperación regional ni medido RTO. La disponibilidad actual no equivale a una validación de failover integral.")
    set_by_prefix(doc, "La continuidad combina redundancia", "La continuidad combina redundancia de aplicación y base de datos, backups regionales, rutas privadas, monitoreo y procedimientos. El RTO/RPO siguen sin demostrarse; las pruebas pendientes se enumeran en la matriz y en la sección 27.")
    set_by_prefix(doc, "Plan de operación:", "Plan de cierre: medir RTO con restauración controlada; investigar y reducir la edad del punto recuperable RDS; ejecutar y registrar la prueba Azure Action Group; confirmar la propagación DNS global; probar recuperación de Azure Files y escala bajo carga; y obtener el costo real desde Cost Explorer/Cost Management.")

    # References to primary, official pricing and service documentation.
    if not any(p.text.startswith("[6] AWS") for p in doc.paragraphs):
        ref = find_paragraph(doc, "[5] Tailscale.")
        insert_paragraph_after(ref, "[6] AWS. AWS Price List API y precios públicos: https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/using-the-aws-price-list-api.html ; https://calculator.aws/", style="List Paragraph")
        insert_paragraph_after(find_paragraph(doc, "[6] AWS."), "[7] Microsoft Learn. Azure Retail Prices API y Cost Management: https://learn.microsoft.com/rest/api/cost-management/retail-prices/azure-retail-prices ; https://learn.microsoft.com/rest/api/cost-management/query/usage", style="List Paragraph")

    # Screenshot checklist and completion criteria.
    set_by_prefix(doc, "Anexos: direccionamiento IP,", "Anexos: direccionamiento IP, código Terraform/ERP, diagramas incluidos y evidencias solicitadas en 8.3, 8.4, 21 y 22.6. Las capturas deben llevar fecha/región y ocultar secretos, claves, firmas, correos y datos de pago.")
    set_by_prefix(doc, "CAPTURAS PARA ANEXAR:", "Para conseguir la captura final de AWS: EC2 → Auto Scaling Groups → andeslog-lab-web-asg → Activity y Capacity; Target Groups → grupo asociado a andeslog-lab-alb → Targets, con dos Healthy y zonas; RDS → andeslog-lab-postgres → Configuration/Backups, mostrando versión 16.15, Multi-AZ, retención 7 días y copia regional. No expongas IDs o datos que no aporten evidencia.")
    set_by_prefix(doc, "Entrega: informe, direccionamiento IP,", "Entrega: informe revisado, direccionamiento IP, código Terraform/ERP, seis diagramas, evidencias solicitadas, presupuesto parcial con supuestos y video de sustentación.")
    approval_heading = find_paragraph(doc, "Condición fundamental de aprobación")
    if not any(p.text.startswith("Este informe diferencia") for p in doc.paragraphs):
        insert_paragraph_after(approval_heading, "Este informe diferencia disponibilidad observada, configuración verificada y ejercicios funcionales. Se consideran pendientes de cierre el RPO ≤5 min, la medición del RTO, restauraciones RDS/Files, la entrega de alertas Azure, la propagación completa de DNS y el costo real total. No se presentan como resultados hasta adjuntar su evidencia.")

    # Six refreshed diagrams replace the old figure and the obsolete console images.
    insert_figure_after(find_paragraph(doc, "Flujo de eventos:"), "figura_01_arquitectura_logica.png", "Figura 1. Arquitectura lógica del ERP y flujos de negocio, archivos y monitoreo al 22/11/2026.")
    insert_figure_after(find_paragraph(doc, "AWS: us-east-1,"), "figura_02_arquitectura_fisica.png", "Figura 2. Distribución física por regiones AWS y Azure, verificada el 22/11/2026.")
    aws_caption = insert_figure_after(find_paragraph(doc, "VPC 10.10.0.0/16 con"), "figura_03_arquitectura_aws.png", "Figura 3. Arquitectura AWS, subredes por AZ y recuperación regional RDS.")
    insert_paragraph_after(aws_caption, "Para conseguir la captura de AWS: en la consola AWS abre EC2 → Auto Scaling Groups → andeslog-lab-web-asg y muestra min/desired/max y Activity history; luego EC2 → Target Groups → el grupo asociado al ALB andeslog-lab-alb → Targets, con ambos Healthy y sus AZ; por último RDS → andeslog-lab-postgres → Configuration/Backups, con motor, Multi-AZ, acceso público deshabilitado y retención. Oculta datos de cuenta e IDs que no sean necesarios.")
    insert_figure_after(find_paragraph(doc, "En Chile Central,"), "figura_04_arquitectura_azure.png", "Figura 4. Arquitectura Azure por región, red y perfil de acceso de las cuentas de almacenamiento.")
    insert_figure_after(find_paragraph(doc, "Hay dos comunicaciones multicloud"), "figura_05_arquitectura_multicloud.png", "Figura 5. Flujos multicloud observados y límites de failover.")
    insert_figure_after(find_paragraph(doc, "La Figura 6 presenta la topología"), "figura_06_topologia_red.png", "Figura 6. Topología IP, subredes, Private Endpoints y rutas autorizadas.")

    # Remove the editorial instruction and retain the report's existing native
    # Word table of contents, which is refreshed during document rendering.
    delete_paragraph(find_paragraph(doc, "Antes de exportar el informe,"))

    # Make existing figure captions and all table body text readable on print.
    for table in doc.tables:
        table.autofit = True
        for row in table.rows:
            for cell in row.cells:
                cell.vertical_alignment = WD_CELL_VERTICAL_ALIGNMENT.CENTER
    for paragraph in doc.paragraphs:
        if paragraph.text.startswith("Para conseguir la captura"):
            paragraph.paragraph_format.keep_together = True

    doc.save(OUTPUT)
    print(f"Documento revisado: {OUTPUT}")
    print(f"Imágenes obsoletas retiradas; 6 diagramas insertados; matriz actualizada: {len(test_table.rows)-1} verificaciones.")


if __name__ == "__main__":
    main()
