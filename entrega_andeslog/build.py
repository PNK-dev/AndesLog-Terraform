from docx import Document
from docx.shared import Pt
from pathlib import Path
from docx.oxml import OxmlElement
import re
root=Path.cwd(); out=root/'entrega_andeslog'; src=root.parent/'Grand Finale'/'Plantilla final.docx'
d=Document(src)
from docx.enum.style import WD_STYLE_TYPE
for name in ['Heading 1','Heading 2']:
 if name not in [x.name for x in d.styles]: d.styles.add_style(name, WD_STYLE_TYPE.PARAGRAPH)
body=d.element.body
for child in list(body):
 if child.tag.endswith('}sectPr'): continue
 body.remove(child)
for txt in ['PROYECTO INTEGRADOR','Diseño e implementación de un centro de datos cloud empresarial','Universidad Peruana Unión','Facultad y escuela profesional: por completar','Curso: Cloud Computing','ANDESLOG PERÚ S.A.C.','Arquitectura multicloud con AWS y Microsoft Azure','Integrantes, docente, ciclo y fecha de entrega: por completar']:
 p=d.add_paragraph(txt); p.alignment=1
 p.runs[0].bold=True
p=d.add_paragraph('Estado de referencia: evidencias documentales del 10 al 15 de noviembre de 2026. El estado de los recursos debe verificarse antes de la sustentación.'); p.runs[0].italic=True
d.add_page_break()
content='''
# 2. Resumen ejecutivo
AndesLog Perú S.A.C. es una empresa logística B2B ficticia que requiere registrar inventario, pedidos y transporte, y compartir archivos corporativos. El proyecto implementa en cuentas académicas una arquitectura multicloud que combina AWS y Microsoft Azure, en sustitución de OCI, mediante redes segmentadas y servicios administrados.
AWS ejecuta el ERP en EC2 privadas detrás de un balanceador y conserva la información en PostgreSQL RDS Multi-AZ. Azure aporta VPN de usuarios, Azure Files, Function y Blob. Terraform describe gran parte de los recursos. Se documentaron integración de eventos, reemplazo de un nodo, copia de ocho archivos, conmutación de routers y restauración aislada de RDS. Son pruebas acotadas y fechadas: el RTO de 30 minutos, el RPO de 5 minutos y la recuperación regional completa aún no están acreditados.
# 3. Descripción de la empresa
## 3.1 Información general
El caso describe una empresa logística B2B con sede central en Lima y operaciones consideradas en Arequipa y Trujillo. El número de trabajadores, usuarios simultáneos y horario de operación no consta en las fuentes revisadas; el equipo debe completarlos sin presentarlos como mediciones reales.
## 3.2 Estructura organizacional
Para el caso se consideran gerencia, administración, operaciones y tecnología. Esta es una agrupación funcional de referencia, no un organigrama validado.
## 3.3 Servicios tecnológicos utilizados
El ERP gestiona almacenes, inventario, pedidos y transporte; PostgreSQL conserva transacciones; Azure Files permite compartir archivos; las herramientas de monitoreo y copias apoyan la continuidad.
# 4. Problemática de la empresa
## 4.1 Situación actual
El punto de partida es un escenario académico de infraestructura centralizada y poco escalable. No se dispone de un inventario real previo de servidores, sistemas operativos, conectividad o costos; no se inventan sus valores.
## 4.2 Problema principal
La dependencia de infraestructura centralizada sin redundancia, segmentación, monitoreo y recuperación verificados dificulta sostener los servicios logísticos ante fallas o crecimiento.
## 4.3 Problemas específicos
Se identifican interrupción ante falla de un servidor; capacidad limitada; exposición de capas internas; respaldos no verificados; detección tardía de fallas; y cambios manuales difíciles de reproducir.
# 5. Requerimientos del proyecto
## 5.1 Requerimientos funcionales
RF01 publicar el ERP; RF02 almacenar y consultar transacciones; RF03 permitir acceso autorizado a archivos; RF04 enviar eventos del ERP a Azure; RF05 contar con monitoreo y copias; RF06 automatizar una parte relevante de la infraestructura.
## 5.2 Requerimientos no funcionales
Disponibilidad: dos nodos en zonas distintas y reemplazo de instancia. Seguridad: controles de identidad, segmentación y cifrado. Recuperación: copias y restauraciones verificables. Escalabilidad: ajustar cantidad de nodos. Observabilidad: métricas, registros y alertas. Mantenibilidad: código versionado. Costos: controlar tiempo activo y recursos retenidos. Su cumplimiento se contrasta con las pruebas de la sección 22, no solo con la existencia del recurso.
## 5.3 Restricciones
Cuentas académicas, créditos limitados, sesiones temporales y cuotas. Academy denegó Customer Gateway, CloudFront e Instance Refresh durante los ensayos. AWS se usa en us-east-1; Azure en Chile Central, Mexico Central y West US 2. El entorno es un laboratorio y no implica un SLA de producción.
# 6. Selección de los modelos cloud
EC2 y las redes virtuales representan IaaS. RDS, Azure Functions, Azure Files y Blob aportan capacidades administradas para base de datos, integración y almacenamiento. No se añade SaaS artificialmente: el ERP es una aplicación propia del caso.
# 7. Modelo de despliegue cloud
El despliegue es multicloud sobre nubes públicas de AWS y Azure, con redes y recursos privados dentro de cada proveedor. Es multicloud porque se demuestra una integración entre ambos; la VPC y VNet por sí mismas no constituyen nube privada ni infraestructura híbrida local.
# 8. Arquitectura general de la solución
## 8.1 Arquitectura lógica
Usuario → DNS y Azure Traffic Manager → HTTPS y ALB AWS → ERP en EC2 privadas → PostgreSQL RDS. De manera independiente, un evento se registra en la base y un worker lo envía por HTTPS/HMAC a Azure Function para archivarlo en Blob. El usuario corporativo puede acceder a Azure Files mediante VPN P2S y endpoint privado.
## 8.2 Arquitectura física cloud
AWS usa una VPC y dos zonas de disponibilidad en us-east-1. Azure ubica la red y Files principal en Chile Central, una copia en Mexico Central y la integración en West US 2. Los backups RDS también se replican a us-west-2. Las zonas e IP asignadas deben comprobarse en los portales del despliegue vigente.
## 8.3 Arquitectura AWS
ALB termina HTTPS con ACM y distribuye a nodos de un ASG privado. El backend recibe HTTP 8080. RDS privado acepta PostgreSQL 5432 desde aplicación. ECR conserva la imagen, Secrets Manager el secreto de ejecución y CloudWatch la telemetría. NAT por zona proporciona salida cuando la infraestructura está activa.
## 8.4 Arquitectura Azure
Un gateway activo-activo ofrece VPN P2S con Microsoft Entra. Azure Files y Blob usan Private Endpoints; Functions recibe eventos por HTTPS/HMAC y accede al Blob mediante identidad administrada. Monitor y Application Insights proporcionan señales y registros.
## 8.5 Arquitectura multicloud final
Los eventos ERP → Function viajan por Internet con HTTPS/HMAC. Otra ruta distinta conecta las subredes AWS con Azure Files mediante routers Tailscale y TCP 445. Academy bloqueó la VPN Site-to-Site administrada por AWS. Traffic Manager tiene un destino ERP activo; no demuestra conmutación regional automática.
# 9. Diseño de red
## 9.1 Direccionamiento IP
AWS: VPC 10.10.0.0/16; públicas 10.10.1.0/24 y 10.10.2.0/24; aplicación 10.10.11.0/24 y 10.10.12.0/24; datos 10.10.21.0/24 y 10.10.22.0/24. Azure corporativa: 10.20.0.0/16; endpoint Files 10.20.11.0/24; GatewaySubnet 10.20.255.0/27 y pool P2S 172.30.60.0/24. Integración: 10.30.0.0/16; recuperación de archivos: 10.22.0.0/16. Las IP observadas de Private Endpoints pueden cambiar tras recreación.
El Excel de direccionamiento registra la configuración anterior sin HA de routers; debe corregirse antes de adjuntarlo. Consultar docs/TAILSCALE_PRUEBA.md para la configuración más reciente.
## 9.2 AWS VPC
Las públicas alojan ALB y salida NAT; las privadas de aplicación alojan los nodos y las de datos, RDS. El Internet Gateway y las rutas permiten la conectividad necesaria. Security Groups separan ALB, ERP y base. Comprobar tablas de rutas y NACL efectivas en la consola sin atribuir reglas no verificadas.
## 9.3 Azure VNet
Las VNets corporativa, integración y recuperación se conectan mediante peering y DNS privado. NSG en subredes de endpoints limitan el tráfico previsto. El acceso SMB requiere autenticación adicional a la VPN. Deben comprobarse asociaciones y reglas vigentes.
## 9.4 Diagrama de topología
El recorrido se describe en las secciones 8 y 9. Los gráficos antiguos de Grand Finale indican un solo router por nube y ausencia de HA; no se deben presentar como diagrama actual sin corregirlos.
# 10. Servicios de cómputo
El ASG ejecuta dos nodos del ERP y sus workers, uno por zona, con capacidad máxima de tres. El laboratorio referencia t3.micro. La versión HA documenta dos routers AWS y tres Azure. La Function Flex ejecuta ingesta y sincronización. SO, vCPU, memoria, discos, IP y estado exactos deben verificarse en los portales; las instancias ASG y sus IP pueden cambiar. RDS es administrado, no PostgreSQL instalado en una VM propia.
# 11. Almacenamiento
EBS proporciona discos a EC2; RDS almacena datos y copias de PostgreSQL. Azure Files principal es ZRS y privado; una cuenta independiente recibe una copia en Mexico Central. Blob privado almacena eventos y ECR conserva la imagen del ERP. La copia de Files es unidireccional y no elimina archivos exclusivos del destino; no es una instantánea consistente ni una recuperación automática.
# 12. Base de datos
PostgreSQL en Amazon RDS es privado, cifrado y Multi-AZ, con siete días de backups automáticos y copia regional de backups. El standby sirve a la disponibilidad y no es una réplica de lectura. RDS reduce administración de base frente a instalarla en VM; aun así se requiere probar la restauración y reconexión del ERP.
# 13. Seguridad
## 13.1 Identidad y acceso
AWS Academy utiliza roles existentes y LabRole puede ser más amplio de lo deseable. La VPN Azure usa Entra; la Function usa identidad administrada. El rol personalizado de ingesta permite lectura y escritura sin una acción explícita de borrado, pero permite sobrescribir. Files usa una credencial SMB distinta y amplia. No se afirma mínimo privilegio integral.
## 13.2 Seguridad de red
Cliente autorizado → ALB TCP 443; ALB → ERP TCP 8080 desde su Security Group; ERP → RDS TCP 5432 desde el SG de aplicación; clientes P2S y routers autorizados → Files TCP 445; Function → endpoints privados HTTPS 443. La Function recibe solicitudes públicas firmadas con HMAC. El CIDR público real del ALB debe verificarse.
## 13.3 Cifrado
HTTPS protege navegador a ALB y ERP a Function; ALB a ERP utiliza HTTP dentro de la VPC, por lo que no existe TLS extremo a extremo en ese flujo. La restauración aislada consultó PostgreSQL con TLS verify-full. RDS y almacenamiento usan cifrado en reposo; Tailscale protege el transporte de su ruta privada.
## 13.4 Gestión de secretos
Secrets Manager administra el secreto del ERP. No mostrar contraseñas, claves, tokens, estado Terraform ni archivos sensibles en el documento, el repositorio o el video.
# 14. Alta disponibilidad
ALB y ASG distribuyen el ERP entre zonas; RDS mantiene standby Multi-AZ. El 10/11 un ensayo registró 300 sondas sin falla y reemplazo de nodo en 335 segundos. Se registraron eventos de failover RDS, pero el cambio de zona quedó inconcluso. En la ruta Tailscale se probaron fallas individuales; una convergencia AWS tardó aproximadamente 40 segundos. Estas pruebas no acreditan recuperación ante pérdida de región.
# 15. Balanceo de carga
El ALB recibe HTTPS 443 y envía HTTP 8080 al grupo de destinos. El health check para reemplazo usa /api/health/live; una sonda separada usa /api/health/ready. La evidencia de estado se consulta en EC2 → Target Groups → Targets; deben observarse los dos destinos saludables cuando el ERP esté activo.
# 16. Escalabilidad
El ASG está configurado con mínimo y deseado 2, máximo 3 y objetivo de CPU de 60 %. Esto es escalamiento horizontal; cambiar el tamaño de una instancia sería vertical. No se acredita que una prueba real haya provocado el escalamiento por CPU. Comprobar cuota EC2 antes de reactivar.
# 17. Monitoreo y observabilidad
CloudWatch dispone de dashboard y alarmas; SNS envía notificaciones. El 15/11 se forzó una alarma RDS a ALARM y se confirmó el correo: prueba de entrega, no de CPU alta. También existen alarmas de 5xx y p95 de latencia del target, sin evidencia revisada de activación real de esos umbrales. Azure Monitor y Application Insights recogen señales y trazas; falta demostrar la entrega real del Action Group. No afirmar métricas de memoria sin agente o señal confirmada.
# 18. Automatización e Infrastructure as Code
Terraform organiza AWS y Azure en environments/lab/aws y environments/lab/azure, con roots adicionales para DNS y recuperación. HCP Terraform guarda estado remoto y la ejecución es local. Los scripts coordinan despliegue y pausa. Las simulaciones no prueban un ciclo completo real desde un clon. Mostrar código, variables de ejemplo y recursos sin exponer state ni secretos.
# 19. Continuidad del negocio
## 19.1 Activos críticos
ERP, PostgreSQL, archivos compartidos, integración de eventos y configuración de red.
## 19.2 RTO
La meta de recuperación es de 30 minutos; no está acreditada para la recuperación integral.
## 19.3 RPO
La meta de pérdida máxima es de cinco minutos; no está demostrada. Se observó una antigüedad aproximada de 13 minutos para un punto regional durante la puesta en marcha, sin representar estado estable.
## 19.4 Estrategia de respaldo
RDS mantiene backups automáticos y copia regional con retención de siete días. Azure Files mantiene copia en Mexico Central. La prueba en nube de archivos usó intervalos de 15 minutos; la versión de código que programa cada minuto requiere validación real. Una marca de éxito no garantiza consistencia ni RPO.
## 19.5 Recuperación
Identificar incidente y punto recuperable, aislar escritores, restaurar RDS en red aislada, comprobar TLS y datos, preparar el endpoint y validar operación de negocio antes de habilitar tráfico. La reconexión integral de ERP no se ha probado. En Files deben validarse contenido, permisos y promoción manual antes de habilitar escrituras.
# 20. Arquitectura multicloud
Una operación del ERP registra un evento en PostgreSQL mediante outbox. Un worker envía HTTPS/HMAC a Azure Function y esta archiva en Blob privado. La prueba del 15/11 registró 401 sin firma, aceptación firmada, 200 para duplicado idéntico y 409 para el mismo ID con contenido diferente. El túnel Tailscale es otra ruta y no transporta este evento.
# 21. Optimización de costos
El presupuesto de referencia de producción estima aproximadamente USD 853 mensuales con VpnGw1AZ o USD 1 094 con VpnGw2AZ para 730 horas y supuestos específicos. Es parcial, incluye S2S objetivo no desplegado en Academy y no representa la factura académica. Actualizar precios y cotizar inventario, NAT, ALB, gateway, DNS resolver, endpoints, datos y transferencia.
La pausa registrada redujo ASG a cero, eliminó NAT y detuvo cargas. ALB, gateway, resolver, discos, almacenamiento y copias conservados pueden generar cargos. RDS detenido se inicia automáticamente después de siete días. Consultar facturación real y estado antes y después de grabar.
# 22. Pruebas del proyecto
## 22.1 Pruebas funcionales
Operación sintética de inventario con persistencia y evento entregado a Azure. Evidencia: docs/PRUEBA_RECUPERACION_RDS_2026-11-15.md. Repetir en vivo si el entorno está activo.
## 22.2 Pruebas de conectividad
Se negoció SMB desde routers y después desde ambos nodos ERP hacia Files por Tailscale. Esa negociación no demuestra lectura o escritura autenticada de archivos desde la aplicación. El acceso P2S del usuario debe verificarse por separado.
## 22.3 Pruebas de seguridad
La Function rechazó solicitud sin firma y gestionó duplicados según la sección 20. El rol no incluye acción explícita de borrado; no se ensayó una operación de borrado para demostrar su denegación.
## 22.4 Pruebas de alta disponibilidad
El ensayo histórico de web registró 300 sondas sin fallo y reemplazo en 335 segundos. El ensayo de routers registró aproximadamente 40 segundos en una conmutación AWS. Consultar docs/RESILIENCIA.md y docs/TAILSCALE_PRUEBA.md para condiciones.
## 22.5 Pruebas de recuperación
El 15/11 se restauró un snapshot manual RDS en una instancia aislada de us-east-1. Se verificó un movimiento de tres unidades y saldo tres con TLS; Terraform tardó 16 min 47 s incluida configuración posterior. No se redirigió el ERP ni se verificaron todas las tablas; la instancia temporal se eliminó. Una restauración regional llegó a available sin consultar datos ni conectar el ERP.
## 22.6 Pruebas de monitoreo
La transición simulada de alarma confirmó entrega SNS, no detección de sobrecarga real. Quedan por demostrar Action Group y umbrales reales de 5xx y p95.
# 23. Resultados
Se documentó una integración funcional entre proveedores y ensayos de nodo, evento, copia de ocho archivos, routers y restauración aislada. No se ha demostrado recuperación regional completa, cumplimiento de RTO/RPO ni capacidad para un número determinado de usuarios. Las pruebas históricas no prueban que los recursos estén activos hoy.
# 24. Conclusiones
La distribución por zonas y el reemplazo de nodo mostraron tolerancia en una prueba acotada. Los eventos aportaron integración real y HMAC. La segmentación redujo exposición, aunque persisten limitaciones de permisos, SMB y cifrado interno. La restauración verificó un caso parcial. La capacidad automática está configurada pero debe probarse con carga representativa. Los costos requieren control de recursos activos y retenidos.
# 25. Recomendaciones
Generar capturas actuales; probar escalamiento real y alertas Azure; ensayar recuperación integral y promoción de archivos con aislamiento de escritores; reducir permisos; mejorar autenticación SMB; revisar costos; corregir diagramas y el Excel antiguos; registrar fechas, duraciones y resultados sin exponer credenciales.
# 26. Referencias
[1] Repositorio: README.md, docs/ARQUITECTURA_TERRAFORM.md, docs/RESILIENCIA.md, docs/TAILSCALE_PRUEBA.md, docs/PRUEBA_RECUPERACION_RDS_2026-11-15.md y docs/VERIFICACION_SEGURIDAD_MONITOREO_2026-11-15.md. [2] AWS RDS, https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/USER_RestoreFromSnapshot.html. [3] Microsoft Azure Private Endpoint, https://learn.microsoft.com/en-us/azure/private-link/private-endpoint-overview. [4] HashiCorp Terraform, https://developer.hashicorp.com/terraform/docs.
# 27. Anexos y guía para el evaluador
Arquitectura y red: secciones 8–9 y docs/ARQUITECTURA_TERRAFORM.md; corregir gráficos y Excel anteriores a HA. Seguridad: sección 13, Security Groups, NSG y roles. Código: environments/lab/aws, environments/lab/azure y scripts. Monitoreo: CloudWatch y Application Insights. Pruebas: docs/RESILIENCIA.md y docs/TAILSCALE_PRUEBA.md. Recuperación: docs/PRUEBA_RECUPERACION_RDS_2026-11-15.md. Presupuesto: docs/PRESUPUESTO_PRODUCCION.md.
Pendiente antes de entregar: datos de portada, capturas propias fechadas, estado real de recursos, diagramas corregidos, inventario completo de cómputo y presupuesto del laboratorio. El documento es una base técnica sustentada, no evidencia de funcionamiento actual en vivo.
'''
d.add_paragraph('Índice')
d.add_paragraph('En Word, use Referencias → Tabla de contenido para generar el índice automático después de revisar el documento.')
for ln in content.strip().splitlines():
 ln=ln.strip()
 if not ln: continue
 if ln.startswith('## '): d.add_paragraph(ln[3:])._p.get_or_add_pPr().get_or_add_pStyle().val='Heading2'
 elif ln.startswith('# '): d.add_paragraph(ln[2:])._p.get_or_add_pPr().get_or_add_pStyle().val='Heading1'
 else: d.add_paragraph(ln)
for section in d.sections:
 section.header.paragraphs[0].text='ANDESLOG | Proyecto integrador Cloud Computing'
file=out/'Informe_AndesLog_Plantilla_Final.docx'; d.save(file)
print('Created',file, 'paragraphs',len(d.paragraphs))
