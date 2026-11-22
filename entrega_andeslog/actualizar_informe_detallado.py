"""Add the requested Terraform inventory, pending checks, and editable-diagram notes.

Edits the existing 2026-11-22 report in place after keeping a temporary rollback copy.
The inventory lists declarations from Terraform source; it does not claim every
conditional resource is active in the remote HCP Terraform state.
"""
from __future__ import annotations

import re
import shutil
import tempfile
from collections import Counter
from pathlib import Path

from docx import Document
from docx.enum.table import WD_TABLE_ALIGNMENT, WD_CELL_VERTICAL_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Inches, Pt, RGBColor


REPO = Path(r"C:\Users\USUARIO\Desktop\UPeU\Ciclo 8\Cloud Computing\Terraform")
REPORT = Path(r"C:\Users\USUARIO\Desktop\UPeU\Ciclo 8\Cloud Computing\Grand Finale\Informe final Vilca - Revisado 2026-11-22.docx")
DIAGRAMS = REPO / "entrega_andeslog" / "diagramas_informe_2026-11-22"

ROOTS = [
    ("environments/lab/aws", "AWS laboratorio · us-east-1 y us-west-2", "ERP, red, RDS, observabilidad, respaldos y rutas privadas"),
    ("environments/lab/azure", "Azure laboratorio · Chile Central, West US 2 y México Central", "VPN, Files, Blob, Functions, Private Endpoints, DNS y routers"),
    ("environments/edge/azure", "Azure edge · global", "Traffic Manager y endpoints"),
    ("environments/recovery/aws-restore", "AWS recuperación · región configurada en el root", "Red aislada y restauración temporal de RDS"),
]

RESOURCE_RE = re.compile(r'^resource\s+"([^"]+)"\s+"([^"]+)"\s*\{')
MODULE_RESOURCE_RE = RESOURCE_RE


def scan_resources(root: Path) -> list[dict[str, str]]:
    rows: list[dict[str, str]] = []
    for tf in sorted(root.rglob("*.tf")):
        text = tf.read_text(encoding="utf-8", errors="replace")
        lines = text.splitlines()
        for index, line in enumerate(lines):
            match = RESOURCE_RE.match(line)
            if not match:
                continue
            mode = "único"
            for candidate in lines[index + 1:index + 120]:
                if re.match(r'^resource\s+"', candidate):
                    break
                control = re.match(r'^ {2}(count|for_each)\s*=', candidate)
                if control:
                    mode = control.group(1)
                    break
            rows.append({
                "address": f"{match.group(1)}.{match.group(2)}",
                "file": tf.relative_to(root).as_posix(),
                "mode": mode,
            })
    return rows


def set_cell_shading(cell, fill: str):
    tc_pr = cell._tc.get_or_add_tcPr()
    shd = tc_pr.find(qn("w:shd"))
    if shd is None:
        shd = OxmlElement("w:shd")
        tc_pr.append(shd)
    shd.set(qn("w:fill"), fill)
    shd.set(qn("w:val"), "clear")


def set_cell_margins(cell, top=45, start=65, bottom=45, end=65):
    tc = cell._tc
    tc_pr = tc.get_or_add_tcPr()
    tc_mar = tc_pr.first_child_found_in("w:tcMar")
    if tc_mar is None:
        tc_mar = OxmlElement("w:tcMar")
        tc_pr.append(tc_mar)
    for edge, value in (("top", top), ("start", start), ("bottom", bottom), ("end", end)):
        tag = "w:" + edge
        node = tc_mar.find(qn(tag))
        if node is None:
            node = OxmlElement(tag)
            tc_mar.append(node)
        node.set(qn("w:w"), str(value))
        node.set(qn("w:type"), "dxa")


def set_repeat_table_header(row):
    tr_pr = row._tr.get_or_add_trPr()
    tbl_header = OxmlElement("w:tblHeader")
    tbl_header.set(qn("w:val"), "true")
    tr_pr.append(tbl_header)


def prevent_row_split(row):
    tr_pr = row._tr.get_or_add_trPr()
    cant_split = OxmlElement("w:cantSplit")
    tr_pr.append(cant_split)


def format_table(table, widths: list[float], font_size=8.0):
    table.alignment = WD_TABLE_ALIGNMENT.CENTER
    table.autofit = False
    try:
        table.style = "Table Grid"
    except KeyError:
        pass
    for row_index, row in enumerate(table.rows):
        prevent_row_split(row)
        for cell_index, cell in enumerate(row.cells):
            cell.width = Inches(widths[cell_index])
            cell.vertical_alignment = WD_CELL_VERTICAL_ALIGNMENT.CENTER
            set_cell_margins(cell)
            if row_index == 0:
                set_cell_shading(cell, "203864")
            elif row_index % 2 == 0:
                set_cell_shading(cell, "F2F5F8")
            for para in cell.paragraphs:
                para.paragraph_format.space_before = Pt(0)
                para.paragraph_format.space_after = Pt(0)
                para.paragraph_format.line_spacing = 1.0
                for run in para.runs:
                    run.font.name = "Aptos"
                    run.font.size = Pt(font_size)
                    if row_index == 0:
                        run.font.bold = True
                        run.font.color.rgb = RGBColor(255, 255, 255)
    if table.rows:
        set_repeat_table_header(table.rows[0])


def set_table_cell(cell, value: str, bold=False):
    cell.text = value
    for para in cell.paragraphs:
        for run in para.runs:
            run.bold = bold


def insert_before(anchor, elements):
    for element in elements:
        anchor.addprevious(element)


def insert_paragraph_before(doc, anchor, text: str, style: str = "Normal"):
    p = OxmlElement("w:p")
    anchor.addprevious(p)
    from docx.text.paragraph import Paragraph
    para = Paragraph(p, doc._body)
    para.style = style
    if text:
        para.add_run(text)
    return para


def insert_paragraph_after(doc, anchor, text: str, style: str = "Normal"):
    p = OxmlElement("w:p")
    anchor.addnext(p)
    from docx.text.paragraph import Paragraph
    para = Paragraph(p, doc._body)
    para.style = style
    if text:
        para.add_run(text)
    return para


def replace_figure(paragraph, image_path: Path, width_inches: float, alt: str):
    for run in list(paragraph.runs):
        if run._r.xpath(".//w:drawing"):
            paragraph._p.remove(run._r)
    paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
    inline = paragraph.add_run().add_picture(str(image_path), width=Inches(width_inches))._inline
    inline.docPr.set("descr", alt)


def block_resources(root: Path) -> list[dict[str, str]]:
    return scan_resources(root)


def build_resource_inventory():
    root_rows: dict[str, list[dict[str, str]]] = {}
    for rel, _, _ in ROOTS:
        root_rows[rel] = block_resources(REPO / rel)

    module_root = REPO / "modules" / "aws_waf"
    module_resources = scan_resources(module_root)
    module_rows: dict[str, list[dict[str, str]]] = {}
    module_gates = {
        "primary_waf": "count: var.waf_phase != \"off\"",
        "secondary_waf": "count: waf_phase != off y local.dr_erp_enabled",
    }
    for module_name, gate in module_gates.items():
        module_rows[module_name] = [
            {"address": f"module.{module_name}.{r['address']}", "file": "modules/aws_waf/" + r["file"], "mode": "module condicional"}
            for r in module_resources
        ]
    return root_rows, module_rows, module_resources


def make_simple_summary_table(doc, root_rows, module_resources):
    summary = doc.add_table(rows=1, cols=3)
    for c, text in zip(summary.rows[0].cells, ("Raíz Terraform", "Bloques `resource`", "Propósito")):
        set_table_cell(c, text, True)
    for rel, label, purpose in ROOTS:
        cells = summary.add_row().cells
        set_table_cell(cells[0], rel)
        set_table_cell(cells[1], str(len(root_rows[rel])))
        set_table_cell(cells[2], purpose)
    cells = summary.add_row().cells
    set_table_cell(cells[0], "modules/aws_waf · primary_waf + secondary_waf")
    set_table_cell(cells[1], f"{len(module_resources)} bloques × hasta 2 instancias")
    set_table_cell(cells[2], "AWS WAF regional; cada módulo se habilita mediante sus condiciones")
    format_table(summary, [2.6, 1.15, 2.55], 8.0)
    return summary


def make_resource_table(doc, rows):
    table = doc.add_table(rows=1, cols=3)
    for c, text in zip(table.rows[0].cells, ("Dirección base del bloque `resource`", "Archivo fuente", "Cardinalidad")):
        set_table_cell(c, text, True)
    for item in rows:
        cells = table.add_row().cells
        set_table_cell(cells[0], item["address"])
        set_table_cell(cells[1], item["file"])
        set_table_cell(cells[2], item["mode"])
    format_table(table, [3.45, 1.75, 1.10], 7.4)
    return table


def make_pending_table(doc):
    rows = [
        ("PM01", "AWS: alarma y SNS probados. Azure Action Group está configurado; no se probó la entrega.", "Ejecutar una notificación de prueba desde el Action Group y confirmar recepción. Conservar el resultado con fecha y sin exponer el correo."),
        ("DR01", "No se restauró un punto RDS en una base aislada.", "Restaurar el punto más reciente a una instancia temporal; validar motor, acceso, salud del ERP y conteos de tablas. Registrar inicio, fin y resultado."),
        ("DR02", "La copia de Azure Files está configurada; no se comprobó la última ejecución ni un montaje/restauración.", "Revisar la última ejecución del Timer/FileREST, comparar un archivo de muestra y montarlo mediante el PE. Documentar el tiempo y la promoción manual."),
        ("PE01", "Min/desired/max y umbral CPU están configurados; no se provocó scale-out bajo carga.", "Generar carga controlada y observar la métrica, el historial del ASG, dos o más nodos sanos y el retorno a capacidad normal."),
        ("TM01", "DNS autoritativo y Google tenían el CNAME nuevo; 1.1.1.1 todavía conservaba el destino anterior dentro del TTL.", "Después del TTL, volver a resolver desde varios resolvers públicos y verificar que el hostname nuevo llega al ALB con HTTPS saludable."),
        ("RC01", "RTO no medido. La edad de la copia regional RDS superó 300 s; el objetivo RPO ≤5 min no se cumplió en la muestra.", "Medir una restauración aislada de extremo a extremo y registrar el RTO. Corregir la antigüedad regional y repetir hasta demostrar el RPO; no reportarlo como logrado antes."),
        ("CST01", "La estimación es subtotal parcial; Cost Explorer no devolvió el detalle completo y Azure Cost Management respondió 429.", "Tras la latencia de facturación, reconciliar 24 h por servicio y región en ambas nubes e incluir cargos residuales y servicios compartidos."),
        ("TF01", "No se pudo leer el estado remoto HCP Terraform durante esta revisión; los bloques del anexo son declaraciones de código.", "Con acceso a la organización y workspace HCP, obtener la lista de direcciones del estado, cotejarla con el anexo y con las consolas AWS/Azure. Guardar evidencia redactada; no publicar state, tfvars ni secretos."),
    ]
    table = doc.add_table(rows=1, cols=3)
    for c, text in zip(table.rows[0].cells, ("ID", "Situación al corte", "Evidencia pendiente para cerrar")):
        set_table_cell(c, text, True)
    for row in rows:
        cells = table.add_row().cells
        for cell, text in zip(cells, row):
            set_table_cell(cell, text)
    format_table(table, [0.52, 2.40, 3.38], 8.0)
    return table


def insert_pending_checks(doc):
    p23 = next(p for p in doc.paragraphs if p.text.strip() == "23. Resultados")
    heading = doc.add_paragraph("22.7 Verificaciones pendientes y alcance", style="Heading 2")
    intro = doc.add_paragraph(
        "Esta lista separa las configuraciones observadas de los ejercicios que aún no producen evidencia funcional. "
        "El RPO superior a cinco minutos es un incumplimiento confirmado en la muestra; no es una prueba pendiente que pueda marcarse como aprobada.",
        style="Normal",
    )
    table = make_pending_table(doc)
    insert_before(p23._p, [heading._p, intro._p, table._tbl])


def insert_inventory(doc, root_rows, module_rows, module_resources):
    anchor = next(p for p in doc.paragraphs if p.text.strip() == "Entregables digitales obligatorios")
    elements = []

    heading = doc.add_paragraph("27.1 Inventario exacto de recursos declarados en Terraform", style="Heading 2")
    elements.append(heading._p)
    intro = doc.add_paragraph(
        "El inventario exacto de bloques `resource` contiene la dirección base, tipo, nombre simbólico y archivo fuente. "
        "`único`, `count` y `for_each` describen cómo declara Terraform cada bloque; una condición puede crear cero, una o varias instancias. "
        "El estado remoto HCP Terraform determina qué instancias están activas. No se logró leer ese estado en esta revisión; por ello este inventario de código no convierte los bloques condicionales en recursos desplegados ni afirma que los 310 bloques estén activos. "
        "los servicios observados se describen por separado en las secciones 8–22.",
        style="Normal",
    )
    elements.append(intro._p)
    summary = make_simple_summary_table(doc, root_rows, module_resources)
    elements.append(summary._tbl)

    for rel, label, purpose in ROOTS:
        group_heading = doc.add_paragraph(f"Raíz {rel} · {label}", style="Heading 3")
        elements.append(group_heading._p)
        note = doc.add_paragraph(purpose + ".", style="Normal")
        elements.append(note._p)
        table = make_resource_table(doc, root_rows[rel])
        elements.append(table._tbl)

    for module_name, rows in module_rows.items():
        group_heading = doc.add_paragraph(f"Módulo reutilizable module.{module_name}", style="Heading 3")
        elements.append(group_heading._p)
        gate = "var.waf_phase != \"off\"" if module_name == "primary_waf" else "var.waf_phase != \"off\" y local.dr_erp_enabled"
        note = doc.add_paragraph(
            f"Invocado desde environments/lab/aws/waf.tf; condición del módulo: {gate}. "
            "Los cinco bloques internos corresponden a la instancia regional de ese módulo.",
            style="Normal",
        )
        elements.append(note._p)
        table = make_resource_table(doc, rows)
        elements.append(table._tbl)
    insert_before(anchor._p, elements)


def main():
    if not REPORT.exists():
        raise FileNotFoundError(REPORT)
    backup = Path(tempfile.gettempdir()) / "Informe final Vilca - Revisado 2026-11-22.pre-detalle.docx"
    shutil.copy2(REPORT, backup)

    root_rows, module_rows, module_resources = build_resource_inventory()
    total_roots = sum(len(rows) for rows in root_rows.values())
    if total_roots != 310 or len(module_resources) != 5:
        raise RuntimeError(f"Revisar conteo inesperado: roots={total_roots}, aws_waf={len(module_resources)}")

    doc = Document(REPORT)

    # Replace the six embedded figures in their existing paragraphs; preserve captions.
    for number, base in enumerate([
        "figura_01_arquitectura_logica",
        "figura_02_arquitectura_fisica",
        "figura_03_arquitectura_aws",
        "figura_04_arquitectura_azure",
        "figura_05_arquitectura_multicloud",
        "figura_06_topologia_ip",
    ], start=1):
        caption = next(p for p in doc.paragraphs if p.text.strip().startswith(f"Figura {number}."))
        paragraphs = doc.paragraphs
        index = next(i for i, p in enumerate(paragraphs) if p._p is caption._p)
        image_para = next(p for p in reversed(paragraphs[:index]) if p._p.xpath(".//w:drawing"))
        replace_figure(image_para, DIAGRAMS / f"{base}.png", 6.3, caption.text)

    # Expand the IaC section while keeping observed infrastructure separate from code declarations.
    p_iac = next(p for p in doc.paragraphs if p.text.startswith("Terraform administra los roots AWS"))
    p_iac.text = (
        "Terraform organiza cuatro raíces de despliegue: AWS del laboratorio (172 bloques), Azure del laboratorio (126), "
        "Traffic Manager (4) y recuperación aislada de RDS (8). El módulo `aws_waf` contiene cinco bloques reutilizables "
        "y se invoca para los perfiles primary y secondary. En total se inventarían 310 bloques raíz y hasta diez direcciones "
        "internas del módulo WAF. Los flags `count`/`for_each` controlan la creación de opciones y regiones. HCP Terraform "
        "mantiene el estado remoto. La lista del anexo 27.1 documenta el código; sólo las configuraciones y pruebas descritas "
        "en las secciones 8–22 se presentan como observadas o verificadas."
    )

    # Clarify editable diagrams and protect the exhibit's credentials from being copied into this report.
    p_annex = next(p for p in doc.paragraphs if p.text.startswith("Anexos: direccionamiento IP"))
    p_annex.text = (
        "Anexos: direccionamiento IP, código Terraform/ERP, seis diagramas integrados y sus seis fuentes editables de diagrams.net "
        "(.drawio), además de las evidencias solicitadas en 8.3, 8.4, 21 y 22.6. Las capturas deben llevar fecha/región y ocultar secretos, claves, firmas, correos y datos de pago."
    )
    deliverable = next(p for p in doc.paragraphs if p.text.startswith("Entrega: informe revisado"))
    deliverable.text = (
        "Entrega: informe, direccionamiento IP, código Terraform/ERP, seis diagramas editables (.drawio) con vista PNG integrada, "
        "evidencias solicitadas, presupuesto parcial con supuestos y video de sustentación."
    )

    # Add AWS/Microsoft icon attribution to the existing references list.
    p27 = next(p for p in doc.paragraphs if p.text.strip() == "27. Anexos")
    insert_paragraph_before(doc, p27._p, "[8] AWS. AWS Architecture Icons, paquete de recursos 2026: https://aws.amazon.com/architecture/icons/", "List Paragraph")
    insert_paragraph_before(doc, p27._p, "[9] Microsoft Learn. Azure Architecture Icons: https://learn.microsoft.com/azure/architecture/icons/", "List Paragraph")

    insert_pending_checks(doc)
    insert_inventory(doc, root_rows, module_rows, module_resources)
    doc.save(REPORT)
    print(f"Edited in place: {REPORT}")
    print(f"Temporary rollback copy: {backup}")
    print(f"Terraform declarations: {total_roots} root blocks; {len(module_resources)} reusable WAF block types, called twice")
    print(f"Pending-check table rows: 8")


if __name__ == "__main__":
    main()
