# Prueba de respaldo y restauración de RDS — 15 de noviembre de 2026

## Alcance

Primero se probó la recuperación de una copia de la base PostgreSQL del ERP en la misma región de AWS (`us-east-1`), sin sustituir la base principal. Se utilizaron datos ficticios y una instancia restaurada aislada. Más tarde se realizó la prueba regional descrita abajo. Ninguna de las dos pruebas cambió el ERP a la copia ni demuestra la recuperación completa ante la pérdida de una región.

## Procedimiento y resultados observados

1. El ERP respondió detrás del balanceador con dos destinos saludables en zonas distintas. Se creó el almacén y producto `DEMO-D31A082EDAD9` y una entrada de tres unidades. Un reintento no duplicó el movimiento `90a8b89e-840d-4044-b83e-613c7f7da9c7`.
2. Se creó el snapshot manual cifrado `andeslog-lab-manual-prueba-20261115a` desde `andeslog-lab-postgres`. AWS lo marcó `available`; su hora de creación fue `2026-11-15 06:39:40 UTC`.
3. Mediante `environments/recovery/aws-restore` se restauró el snapshot en `andeslog-restore-test-20261115a`, una instancia privada y cifrada. AWS registró la restauración desde el snapshot a las `06:47:04 UTC` y completó su conversión a Multi-AZ a las `06:54:12 UTC`. Terraform completó la creación en 16 minutos y 47 segundos, incluida la configuración posterior.
4. Un verificador temporal en un nodo autorizado consultó la copia mediante PostgreSQL con TLS `verify-full`. A las `06:50:18 UTC` obtuvo `RESTORE_TEST_OK movements=1 movement_quantity=3 inventory_balance=3 tls=verify-full`. Después se retiró del nodo su grupo de seguridad temporal.

La operación comprobó la presencia y coherencia de un registro concreto y su saldo. No demuestra la integridad de todas las tablas ni acredita por sí sola un RTO o RPO de producción. La restauración se hizo en la región original y no se redirigió el ERP a la copia. Los backups automáticos de la instancia principal tenían configurados siete días de retención; la prueba ejecutada utilizó un snapshot manual, no una recuperación puntual de esos backups.

La prueba también verificó un evento del ERP desde PostgreSQL hacia Azure Function y Blob, y una negociación SMB desde AWS hacia el endpoint privado de Azure Files mediante Tailscale. En ese ejercicio se usó una única ruta; después se implementó y probó la conmutación entre routers descrita en [Tailscale](TAILSCALE_PRUEBA.md). La exposición del ERP fue HTTP temporal y restringida a la IP del operador por la denegación de CloudFront en AWS Academy; no se usaron datos reales. Posteriormente se habilitó HTTPS con certificado ACM y el subdominio externo.

## Recursos temporales

Terraform eliminó los cuatro recursos del espacio de recuperación: la instancia restaurada, su grupo de subredes, su grupo de seguridad y la regla de entrada. También se eliminó el grupo de seguridad temporal del verificador y el snapshot manual `andeslog-lab-manual-prueba-20261115a`. No se creó un snapshot final de la copia desechable. El almacenamiento Azure Files principal y la instancia RDS principal permanecieron intactos; la infraestructura principal quedó desplegada y sigue generando cargos.

## Restauración del backup regional en Oregon

El mismo día se restauró un backup automático replicado a `us-west-2` en una VPC aislada creada para la prueba. La instancia temporal llegó a estado `available`; AWS reportó Multi-AZ, cifrado y ausencia de IP pública. La primera observación de disponibilidad ocurrió aproximadamente 13 minutos después de la solicitud de creación, pero hubo una interrupción de credenciales durante la espera. No se consultaron registros de esa copia ni se conectó el ERP, por lo que el resultado no acredita integridad ni un RTO de negocio.

Tras confirmar que el backup original seguía replicándose, se eliminaron los nueve recursos temporales de la restauración, incluida su VPC. La copia regional de backups y la base principal quedaron conservadas. En una observación de la puesta en marcha, el punto recuperable regional tenía aproximadamente 13 minutos de antigüedad: no queda demostrado el objetivo de RPO de cinco minutos. La [guía de resiliencia](RESILIENCIA.md) describe la alarma y los límites de esta prueba. Las afirmaciones de recursos activos se refieren al momento de cada ejercicio; verifica su estado actual en AWS y Azure.
