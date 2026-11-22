# Seguridad y monitoreo — evidencia del 15 de noviembre de 2026

## Notificación de AWS

- Tema SNS: `andeslog-lab-alarm-email`, región `us-east-1`.
- La suscripción del correo del operador pasó a confirmada. No se incluyen el
  correo, los enlaces de confirmación ni otros datos personales en este reporte.
- Se asignó temporalmente el estado `ALARM` a
  `andeslog-lab-postgres-cpu-high` con un mensaje de prueba controlada; el usuario
  confirmó la recepción. El historial CloudWatch registró la ejecución exitosa
  de la acción SNS. Después se restauró el estado `OK` previo.
- Fue una transición de estado **simulada**, no una medición de CPU alta ni una
  prueba de que el umbral detecte una sobrecarga. RDS permanecía detenido.

## Permiso de eventos de Azure

La identidad `andeslog-lab-erp-ingest-id` dejó de usar `Storage Blob Data
Contributor` en el contenedor `erp-events`. Terraform creó y asignó el rol
personalizado `andeslog-lab-erp-blob-writer-13fdbba3`, limitado al contenedor,
con acciones de lectura y escritura de blobs, sin una acción de borrado. Se
revisaron sus asignaciones conocidas, incluida la herencia: además del nuevo rol
solo figuraba `Monitoring Metrics Publisher` en Application Insights.

Se encendió brevemente la Function y se detuvo después de la prueba. El evento
sintético `7afc650c-4723-4b82-aa08-47c2209d1540` produjo estos resultados:

1. Solicitud sin firma: **401**.
2. Solicitud firmada: evento almacenado.
3. Repetición idéntica: **200**, reconocida como duplicado.
4. Mismo ID con contenido distinto: **409**.

Esto demuestra autenticación HMAC y lectura/escritura para esas operaciones;
no se intentó borrar un blob ni se demuestra una denegación absoluta ante
futuras asignaciones RBAC heredadas. El rol permite escritura y, por tanto, no
debe describirse como inmutable. La Function volvió a `Stopped` y RDS siguió
detenido. El evento sintético permanece en Blob.

El rol restringido es ahora la preferencia predeterminada para un entorno
nuevo. Los scripts conservan la elección anterior cuando existe un estado o
configuración local; una cuenta sin permisos para definir y asignar roles debe
resolver esa limitación o elegir conscientemente el rol integrado más amplio.
Las pruebas locales de Azure finalizaron con 22 casos aprobados, incluidos los
cinco casos de controles de red y roles.

Repetición controlada, solo con la Function iniciada y permisos de lectura del
estado HCP:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-erp-ingest-rbac.ps1 -Execute
```

El comando crea un nuevo evento sintético; no imprime el secreto HMAC. No lo
ejecutes contra un entorno real sin acordar la ventana y el registro de prueba.
