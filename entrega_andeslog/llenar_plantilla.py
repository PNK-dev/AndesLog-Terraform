import ast
from docx import Document
from docx.text.paragraph import Paragraph
from docx.table import Table
from docx.shared import Inches,Pt
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from copy import deepcopy
from pathlib import Path
from openpyxl import load_workbook
import re
root=Path.cwd(); folder=root.parent/'Grand Finale'; ref=folder/'Plantilla final.docx'; doc=Document(ref)
source=ast.parse((root/'entrega_andeslog'/'build.py').read_text(encoding='utf-8-sig'))
content=next(ast.literal_eval(n.value) for n in source.body if isinstance(n,ast.Assign) and any(isinstance(t,ast.Name) and t.id=='content' for t in n.targets))
by={}; current=None
for line in content.splitlines():
 line=line.strip()
 if line.startswith('# '): current=line[2:].split(' ',1)[0].rstrip('.'); by[current]=[]
 elif line.startswith('## '): current=line[3:].split(' ',1)[0]; by[current]=[]
 elif line and current: by[current].append(line)
replace={
'2':['AndesLog Perú S.A.C. presta servicios logísticos para clientes empresariales. Sus operaciones requieren controlar almacenes, inventario, pedidos y transporte, así como compartir información corporativa de manera segura. El crecimiento y la dependencia de sus sistemas demandan continuidad, protección de datos y visibilidad de la infraestructura.','La solución integra AWS y Microsoft Azure. En AWS, el ERP se ejecuta en instancias privadas distribuidas entre zonas, detrás de un Application Load Balancer; PostgreSQL se aloja en Amazon RDS Multi-AZ. Azure proporciona acceso remoto, archivos compartidos y procesamiento de eventos. Terraform administra la infraestructura y las herramientas de monitoreo permiten observar su funcionamiento.','En las pruebas documentadas se verificaron la entrega de eventos entre nubes, el reemplazo de un nodo, la copia de archivos, la conmutación de routers y la restauración aislada de un snapshot de RDS. La recuperación integral ante pérdida de región y los objetivos de RTO y RPO requieren validación adicional.'],
'3.1':['AndesLog Perú S.A.C. es una empresa del sector logístico que presta servicios a clientes empresariales. Coordina operaciones de almacén, inventario, pedidos y transporte. La sede central se ubica en Lima y se consideran operaciones en Arequipa y Trujillo.','El tamaño de la empresa, los usuarios concurrentes y el horario de operación deben precisarse para completar el dimensionamiento.'],
'3.2':['La organización comprende gerencia, administración, operaciones logísticas y tecnología de información. Gerencia supervisa la operación; administración gestiona el soporte administrativo; operaciones registra inventario, pedidos y transporte; y tecnología administra la plataforma, accesos y continuidad.'],
'4.1':['La empresa depende de sus aplicaciones y archivos para coordinar sus operaciones. La concentración de los servicios en una infraestructura con redundancia y monitoreo insuficientes dificulta mantener la operación ante fallas y responder al crecimiento. La propuesta organiza los servicios en capas de acceso, aplicación, datos, archivos, integración y supervisión.','No se dispone de un inventario detallado verificable de los servidores, sistemas operativos, capacidad o conectividad previos; esos datos deben completarse si forman parte del diagnóstico de la empresa.'],
'4.3':['La problemática se descompone en: interrupción por falla de un servidor; distribución limitada de carga; exposición o separación insuficiente de capas; copias cuya recuperación no ha sido ensayada; detección tardía de incidentes; y administración manual que dificulta reproducir cambios.'],
'5.3':['La implementación está sujeta a presupuesto, cuotas, disponibilidad regional y permisos efectivos de las cuentas. Se utiliza AWS en us-east-1 y Azure en Chile Central, Mexico Central y West US 2. En AWS Academy, las políticas de la cuenta denegaron la creación de Customer Gateway, CloudFront y la operación Instance Refresh; esas restricciones condicionan los mecanismos disponibles.'],
'6':['La selección responde a necesidades operativas concretas. EC2 proporciona cómputo administrable para la aplicación; RDS reduce tareas de administración de PostgreSQL; Azure Functions procesa eventos bajo demanda; Azure Files y Blob aportan almacenamiento administrado. Los modelos IaaS y PaaS se complementan para distribuir responsabilidades entre equipo y proveedores.'],
'8.1':['El usuario ingresa al ERP mediante el dominio corporativo. Azure Traffic Manager resuelve el destino y la conexión HTTPS llega al Application Load Balancer de AWS. El balanceador distribuye las solicitudes entre los nodos de aplicación; estos utilizan PostgreSQL en RDS. El ERP registra eventos de negocio que se envían a Azure para su archivo. El acceso a archivos compartidos utiliza un recorrido independiente a través de VPN y Azure Files.'],
'8.2':['La infraestructura principal de AWS se encuentra en us-east-1, con subredes públicas y privadas distribuidas en dos zonas. Azure aloja la red corporativa y Files principal en Chile Central, la copia de archivos en Mexico Central y la Function de integración en West US 2. Los backups regionales de RDS se replican a us-west-2.'],
'8.5':['La integración comprende dos flujos separados. Para eventos, el ERP escribe en una outbox transaccional de PostgreSQL; un worker envía cada evento mediante HTTPS y firma HMAC a Azure Function, que lo valida y almacena en Blob por Private Endpoint. Para archivos, se probó una ruta Tailscale limitada a SMB TCP 445 desde las subredes AWS hacia Azure Files. AWS Academy deniega Customer Gateway y, por tanto, la VPN Site-to-Site administrada no está desplegada.'],
'9.1':['La tabla siguiente resume las redes y subredes del proyecto. Las IP de Private Endpoints observadas en el último despliegue pueden cambiar si se recrean.'],
'9.4':['La topología combina las subredes públicas, privadas de aplicación y privadas de datos en AWS con las VNets corporativa, de integración y de recuperación en Azure. La ruta SMB y el flujo de eventos tienen trayectos y controles distintos.'],
'10':['La capacidad habitual del ERP comprende dos instancias EC2 t3.micro, distribuidas entre dos zonas, con volúmenes de arranque de 16 GiB. Cada nodo ejecuta el ERP y un worker. El ASG puede ajustar la flota hasta tres instancias. Las direcciones de estas EC2 se asignan dinámicamente.','La conectividad SMB entre nubes usa dos routers AWS y tres Azure en la configuración de alta disponibilidad documentada. Terraform define routers AWS t3.micro con disco de 8 GiB y routers Azure Standard_B2als_v2 con disco administrado Standard SSD. Azure Functions Flex ejecuta la ingesta de eventos y la sincronización programada de archivos. Las propiedades efectivas de cada recurso deben contrastarse con la consola.'],
'13.1':['En AWS se usan las identidades y perfiles autorizados de la cuenta; los permisos efectivos de LabRole requieren revisión porque pueden exceder los estrictamente necesarios. En Azure, la VPN de usuarios utiliza Microsoft Entra y la Function utiliza identidad administrada. El rol personalizado de ingesta permite lectura y escritura de blobs en el contenedor de eventos sin incluir explícitamente la acción de borrado; como permite escritura, no garantiza inmutabilidad. Azure Files utiliza una credencial SMB independiente de la autenticación de la VPN.'],
'14':['La capa de aplicación se distribuye en dos zonas de AWS, con balanceador y ASG. Ante la pérdida de una instancia, el balanceador deja de enviarle solicitudes y el grupo crea una sustituta. RDS Multi-AZ mantiene una instancia de reserva administrada; la configuración del gateway Azure es activo-activo.','El ensayo de reemplazo de una EC2 del 10/11/2026 registró 300 sondas sin falla y una sustitución observada en 335 segundos. Para la ruta Tailscale se ensayaron fallas individuales; una conmutación de rutas AWS se observó en aproximadamente 40 segundos. Estos resultados son específicos de las pruebas y no garantizan recuperación de una región completa.'],
'17':['Amazon CloudWatch reúne métricas y un dashboard de instancias, Auto Scaling, ALB y RDS. Las alarmas comprenden CPU y salud; SNS entrega notificaciones por correo. Se configuran además alarmas de errores 5xx y p95 del tiempo del target. En Azure, Monitor y Application Insights ofrecen métricas, alertas y trazas de la Function.','El 15/11/2026 se simuló el estado ALARM de una alarma RDS y se confirmó el correo SNS. Esta prueba valida la entrega, no una condición real de CPU alta. La activación real de los umbrales de 5xx y p95 y la recepción de Action Group requieren evidencia adicional.'],
'21':['La estimación de referencia de producción contempla 730 horas mensuales, dos nodos, RDS Multi-AZ, ALB, NAT, almacenamiento, VPN, DNS y la integración. El presupuesto documentado estima aproximadamente USD 853/mes con VpnGw1AZ y USD 1 094/mes con VpnGw2AZ. Ambos son escenarios parciales basados en supuestos y precios de referencia; incluyen VPN Site-to-Site prevista, que no está desplegada en la cuenta utilizada. No equivalen al gasto real ni incluyen toda la recuperación regional.','Para controlar el gasto se reduce la capacidad de aplicación y se retiran los NAT cuando se pausa la operación. El ALB, gateway, resolver, endpoints, discos, almacenamiento y backups conservados pueden seguir generando cargos. RDS detenido se inicia automáticamente tras siete días. Los importes efectivos deben obtenerse de la facturación y calculadoras de los proveedores para la configuración y horas utilizadas.'],
'23':['Se registró una operación de inventario y su evento en Azure; una prueba de sustitución de nodo sin fallos en las sondas observadas; sincronización de ocho archivos; una prueba de conmutación individual de routers; recepción de una alerta SNS simulada; y restauración de un snapshot RDS con verificación de un movimiento y su saldo. Cada resultado tiene el alcance descrito en la sección 22.','Las pruebas no demuestran que se haya completado la recuperación regional del ERP ni que se hayan cumplido los objetivos de RTO y RPO. La capacidad de escalamiento está configurada, pero requiere una prueba de carga que muestre su activación.'],
'25':['Completar pruebas de escalamiento por CPU y de alertas reales; ensayar recuperación del ERP conectado a una copia restaurada y recuperación de archivos con permisos; validar las métricas de continuidad; reducir permisos y dependencia de credenciales SMB amplias; evaluar cifrado del tráfico interno; y actualizar periódicamente la estimación de costos y las evidencias.'],
'27':['Anexo A — Arquitectura: diagramas de las secciones 8.1 a 8.5 y docs/ARQUITECTURA_TERRAFORM.md. Anexo B — Topología: sección 9.4. Anexo C — Direccionamiento: sección 9.1 y archivo Direccionamiento_IP_AndesLog.xlsx, actualizado al estado vigente. Anexos D y E — Reglas de seguridad e identidades: sección 13, Security Groups, NSG y roles en los portales.','Anexo F — Infraestructura como código: environments/lab/aws, environments/lab/azure y scripts. Anexo G — Monitoreo: CloudWatch, SNS, Azure Monitor y Application Insights. Anexo H — Pruebas: docs/RESILIENCIA.md y docs/TAILSCALE_PRUEBA.md. Anexo I — Recuperación: docs/PRUEBA_RECUPERACION_RDS_2026-11-15.md. Anexo J — Costos: docs/PRESUPUESTO_PRODUCCION.md y estimación actual según uso.']}
for k,v in replace.items(): by[k]=v
for k,paras in by.items():
 for i,t in enumerate(paras):
  t=t.replace('El despliegue es multicloud sobre nubes públicas','El despliegue es multicloud sobre nubes públicas').replace('El laboratorio referencia t3.micro','La configuración utiliza t3.micro')
  if k=='9.1' and ('Excel de direccionamiento' in t): t='La información de direccionamiento debe contrastarse con las redes y los Private Endpoints vigentes en ambos proveedores.'
  if k=='9.4' and ('gráficos antiguos' in t): t='El diagrama debe representar las redes, subredes, rutas y puntos de entrada descritos en esta sección.'
  if k=='10' and 'laboratorio' in t: t=t.replace('laboratorio','entorno')
  if k=='21' and 'factura académica' in t: t=t.replace('factura académica','gasto real')
  by[k][i]=t
wb=load_workbook(folder/'Direccionamiento_IP_AndesLog.xlsx',data_only=True); ws=wb.active
netrows=[['Proveedor','Red / recurso','CIDR / IP','Región / zona','Propósito']]
for row in ws.iter_rows(min_row=6,max_row=30,values_only=True):
 if row[0]: netrows.append([str(row[0] or ''),str(row[1] or ''),str(row[2] or ''),str(row[3] or ''),str(row[4] or '')])
tables={
'5.2':[['Código','Requisito','Indicador'],['RNF01','Disponibilidad','Servicio disponible ante falla de una instancia; ensayo de reemplazo'],['RNF02','Seguridad','Acceso restringido por SG, NSG, identidad y cifrado'],['RNF03','Recuperación','Copias y restauración verificable; medir RTO y RPO'],['RNF04','Escalabilidad','ASG de 2 a 3 nodos; objetivo CPU 60 %'],['RNF05','Observabilidad','Dashboard, registros, alarmas y notificaciones'],['RNF06','Costos','Inventario y gasto según uso y recursos conservados']],
'6':[['Necesidad','Modelo','Servicio','Proveedor','Justificación'],['Aplicación','IaaS','EC2 y Auto Scaling','AWS','Control del entorno y capacidad ajustable'],['Base de datos','PaaS','RDS PostgreSQL','AWS','Base administrada con respaldo y Multi-AZ'],['Archivos compartidos','PaaS','Azure Files','Azure','Share administrado con acceso privado'],['Eventos','PaaS','Functions y Blob','Azure','Ingesta y almacenamiento de eventos']],
'9.1':netrows,
'10':[['Recurso','Función','Proveedor / región','Tamaño / disco','Red y observación'],['ERP ASG','Aplicación y worker','AWS us-east-1','t3.micro; EBS 16 GiB','app-a y app-b; IP dinámica'],['Routers Tailscale AWS','Ruta SMB hacia Files','AWS us-east-1','t3.micro; disco 8 GiB','Dos routers en subredes de aplicación'],['Routers Tailscale Azure','Ruta SMB hacia Files','Azure Chile Central','Standard_B2als_v2; Standard SSD','Tres routers en configuración HA documentada'],['Function Flex','Eventos y copia Files','Azure West US 2','Servicio administrado','Subred de integración'],['RDS PostgreSQL','Base de datos ERP','AWS us-east-1','20 GiB asignados en configuración','Privada; Multi-AZ']],
'13.2':[['Origen','Destino','Puerto','Protocolo','Acción','Justificación'],['Cliente autorizado','ALB','443','HTTPS','Permitir','Acceso al ERP con TLS'],['Security Group ALB','Security Group ERP','8080','HTTP','Permitir','Entrega interna a aplicación'],['Security Group ERP','Security Group RDS','5432','TCP','Permitir','PostgreSQL desde aplicación'],['Pool VPN o routers autorizados','Azure Files PE','445','TCP / SMB','Permitir','Acceso al share'],['ERP / worker','Azure Function','443','HTTPS + HMAC','Permitir','Entrega firmada de eventos'],['Function','Blob Private Endpoint','443','HTTPS','Permitir','Archivo privado de eventos']],
'21':[['Servicio / escenario','Supuesto','Costo mensual de referencia'],['AWS total','Escenario de producción de referencia, 730 h','≈ USD 428'],['Azure total','Escenario VpnGw2AZ y 730 h','≈ USD 666'],['Total con VpnGw2AZ','Escenario parcial descrito','≈ USD 1 094'],['Total con VpnGw1AZ','Variante del escenario de referencia','≈ USD 853']],
'22.6':[['ID','Prueba','Resultado esperado','Resultado observado','Estado'],['PF01','Inventario y evento','Persistencia y evento en Azure','Operación y evento verificados','Registrado'],['PC01','SMB entre nubes','Negociación TCP 445 / SMB','Negociación desde routers y nodos ERP','Parcial: falta lectura/escritura autenticada'],['PS01','Function sin firma','Rechazo','HTTP 401','Registrado'],['PA01','Falla de EC2','Reemplazo y continuidad','300 sondas sin falla; 335 s','Registrado; ensayo acotado'],['PR01','Restore RDS','Consultar datos restaurados','Movimiento 3, saldo 3; 16 min 47 s','Parcial: ERP no reconectado'],['PM01','Notificación SNS','Recibir correo','ALARM simulado y correo recibido','Parcial: umbral real no provocado']]
}
comments={
'3.1':'Completar número de trabajadores, usuarios, sedes y horario con los datos definidos para AndesLog. No utilizar supuestos sin identificarlos.',
'3.2':'Insertar organigrama de AndesLog con gerencia, administración, operaciones y TI; revisar y ajustar las áreas según la organización definida.',
'8.1':'Insertar el diagrama lógico actualizado: navegador, DNS/Traffic Manager, ALB, ASG, RDS, eventos HTTPS/HMAC hacia Function y Blob, y acceso a Azure Files. Compruebe que coincida con el estado vigente.',
'8.2':'Insertar diagrama físico con regiones, zonas, subredes, balanceador, instancias, RDS, VNets, almacenamiento y puntos de conexión.',
'8.3':'Insertar diagrama AWS actualizado. El gráfico anterior representa solo un router Tailscale; actualícelo para mostrar los dos routers de AWS y verifique que el resto de componentes coincida.',
'8.4':'Insertar diagrama Azure actualizado. En el gráfico previo figure una sola VM sin redundancia; corríjalo para representar los tres routers documentados y sus rutas.',
'8.5':'Insertar diagrama multicloud actualizado, separando HTTPS/HMAC de SMB Tailscale. La imagen anterior indica que Tailscale no tiene HA; corríjala con dos routers AWS y tres Azure.',
'9.4':'Insertar topología de red actualizada. Incluya las dos subredes AWS de aplicación, rutas a Files, routers redundantes, Private Endpoints, gateway, DNS privado y peering.',
'10':'Captura: AWS Console → EC2 → Instances y Auto Scaling Groups; muestre nombre, tipo, zona, subred y estado de los nodos. Azure Portal → Virtual machines → routers; muestre SKU, disco, zona y estado. No muestre credenciales ni direcciones públicas innecesarias.',
'12':'Captura: AWS Console → RDS → Databases → andeslog-lab-postgres → Configuration y Connectivity & security; mostrar Multi-AZ, cifrado, subredes y Public access = No.',
'13.1':'Captura: Azure Portal → identidad administrada de la Function → asignaciones de roles; mostrar el rol del contenedor. En AWS, muestre el perfil de instancia y sus permisos efectivos sin credenciales.',
'13.2':'Captura: AWS Console → EC2 → Security Groups, reglas de ALB, ERP y RDS; Azure Portal → Network security groups, reglas de subredes de endpoints. Oculte identificadores o IP sensibles si corresponde.',
'14':'Captura: EC2 → Target Groups → Targets y Auto Scaling Groups → Activity; mostrar nodos sanos en zonas distintas y evidencia fechada del reemplazo. Para routers use el registro de la prueba de conmutación, identificando fecha y tiempo.',
'15':'Captura: AWS Console → EC2 → Load Balancers y Target Groups → Targets / Health checks. Muestre listener HTTPS 443, protocolo backend, ruta de salud y targets saludables.',
'16':'Captura: Auto Scaling Groups → grupo ERP → Details / Automatic scaling; muestre mínimo, deseado, máximo y objetivo de CPU. Una gráfica de CPU no demuestra un escalamiento a menos que se observe el cambio de capacidad.',
'17':'Capturas: AWS Console → CloudWatch → Dashboards y Alarms; SNS para la suscripción confirmada. Azure Portal → Application Insights → Logs y Monitor → Alerts. Para correo, muestre la evidencia recibida sin datos personales. Indique que la alarma SNS fue simulada.',
'18':'Captura: editor → environments/lab/aws y environments/lab/azure; terminal con terraform validate o plan sanitizado y recursos correspondientes en consola. No mostrar terraform.tfstate, archivos de secretos ni tokens.',
'19.4':'Captura: RDS → Automated backups y región de destino us-west-2; muestre fecha del último punto recuperable y retención. Azure Storage → File shares principal y secundario. No presentar la frecuencia del timer como RPO comprobado.',
'19.5':'Captura histórica de la restauración de RDS, si está disponible: recurso restaurado y consulta con resultado de movimiento y saldo. La instancia de prueba ya se eliminó; si no existe captura, cite el reporte fechado y no la presente como activa.',
'20':'Captura: operación de prueba en ERP y Azure Application Insights / Blob con el mismo UUID. Use datos sintéticos; oculte HMAC, credenciales y contenido sensible. Indique que el recorrido de eventos no pasa por Tailscale.',
'21':'Captura: AWS Billing → Cost Explorer y Azure Cost Management → Cost analysis; elija periodo, servicios y moneda. Agregue una cotización actual por recurso y horas. Proteja datos de cuenta o pago.',
'22.1':'Captura: ERP → registrar y consultar un movimiento sintético; conserve el identificador para localizar el evento en Azure.',
'22.2':'Captura: Azure VPN Client conectado y resultado de resolución privada / prueba SMB. La negociación SMB no demuestra lectura o escritura autenticada; documente cada resultado por separado.',
'22.3':'Captura: resultado HTTP 401 sin firma y resultado firmado de prueba; oculte secretos, firmas y tokens.',
'22.4':'Captura: actividad del ASG y evidencia fechada de sondas durante el reemplazo. No presente cifras de otro ensayo como si pertenecieran a este.',
'22.5':'Captura: reporte de restauración de snapshot con instancia aislada, consulta de saldo y cronometraje; si no se conserva evidencia gráfica, indique que procede del reporte de la prueba histórica.',
'22.6':'Captura: historial CloudWatch de la transición simulada a ALARM y correo SNS recibido; Azure Monitor → Alerts / Action Group si se verifica una notificación real.',
'27':'Adjuntar diagramas, tabla de direccionamiento corregida, reglas sanitizadas, código Terraform sin estado ni credenciales, evidencias de monitoreo, pruebas, recuperación y costos.'}
heading_nodes=[]; prototypes={}
for child in list(doc.element.body):
 if child.tag==qn('w:p'):
  p=Paragraph(child,doc); text=p.text.strip()
  if p.style and p.style.name in ['Heading 1','Heading 2']:
   m=re.match(r'^(\d+(?:\.\d+)?)(?:\.|\s)',text)
   if m: heading_nodes.append((m.group(1),child))
 elif child.tag==qn('w:tbl'):
  t=Table(child,doc); n=len(t.columns)
  if n not in prototypes and len(t.rows)>=2: prototypes[n]=deepcopy(child)
# edit cover without changing paragraph properties
cover_updates={'[ NOMBRE DE LA UNIVERSIDAD ]':'UNIVERSIDAD PERUANA UNIÓN','[ Facultad ]  ·  [ Escuela Profesional ]':'Facultad de Ingeniería y Arquitectura  ·  Escuela Profesional de Ingeniería de Sistemas','TÍTULO DEL PROYECTO:  Diseño e implementación de una arquitectura de centro de datos cloud para la empresa [NOMBRE DE LA EMPRESA] utilizando servicios AWS y Oracle Cloud Infrastructure':'TÍTULO DEL PROYECTO:  Diseño e implementación de una arquitectura de centro de datos cloud para AndesLog Perú S.A.C. utilizando AWS y Microsoft Azure','EMPRESA FICTICIA:  [ Nombre de la empresa ]':'EMPRESA:  AndesLog Perú S.A.C.','INTEGRANTES:  [ Apellidos y nombres de cada integrante ]':'INTEGRANTES:  Joe Miguel Vilca Bayona','Plantilla oficial del proyecto de fin de curso — reemplace todo el texto entre corchetes':'Informe técnico del proyecto integrador'}
for p in doc.paragraphs:
 text=p.text.strip()
 if text in cover_updates:
  if p.runs:
   p.runs[0].text=cover_updates[text]
   for r in p.runs[1:]: r.text=''
 if 'DOCENTE:' in text or 'CICLO ACADÉMICO:' in text or 'FECHA:' in text:
  if p.runs: doc.add_comment(p.runs[0],text='Completar este dato antes de la entrega.',author='Revisión AndesLog',initials='RA')
 if text=='INTEGRANTES:  Joe Miguel Vilca Bayona' and p.runs: doc.add_comment(p.runs[0],text='Verificar el nombre y agregar los demás integrantes si corresponde.',author='Revisión AndesLog',initials='RA')
 if text=='Para generar el índice: clic derecho sobre esta sección → “Actualizar campos” → “Actualizar todo el índice”.':
  p.text=''
  run=p.add_run()
  fld=OxmlElement('w:fldSimple'); fld.set(qn('w:instr'), 'TOC \\o '+chr(34)+'1-2'+chr(34)+' \\h \\z \\u'); p._p.append(fld)
  run2=OxmlElement('w:r'); text2=OxmlElement('w:t'); text2.text='Actualice la tabla de contenido en Word.'; run2.append(text2); fld.append(run2)
# preserve headings, delete instructional content between each heading, stopping at next heading including nonnumbered closing sections
allheads=[]
for child in doc.element.body:
 if child.tag==qn('w:p'):
  p=Paragraph(child,doc)
  if p.style and p.style.name in ['Heading 1','Heading 2']:
   allheads.append(child)
# use original section boundaries
for key,h in heading_nodes:
 if key not in by: continue
 nxt=next((x for x in allheads if list(doc.element.body).index(x)>list(doc.element.body).index(h)),None)
 if nxt is None: continue
 for el in list(doc.element.body)[list(doc.element.body).index(h)+1:list(doc.element.body).index(nxt)]: doc.element.body.remove(el)
 if key=='8.4':
  p=Paragraph(h,doc); p.text='8.4 Arquitectura Azure'
 if key=='9.3':
  p=Paragraph(h,doc); p.text='9.3 Azure VNet'
 for txt in by[key]:
  p=doc.add_paragraph(txt); nxt.addprevious(p._p)
 if key in tables:
  rows=tables[key]; cols=len(rows[0]); proto=prototypes.get(cols)
  if proto is None:
   t=doc.add_table(rows=1,cols=cols); node=t._tbl
  else:
   node=deepcopy(proto); doc.element.body.append(node); t=Table(node,doc)
  while len(t.rows)<len(rows): t._tbl.append(deepcopy(t.rows[-1]._tr))
  while len(t.rows)>len(rows): t._tbl.remove(t.rows[-1]._tr)
  for rr,vals in zip(t.rows,rows):
   for c,v in zip(rr.cells,vals): c.text=v
  # repeat the first row on page breaks
  trPr=t.rows[0]._tr.get_or_add_trPr(); el=OxmlElement('w:tblHeader'); el.set(qn('w:val'),'true'); trPr.append(el)
  nxt.addprevious(node)
 if key in comments:
  p=doc.add_paragraph('Evidencia: ' + ('diagrama de la sección.' if key in ['3.2','8.1','8.2','8.3','8.4','8.5','9.4'] else 'captura o información de respaldo.'))
  nxt.addprevious(p._p); doc.add_comment(p.runs[0],text=comments[key],author='Revisión AndesLog',initials='RA')
# final instructional template sections are not part of the report content
for child in list(doc.element.body):
 if child.tag!=qn('w:p'): continue
 p=Paragraph(child,doc)
 if p.text.strip() in ['Entregables digitales obligatorios','Condición fundamental de aprobación']:
  start=list(doc.element.body).index(child); end=next((i for i,e in enumerate(list(doc.element.body)[start+1:],start+1) if e.tag==qn('w:p') and Paragraph(e,doc).style and Paragraph(e,doc).style.name=='Heading 1'),len(doc.element.body)-1)
  for e in list(doc.element.body)[start:end]: doc.element.body.remove(e)
# enable update on opening
settings=doc.settings.element
u=settings.find(qn('w:updateFields'))
if u is None: u=OxmlElement('w:updateFields'); settings.append(u)
u.set(qn('w:val'),'true')
out=root/'entrega_andeslog'/'AndesLog_Informe_plantilla_original.docx'; doc.save(out)
print('Creado:',out,'secciones',len(doc.sections),'tablas',len(doc.tables),'comentarios',len(doc.comments))
