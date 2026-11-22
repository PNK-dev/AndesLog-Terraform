# Verificación de despliegue y resiliencia — 18/11/2026

**Estado: baja total completada.** Los grupos de recursos AndesLog ya no existen en Azure; AWS no conserva instancias, volúmenes ni bases/snapshots del proyecto. Los estados remotos de los tres roots Terraform están vacíos. El operador autorizó eliminar también los archivos y snapshots. Los resultados de esta página corresponden al despliegue anterior a esa baja.

## Cambios necesarios encontrados durante esta ejecución

- Monitorización detallada de EC2: CPU cada minuto para la política existente de target tracking al 60%.
- Prueba `scripts/test-autoscaling.ps1`: CPU real limitada, evidencia de la política, nuevo target sano y retorno automático. No sustituye una prueba de capacidad HTTP.
- Recreación Tailscale: se descartan aprobaciones antiguas y se prepara HA por fases cuando no existen routers; una configuración retenida no activa rutas de una flota nueva.
- `iniciar.ps1 -ResumeUninitializedBootstrap`: permite reanudar una creación incompleta; exige secreto sin versiones, ASG vacío y bootstrap habilitado. Admite una imagen inmutable coincidente con el overlay.
- Compatibilidad PowerShell 5.1: se conserva el JSON original de los outputs para no envolver listas de routers en un objeto adicional.
- Reintentos acotados para el bloqueo local de Docker y errores transitorios de lectura HCP; los errores persistentes siguen deteniendo la operación.
- El despliegue HA solicitado explícitamente reactiva el controlador de conmutación después de comprobar los routers. Las fases internas de Tailscale reutilizan el estado recién actualizado; los planes finales siguen refrescando el estado real.

## Evidencia disponible

| Componente | Resultado observado |
| --- | --- |
| AWS — primer apply | Completado; RDS restaurado desde `andeslog-lab-manual-baja-20261116`, sin eliminar el snapshot original. |
| RDS | `available`, Multi-AZ, primario `us-east-1b`, standby `us-east-1a`, privado, cifrado y retención de siete días. |
| Conmutación RDS | AWS registró `Multi-AZ instance failover started` y `completed` separados por 59,885 segundos; la base volvió a `available`. No había tráfico ERP. La API mantuvo `us-east-1b` como AZ principal: no se acreditó cambio de zona mediante ese campo ni RTO de la aplicación. |
| Routers / SMB | Dos routers AWS y tres Azure autorizados. Ambos nodos ERP negociaron SMB con `10.20.11.4:445`, dialecto `0x0302`. Controlador HA reactivado. |
| ACM / DNS | HTTPS válido en `https://andeslog-erp.wimiline.com`; CNAME externo conservado, Traffic Manager actualizado al ALB nuevo. La caché DNS del resolvedor local tardó en reconocer el perfil recreado; se resolvió sin modificar el dominio. |
| Azure | Gateway `VpnGw1AZ` activo-activo `Succeeded`; routers B/C en zonas 1/2; endpoints Files `10.20.11.4`, Files DR `10.22.11.4` y Blob `10.30.1.4`, aprobados. Cuentas ZRS. Function zonal publicada y habilitada. |
| ERP web | Login, ocho páginas, cliente, producto, pedido, vehículo, conductor y viaje comprobados. El viaje pasó a `en_ruta` y `completado`; el pedido terminó `entregado`. Logout volvió a exigir login. |
| Inventario | Movimiento creado desde HTTPS y reintentado sin duplicarlo. Operación `e3888bee-735d-4577-ada9-ade7b27a60ef`. |
| Carga HTTP | 300 GET de readiness, concurrencia de 1/2/5/10, cero errores o respuestas lentas; p95 307,6 ms, máximo 383,4 ms, duración 19,5 s. Es una prueba pequeña de lectura, no una estimación de capacidad máxima de usuarios. |
| Autoescalado real | La CPU media medida alcanzó 85,07% y la política existente al 60% aumentó automáticamente la capacidad de 2 a 3. Los tres targets quedaron sanos. Se detuvo la carga y se inició la baja por petición del operador: el retorno automático de 3 a 2 **no quedó verificado**. La reducción a cero durante la baja no cuenta como prueba de scale-in. |
| Flujo ERP → Azure | Evento de inventario `5ca5fee9-85f2-528f-b676-cde2da260de7` con estado `delivered` en RDS y traza Azure `Stored ERP event ... (erp.inventory.movement_recorded)`. Objeto `erp-events/5ca5fee9-85f2-528f-b676-cde2da260de7.json`. |
| Copia Files DR | Archivo nuevo `dr-evidence-20261118-0d3b26aceed0.txt`, 108 bytes, disponible en México tras 32,4 s. SHA-256 idéntico en origen/réplica: `d893c5c92942b15dfe71f22494bdfd82cbe8200131bd42004c6e8336f8db3829`. Reglas temporales de diagnóstico y Run Command eliminados. No acredita recuperación regional completa. |
| Coherencia Terraform | Plan final AWS y plan final Azure: `No changes`. Bootstrap temporal eliminado; datos y componentes operativos conservados. |

Logs de esta ejecución, excluidos de Git: `.lab-runtime/apply-aws-final-20261118.log` y `.lab-runtime/apply-azure-final-20261118.log`. No contienen credenciales intencionadamente; no deben publicarse sin revisión.

La evidencia de conmutación está en `.lab-runtime/rds-failover-events-20261118.json`. El sondeo que exigía una AZ diferente se detuvo al confirmar el evento de finalización y la recuperación de disponibilidad; no se presenta esa condición más estricta como aprobada.

Evidencia funcional adicional: `.lab-runtime/erp-business-test-20261118.log`, `erp-lifecycle-20261118.json`, `erp-http-load-20261118.log`, `business-event-delivery-20261118.json` y `business-azure-trace-20261118.json`. El detalle de Files está en [la revisión Azure](REVISION_RESILIENCIA_AZURE_2026-11-18.md).

Esta ejecución requirió corregir fallos de reanudación y continuar mediante las mismas rutinas de `lab.ps1` sobre la infraestructura ya creada. No se presenta como un ciclo ininterrumpido desde un clon vacío. No se ejecutó una prueba de caída completa de región. La prueba de autoescalado se interrumpió después de demostrar 2→3 para priorizar la baja solicitada; no acredita el ciclo completo 2→3→2.

Evidencia de autoescalado: `.lab-runtime/autoscaling-final-20261118.log` registra tres targets sanos a los 439, 458 y 476 segundos; `.lab-runtime/autoscaling-scaleout-activity-20261118.json` conserva la actividad disparada por la alarma real. Se amplió la ventana del script a 25 minutos para observar scale-in y drenaje; sus 22 casos locales pasan, pero esa ventana no se volvió a probar en la nube.

## Baja total y próxima recreación

- AWS: Terraform terminó con `Destroy complete! Resources: 89 destroyed.`. Las consultas posteriores no encontraron EC2 activos, Elastic IPs, buckets AndesLog ni secretos AndesLog en la región usada; tampoco bases, snapshots ni backups automatizados AndesLog en Virginia u Oregon.
- Azure: los grupos `andeslog-lab-rg` y `andeslog-edge-rg` ya no existen. Esto eliminó VPN Gateway, redes, Private Endpoints, Azure Files primario y réplica, Blob, Function y sus recursos relacionados. La lista de recursos Azure AndesLog quedó vacía.
- Se actualizaron los overlays locales para evitar importar almacenamiento eliminado o restaurar un snapshot inexistente. Los snapshots y metadatos de restauración del proyecto no están disponibles; Terraform conserva la definición de la arquitectura para crear una instalación nueva.
- La baja incluye Traffic Manager y el certificado ACM. El CNAME que administra el propietario del dominio no se modifica desde este proyecto: debe deshabilitarse mientras no exista el perfil `andeslog-erp-13fdbba3.trafficmanager.net` y verificarse al recrear el servicio.
- Los registros de los cinco equipos en la consola de Tailscale pueden permanecer desconectados; su presencia no conserva las máquinas virtuales eliminadas. Se pueden borrar manualmente de Machines. Una recreación requerirá nuevas autorizaciones.
- Código, diagrama y evidencias locales se conservan. No se hizo commit ni push en esta operación. La baja completa no demuestra todavía un ciclo de despliegue nuevo sin interrupciones.

## Topología

[Diagrama PNG](TOPOLOGIA_FINAL_2026-11-18.png) · [SVG ampliable](TOPOLOGIA_FINAL_2026-11-18.svg) · [Descripción](TOPOLOGIA_FINAL_2026-11-18.md).

El diagrama representa la configuración desplegada durante estas pruebas y definida por `iniciar.ps1`; no un inventario de recursos activos después de la baja. La entrega de eventos de negocio usa ERP/outbox → HTTPS/HMAC → Azure Function → Blob privado. Tailscale ofrece el camino SMB hacia Azure Files y se verifica por separado. S3 es opcional y no estuvo activo en esta sesión.
