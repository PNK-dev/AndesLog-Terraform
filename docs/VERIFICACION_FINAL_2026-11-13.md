# Verificación de AndesLog frente a la rúbrica final

Fecha: 13 de noviembre de 2026. Revisión de la infraestructura activa, del código y de las referencias de `Grand Finale`. En el caso de la empresa se usa Azure en lugar de OCI por decisión del proyecto. Esta evaluación no es una nota académica y no modifica la plantilla oficial.

## Evidencias principales

- El ERP respondió con su prueba de disponibilidad y conexión a base de datos. La prueba funcional creó un almacén y un producto sintéticos `DEMO-8B82495B8197` y registró un movimiento; al repetir la operación no se duplicó. Estos datos permanecen en el ERP.
- La operación `d9141fae-40cb-4928-9215-b30d0093c8d1` generó el evento `116317d7-c4d7-5d28-b865-63b6976a756a`; Application Insights registró que Azure lo almacenó a las 22:10:50 UTC. El flujo de eventos es HTTPS/HMAC hacia Azure Function: **no pasa por el túnel Tailscale**.
- Desde una EC2 del ERP en AWS se negoció SMB 3.0.2 por TCP 445 con el Private Endpoint de Azure Files mediante Tailscale. Esto prueba la negociación de red; no equivale a abrir un archivo con credenciales ni demuestra que el ERP use la carpeta para sus operaciones.
- Una prueba pequeña de 120 GET de disponibilidad, hasta 10 concurrentes, terminó con 0 errores, p95 de 259,9 ms y máximo de 262,2 ms. No representa carga sostenida, escrituras concurrentes ni una prueba de saturación.
- En una prueba controlada se retiró una EC2 web y Auto Scaling creó otra en su lugar. Se observaron 290 sondas de disponibilidad del ERP, con 0 fallidas; la recuperación de la flota se verificó en 324,3 segundos desde la solicitud. El grupo de destino tiene una espera de drenaje de 300 segundos. El resultado corresponde a este fallo puntual y no garantiza ausencia de interrupciones para todas las sesiones.
- La instancia RDS PostgreSQL estaba disponible, cifrada, privada y con Multi-AZ; el grupo de seguridad permite TCP 5432 desde el grupo de las EC2 web. Había un snapshot automático cifrado disponible, creado a las 19:11 UTC. No se ha demostrado una restauración de ese snapshot en RDS ni que contenga las operaciones posteriores.
- En Azure, el gateway remoto estaba `Succeeded` y activo-activo; los tres Private Endpoints inspeccionados estaban aprobados. El acceso público de las cuentas Files y Blob estaba deshabilitado; una solicitud anónima al endpoint público de Files recibió 403, lo cual por sí solo no distingue rechazo de red de rechazo de autenticación. La Function estaba `Running` y su endpoint de ingesta rechazó una solicitud sin autenticación con HTTP 401. Su identidad de ingesta tenía `Storage Blob Data Contributor` sobre el contenedor `erp-events`, que también permite borrar blobs; el rol reducido no estaba aplicado.
- Azure registró 30 sincronizaciones de Files con resultado exitoso y 0 errores en la ventana consultada. El registro de sincronización no demuestra una restauración ni la integridad completa de los archivos.
- En AWS había un dashboard CloudWatch, siete alarmas habilitadas y una suscripción SNS por correo confirmada. En Azure había tres alertas métricas y un Action Group de correo habilitados. No se comprobó en esta revisión la recepción efectiva de un nuevo correo.
- Localmente pasaron 52 pruebas del ERP; `terraform validate` para AWS y Azure; 3 pruebas simuladas de Tailscale AWS, 3 de Tailscale Azure, 5 de controles de red Azure y 15 del root experimental de recuperación. También pasaron las pruebas simuladas del script de entrada y del backup. Una prueba local con PostgreSQL verificó permisos, `pg_dump` y restauración de un almacén sintético; no fue una restauración de RDS.

## Revisión por criterio

| Criterio | Estado y evidencia | Pendiente para sustentación o cumplimiento completo |
| --- | --- | --- |
| 1. Problema y requerimientos | El ERP atiende almacenes, inventario, clientes, pedidos y transporte; Azure Files aporta carpeta corporativa. Hay una operación y un evento reales probados. | Vincular cada necesidad con capturas y resultados propios en la plantilla. |
| 2. Arquitectura | Capas AWS y Azure, balanceador, base, almacenamiento y Function identificables. | Actualizar el diagrama para mostrar separadamente eventos por HTTPS y SMB por Tailscale; señalar los límites de redundancia. |
| 3. Red | VPC, VNets, segmentación, reglas y Private Endpoints; negociación SMB entre nubes comprobada. | Demostrar con capturas rutas y controles; probar acceso autenticado a un archivo desde el origen previsto. |
| 4. Cómputo, almacenamiento y BD | ALB, EC2/ASG, RDS, Files, Blob y Functions funcionan en las pruebas indicadas. | Demostrar recorridos adicionales de pedidos, usuarios y viajes con datos de prueba. Dos EC2 web son réplicas de un servicio, no el número total de servicios cloud. |
| 5. Seguridad | Base privada, SG, NSG, cifrado de almacenamiento, endpoints privados, HMAC y rechazo de ingesta sin firma. | El ALB usa HTTP, sin TLS; no se detectó Web ACL regional. Azure Files usa clave compartida con permisos amplios y los permisos efectivos de la cuenta académica no acreditan mínimo privilegio integral. Completar análisis de riesgos y mejoras. |
| 6. Alta disponibilidad y escalabilidad | ASG con dos nodos en distintas AZ: reemplazo de un nodo comprobado, sin fallos en 290 sondas; RDS Multi-AZ y gateway remoto activo-activo configurados. | La ruta intercloud Tailscale tiene un router por nube, por lo que no es redundante. No se probó en esta revisión un failover de RDS o de región; el standby RDS no es réplica de lectura. |
| 7. Observabilidad | Dashboard y alarmas AWS; Application Insights, métricas y alertas Azure. | Demostrar disparo controlado y recepción efectiva de mensajes; conservar capturas. |
| 8. Infraestructura como código | Roots Terraform y scripts de inicio y baja; validaciones y pruebas simuladas correctas. | Aún debe demostrarse desde un clon el ciclo completo de creación y baja de esta versión. El registro de routers puede exigir aprobación en el navegador. |
| 9. Respaldos y recuperación | Backup automático RDS y sincronización Files; restore y verificación locales sintéticos. | Restaurar una copia real de RDS, verificar datos y medir; recuperar un archivo de la réplica y medir. RTO ≤30 min y RPO ≤5 min son objetivos, no resultados comprobados. La replicación regional automática de RDS no está demostrada. |
| 10. Integración multicloud | Evento empresarial AWS → Azure demostrado por el mismo identificador; conectividad privada SMB por Tailscale demostrada en forma separada. | No confundir los dos flujos: falta integrar funcionalmente el ERP con Files a través del túnel y probar redundancia del enlace. |
| 11. Costos | Componentes y condición de consumo identificables en los portales. | Actualizar presupuesto con precios y uso reales, incluir gateway, RDS Multi-AZ, Function, almacenamiento, respaldos y recursos conservados; validar alertas de presupuesto. |
| 12. Pruebas | ERP, carga acotada, seguridad negativa, red privada y pruebas locales ejecutadas. | Ampliar a flujos de negocio, fallo de RDS, restauración cloud y recepción de alertas. Registrar hora, capturas, resultados y limitaciones. |
| 13. Documentación | README y guías técnicas existentes; esta matriz documenta el corte de verificación. | Rellenar la plantilla oficial respetando su formato y agregar evidencias propias. |
| 14. Sustentación | Existen servicios y pruebas reales que se pueden mostrar y explicar. | Practicar recorrido, justificar controles y reconocer pendientes. Confirmar si la observación de ocho se refiere a servicios o a instancias; no son equivalentes. |

## Servicios principales para mostrar

En AWS: EC2, Auto Scaling, Application Load Balancer, VPC, RDS PostgreSQL, ECR, CloudWatch, SNS, Secrets Manager y Systems Manager. En Azure: Virtual Network, VPN Gateway, Azure Files/Storage, Private Link y Private DNS, Azure Functions, Blob Storage, Application Insights, Azure Monitor y Event Grid. Se mencionan como servicios o capacidades diferenciadas; conviene enseñar cada recurso existente en el portal y no confundir cantidad de servicios con cantidad de máquinas.

## Referencias

- [RDS Multi-AZ con una instancia de reserva](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/Concepts.MultiAZSingleStandby.html).
- [Consideraciones de red de Azure Files y Private Endpoint](https://learn.microsoft.com/en-us/azure/storage/files/storage-files-networking-overview).
- [Autenticación de Azure Files basada en identidad](https://learn.microsoft.com/en-us/azure/storage/files/storage-files-active-directory-overview).

La infraestructura seguía activa al cerrar estas comprobaciones y genera cargos. El contenido de Azure Files y los datos de prueba del ERP no se eliminaron.
