# Guion de video — AndesLog multicloud

Duración objetivo: **10:00 minutos**. Grabación de pantalla con narración; no es necesario mostrar el rostro. El video debe reflejar lo que realmente aparezca en el momento de grabar. Los resultados de noviembre de 2026 son históricos: si no se repite un ensayo, preséntalo como evidencia anterior y no como un resultado recién obtenido.

## Antes de grabar

1. Abre el informe final, el diagrama `AndesLog diagramas/Arquitectura_Multicloud.png`, los portales de AWS y Azure, el ERP, PowerShell y Azure VPN Client. Amplía al 125–150 % lo necesario para que los nombres sean legibles.
2. Al último corte el entorno estaba en **pausa conservadora**. El ERP, RDS, los routers Tailscale y la Function no funcionan mientras estén detenidos. Si vas a mostrar funcionamiento real, reactiva el entorno con el procedimiento vigente y verifica previamente los costos, las sesiones y la disponibilidad. El script de reactivación está en `scripts/reanudar-conservado.ps1`; su ciclo completo no había sido validado al cierre del informe. No confundas esa pausa con la eliminación total.
3. Verifica que el CIDR autorizado en el ALB incluya tu IP pública actual. Abre `https://andeslog-erp.wimiline.com`, confirma HTTPS y comprueba que los dos targets estén saludables. El acceso puede fallar si cambió la IP permitida o el DNS. No cambies reglas durante la grabación sin revisar antes el plan.
4. Conecta Azure VPN Client y comprueba que puedes abrir tu carpeta compartida de Azure Files con la credencial SMB separada. Prepara un archivo **ficticio** de prueba. Si la VPN no conecta, no afirmes que está funcionando; muestra la configuración y explica la prueba pendiente.
5. Prepara una operación ficticia en el ERP y su identificación para encontrar el evento en Azure. No necesitas mostrar la contraseña. Si no aparece el evento en el tiempo disponible, registra el resultado como pendiente.
6. Ten a mano una captura real o la documentación fechada de la restauración de RDS y del reemplazo de una EC2. La RDS restaurada de la prueba fue eliminada: no la presentes como si siguiera existiendo. Repetir un failover o una restauración requiere una ventana adicional y puede generar costos.
7. Oculta antes de grabar: contraseñas, claves de Storage, HMAC, tokens, cookies, códigos de acceso, contenido de `terraform.tfstate`, archivos de credenciales, enlaces de autorización y datos reales. Las pantallas de identidad o red deben mostrar solo lo necesario.

Para reanudar el entorno **conservado** desde el equipo que mantiene su configuración local, con credenciales activas y bajo supervisión:

```powershell
cd 'C:\Users\USUARIO\Desktop\UPeU\Ciclo 8\Cloud Computing\Terraform'
$env:TF_CLOUD_ORGANIZATION = 'AndesLog'
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\reanudar-conservado.ps1 -NotificationEmail 'correo-operador@example.com' -PlanOnly
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\reanudar-conservado.ps1 -NotificationEmail 'correo-operador@example.com'
```

El segundo comando inicia recursos facturables. Detente si el plan indica cambios inesperados, si fallan las credenciales o si el script no confirma readiness. Al terminar la grabación, usa el procedimiento de pausa acordado y comprueba su resultado:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\pausar-conservado.ps1 -NotificationEmail 'correo-operador@example.com'
```

La pausa conserva ALB, certificado, gateway, DNS y datos, por lo que siguen generando cargos. No ejecutes `Destroy` si deseas conservar el DNS del ALB o la base; la baja total tiene otras consecuencias.

## 00:00–00:45 — Presentación y problema

**Mostrar:** portada del informe y luego el diagrama general.

**Narración:**

> Soy Joe Miguel Vilca Bayona y presentaré AndesLog, un caso ficticio de logística B2B. La empresa necesita registrar almacenes, inventario, pedidos y transporte, además de compartir archivos corporativos. El problema que abordamos es cómo mantener estos servicios disponibles, proteger los datos y recuperarlos ante fallas, considerando que utilizamos cuentas académicas y créditos limitados. La solución emplea AWS y Microsoft Azure, en sustitución de OCI para este caso.

## 00:45–01:45 — Arquitectura y recorrido de una solicitud

**Mostrar:** `Arquitectura_Logica.png` o `Arquitectura_Multicloud.png`. Señala los bloques al narrar.

**Narración:**

> El usuario ingresa al ERP por HTTPS. El nombre de dominio resuelve a través de Traffic Manager hacia el balanceador de AWS, que usa un certificado ACM y distribuye las solicitudes a las instancias de aplicación. Estas acceden a PostgreSQL en RDS, que está en una red privada y tiene configuración Multi-AZ. En Azure, los usuarios corporativos acceden a Azure Files por una VPN de usuarios y un endpoint privado. Además, el ERP envía eventos a Azure Functions, que los guarda en Blob.
>
> La integración por eventos usa HTTPS y firma HMAC a través de Internet. Hay otro camino separado: Tailscale conecta routers de ambas nubes para una prueba SMB limitada hacia Azure Files. No debemos confundir ambos recorridos ni decir que la VPN administrada de AWS está activa: Academy bloqueó el permiso necesario para crearla.

## 01:45–02:55 — ERP y persistencia

**Mostrar:** `https://andeslog-erp.wimiline.com`; iniciar sesión sin enseñar la contraseña. Mostrar almacenes, inventario o pedidos. Si es viable, crear un registro ficticio y volver a consultarlo.

**Narración:**

> Este es el ERP funcional de AndesLog. Aquí registro y consulto información de la operación logística. La aplicación no guarda los datos en el navegador: las instancias de aplicación se conectan a una base PostgreSQL administrada por Amazon RDS. Al volver a consultar el registro podemos comprobar la persistencia en el flujo de aplicación. Usamos datos ficticios para la demostración.

**Comprobación opcional fuera de cámara:** `scripts/test-erp-demo.ps1 -Execute` crea datos sintéticos y valida idempotencia. Ejecútalo solo si estás dispuesto a conservar esos datos de prueba.

## 02:55–04:00 — AWS: balanceo, base y red

**Mostrar:** AWS Console, región `us-east-1`:

1. **EC2 → Target Groups → grupo web → Targets:** dos destinos `healthy` cuando esté operativo.
2. **EC2 → Auto Scaling Groups → andeslog-lab-web-asg:** capacidad y zonas.
3. **RDS → Databases → andeslog-lab-postgres → Connectivity & security / Configuration:** Multi-AZ y acceso público deshabilitado.
4. Si queda tiempo, **VPC → Subnets**: capas públicas, aplicación y datos.

**Narración:**

> El balanceador verifica la salud de las instancias. El grupo Auto Scaling busca mantener dos nodos y puede escalar hasta tres según la configuración. RDS mantiene un standby en otra zona; no se trata de una segunda base que usemos para consultas de lectura. La base no tiene acceso público y el Security Group permite el puerto 5432 desde la aplicación. Son dos instancias de un mismo servicio ERP, mientras que RDS, ALB y los demás son servicios distintos.

## 04:00–05:15 — Azure: carpeta corporativa y VPN

**Mostrar:**

1. Azure Portal → buscar **Virtual network gateways** → `andeslog-lab-vpngw` → Overview/Configuration.
2. Buscar **Private endpoints** → `andeslog-lab-files-pe` → conexión aprobada y dirección privada. El nombre o IP pueden cambiar si se recreó.
3. Cuenta de almacenamiento `andeslogfs13fdbba3679` → **File shares** → `andeslog`; mostrar que el acceso de red pública está deshabilitado.
4. Con VPN conectada, abrir la unidad de red y copiar un archivo ficticio. Evitar mostrar la clave de Storage.

**Narración:**

> Azure representa la parte corporativa. El empleado inicia Azure VPN Client con una identidad autorizada y después accede a la carpeta compartida. La autenticación para SMB es independiente de la VPN. El nombre de Azure Files se resuelve a un Private Endpoint; en la prueba documentada respondió la dirección 10.20.11.4. En este laboratorio Files todavía utiliza clave compartida, por lo que esa es una limitación de seguridad que corresponde mejorar.

Si no puedes montar la carpeta, muestra la pantalla de conexión y di que el montaje está pendiente. No uses un archivo local como si estuviera en Azure.

## 05:15–06:15 — Integración real entre nubes

**Mostrar:** Azure Portal → **Function App** → `andesloglab-erp-13fdbba3` → Functions / Application Insights. Localiza el evento de la operación de prueba en trazas o en el contenedor `erp-events`, si tu identidad tiene acceso. Enseña el identificador, no el contenido sensible.

**Narración:**

> Una operación del ERP genera un evento en la base de datos. Un worker lo envía por HTTPS con una firma HMAC a Azure Functions. La función valida la solicitud y usa una identidad administrada para almacenar el evento en un Blob privado. La prueba histórica registró un evento con el mismo identificador en el ERP y en Azure. En el entorno actual el rol de la identidad permite leer y escribir en el contenedor, pero no incluye explícitamente la acción de borrado; aun así permite sobrescribir.
>
> La prueba de Tailscale es distinta: se negoció SMB desde AWS hasta el endpoint privado de Files. No se inició sesión ni se escribió un archivo mediante ese ensayo, ; se probaron fallas individuales de routers y una conmutación de rutas AWS en aproximadamente 40 segundos, sin demostrar acceso autenticado a archivos.

**Si consultas logs:** en Application Insights suele usarse la tabla `traces`; en el workspace Log Analytics puede llamarse `AppTraces`. Abre la tabla que exista en ese recurso y ajusta el período; no afirmes que no hay eventos solo por elegir la tabla equivocada.

## 06:15–07:15 — Seguridad y monitoreo

**Mostrar:** AWS EC2 → Security Groups para ALB, ERP y RDS; Azure → NSG de Files o identidad administrada de la Function → asignaciones de roles. Después abre **CloudWatch → Dashboards → andeslog-lab-overview** y **Alarms**.

**Narración:**

> La seguridad se aplica por capas: HTTPS hasta el ALB; el balanceador habla por el puerto 8080 con el ERP; y solo el grupo de la aplicación puede conectarse a PostgreSQL por el 5432. El tráfico entre ALB y ERP es HTTP dentro de la red privada; no lo presento como cifrado extremo a extremo. Azure Files y el Blob de eventos tienen endpoints privados y reglas de red. Las credenciales del entorno se administran fuera del código y el estado Terraform también debe protegerse.
>
> CloudWatch y Azure Monitor registran métricas y alertas. Confirmé por correo una notificación SNS mediante una alarma simulada; eso comprueba la entrega, pero no demuestra que hubiese CPU alta real.

## 07:15–08:15 — Alta disponibilidad, carga y recuperación

**Mostrar:** el informe en las secciones 14 y 22, y el reporte `docs/PRUEBA_RECUPERACION_RDS_2026-11-15.md`. Si tienes capturas verificables del ensayo, muéstralas con su fecha. Las cifras se refieren al ensayo de la documentación de resiliencia del 10/11; no las presentes como resultados de otra prueba.

**Narración:**

> En un ensayo anterior se retiró una instancia de aplicación. Durante esa prueba se registraron 300 sondas sin falla y el reemplazo se observó en 335 segundos en recuperarse. Una prueba pequeña de carga ejecutó 300 solicitudes de salud sin errores, con p95 de aproximadamente 264 milisegundos. Esto es una prueba acotada de disponibilidad; no demuestra capacidad para una cantidad determinada de usuarios reales.
>
> Para respaldo, se creó un snapshot manual de RDS y se restauró en una instancia aislada. Se verificó un movimiento y su saldo; la creación por Terraform tardó 16 minutos con 47 segundos. La copia de ensayo se eliminó después. Todavía falta demostrar la recuperación completa del ERP contra esa copia y la restauración de archivos y permisos de Azure Files. Los RTO de 30 minutos y RPO de 5 minutos son objetivos, no resultados acreditados.

## 08:15–09:10 — Terraform y costos

**Mostrar:** en el explorador o editor, las carpetas `environments/lab/aws`, `environments/lab/azure` y `scripts`; no abras archivos de credenciales ni el estado.

**Narración:**

> Terraform describe las redes, cómputo, base de datos, seguridad y servicios de ambos proveedores. HCP Terraform conserva el estado y el operador ejecuta los comandos desde su equipo. Los scripts coordinan las fases, la reactivación y la baja; la aprobación de rutas Tailscale puede requerir el navegador cuando se crean routers nuevos. El ciclo completo desde un clon todavía debe demostrarse con evidencia actual.
>
> Los NAT y las máquinas pueden detenerse para ahorrar, pero preservar el balanceador, el gateway, el DNS y los datos mantiene cargos. Hay que revisar los costos reales y recordar que RDS se inicia automáticamente después de siete días detenido.

## 09:10–10:00 — Cierre y límites

**Mostrar:** diagrama multicloud y conclusiones del informe.

**Narración:**

> En conclusión, AndesLog dispone de un ERP balanceado con base administrada, almacenamiento corporativo privado, monitoreo y una integración funcional entre AWS y Azure. Probamos la sustitución de un nodo, la entrega de eventos, una negociación privada SMB, una notificación simulada y una restauración aislada de RDS.
>
> Las principales mejoras pendientes son probar la recuperación completa y el acceso a la copia de archivos, reducir los permisos académicos y la dependencia de claves compartidas, medir capacidad con operaciones de negocio y ampliar las pruebas de la ruta redundante Tailscale. Antes de la evaluación, verificaré el estado y adjuntaré las capturas correspondientes para que esta demostración, el informe y la arquitectura coincidan.

## Capturas que deben agregarse al informe

- ERP en HTTPS y una operación ficticia consultada.
- ALB, dos targets saludables y Auto Scaling Group con sus zonas.
- RDS Multi-AZ, acceso público deshabilitado y detalle del snapshot; evidencia disponible de restauración histórica o nueva prueba.
- Azure VPN Gateway, Private Endpoint aprobado, red pública deshabilitada y share abierto con un archivo ficticio.
- Function, traza y Blob del mismo evento; NSG y rol de identidad, sin claves.
- CloudWatch dashboard, alarmas y confirmación de correo; Azure Monitor / Action Group.
- Resultado de la prueba de carga y del reemplazo de instancia con fecha y alcance.
- Código y plan de Terraform sin variables sensibles, estado ni secretos.

Después de insertar las capturas y completar los campos pendientes, actualiza el índice en Word y exporta otra vez a PDF. Revisa que los valores de red y los estados coincidan con el entorno que realmente grabaste.

## Nota de coherencia para la grabación

La configuración más reciente documenta dos routers AWS y tres routers Azure; el diagrama anterior de Grand Finale y el Excel aún muestran la versión sin alta disponibilidad. No los uses en el video hasta corregirlos. El punto DNS de Traffic Manager mantiene un único destino ERP activo. La alarma por correo fue simulada. Las métricas y fallas históricas deben mostrarse con su fecha y no sustituyen una demostración actual.
