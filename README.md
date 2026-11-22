# AndesLog — Terraform multicloud

Este repositorio define la infraestructura de AndesLog en AWS y Azure. AWS aloja el ERP y PostgreSQL; Azure ofrece VPN de usuarios, Azure Files privado y la Function/Blob que reciben eventos de negocio desde el ERP. `scripts/lab.ps1` orquesta los dos workspaces HCP Terraform y el bootstrap de la aplicación.

**Pruebas:** el ERP registró un movimiento cuyo evento llegó a Azure por HTTPS/HMAC. La copia secundaria de Azure Files se probó con ocho archivos y el ASG reemplazó un nodo durante una falla controlada. El 15/11/2026 se [restauró un snapshot RDS y se verificaron datos sintéticos](docs/PRUEBA_RECUPERACION_RDS_2026-11-15.md). AWS Academy bloquea la VPN Site-to-Site administrada; la alternativa [Tailscale limitada a SMB](docs/TAILSCALE_PRUEBA.md) pasó pruebas de conmutación de routers. Son pruebas históricas, no una comprobación del despliegue presente. Tras la baja total se conservaron cuentas de datos Azure y un snapshot manual RDS; Traffic Manager fue eliminado. Los datos conservados pueden generar cargos.

## Arquitectura definida

El archivo `docs/arquitectura-terraform.svg` representa una versión anterior;
consulta la tabla y las guías enlazadas para las modificaciones más recientes.

[Detalles de componentes](docs/ARQUITECTURA_TERRAFORM.md) · [Diseño y pruebas de resiliencia](docs/RESILIENCIA.md) · [Presupuesto de referencia de producción](docs/PRESUPUESTO_PRODUCCION.md) · [Diagrama histórico de octubre](docs/ARQUITECTURA_DESPLEGADA.md)

Para la asesoría, usa la [matriz de la rúbrica final](docs/RUBRICA_FINAL.md), la [guía rápida de despliegue, demostración y baja](docs/GUIA_DEMOSTRACION.md), la [evaluación del entregable anterior](docs/EVALUACION_RUBRICA.md) y el [procedimiento de permisos y recuperación](docs/SEGURIDAD_Y_RECUPERACION.md).

El bootstrap actual separa al propietario de las migraciones del usuario PostgreSQL del ERP. **Una base antigua cuyo propietario sea `andeslog_app` no se convierte automáticamente:** el despliegue se detiene para evitar cambiar su propiedad sin una migración y copia revisadas. La ruta nueva pasó pruebas locales, pero aún no se ha probado en RDS ni en un despliegue completo de esta versión.

| Componente | Diseño y estado del último despliegue |
| --- | --- |
| ERP | ALB en dos AZ → ASG privado con mínimo 2 nodos, reemplazo por health check y escalado CPU hasta 3. Imagen privada en ECR. HTTPS con certificado ACM y DNS externo se probó en AWS para `andeslog-erp.wimiline.com`. |
| Base | PostgreSQL RDS Multi-AZ privado, cifrado, backups automáticos y contraseña maestra administrada por RDS. Se activó la copia regional de backups a `us-west-2`, con siete días de retención y una alarma sobre la antigüedad del punto recuperable. El RPO de cinco minutos no está demostrado. |
| ERP→Azure | Outbox transaccional en PostgreSQL → dos workers del ASG → Function HTTPS/HMAC → Blob ZRS mediante identidad administrada y Private Endpoint. Probado en nube. |
| Intercloud | AWS Academy deniega `ec2:CreateCustomerGateway`. Tailscale proporciona una ruta limitada a SMB con dos routers AWS y tres Azure; se probaron caídas individuales desde los routers: [alcance y limitaciones](docs/TAILSCALE_PRUEBA.md). |
| VPN de usuarios | Azure VPN Client para Windows, OpenVPN P2S y autenticación Microsoft Entra, sobre un gateway `VpnGw1AZ` activo-activo. |
| Archivos | Share primario Azure Files en Chile Central y copia SMB independiente en Mexico Central; ambas cuentas ZRS, acceso público deshabilitado y Private Endpoints. Una Function Timer programa la copia por rutas privadas, OAuth con propósito `backup` e identidad administrada dedicada; la réplica es unidireccional y conserva elementos exclusivos del destino. Se probaron ocho archivos en Azure, sin demostrar recuperación regional ni RPO. |
| Egreso privado | NAT Gateway por AZ para que el ASG pueda descargar imágenes y reemplazar nodos. Tiene costo horario mientras está activo. |
| Storage y serverless | Blob de eventos privado ZRS y Function de integración; auditoría de backups/Event Grid opcional. La baja elimina Functions y conserva las cuentas de datos y sus contenidos. |
| Operación | Dashboard y alarmas CloudWatch y Azure Monitor; se eliminan con la baja y una nueva suscripción SNS requiere confirmación por correo. |

En el despliegue probado el navegador usa HTTPS hasta el ALB; el tramo ALB → ERP usa HTTP dentro de la VPC. La opción CloudFront es independiente y está bloqueada en esta cuenta. Multi-AZ cubre determinadas fallas de instancia/zona. La copia Azure Files se programa cada minuto; la antigüedad de un marcador es una señal operativa, no una prueba del RPO ni de consistencia. La promoción regional de Files sigue siendo manual. La copia regional de RDS requiere restauración; no hay un ERP secundario operativo ni conmutación regional completa probada.

## Requisitos en Windows

Instala Terraform CLI **1.11 o posterior**, AWS CLI v2, Azure CLI, Docker Desktop y OpenSSH. Inicia Docker Desktop antes del despliegue. Verifica:

```powershell
terraform version
aws --version
az version
docker info
ssh -V
```

Clona el ERP como proyecto hermano de este repositorio, por ejemplo `AndesLogProject\AndesLog-Terraform` y `AndesLogProject\ERP-APP`. Para las nuevas cuentas se usan workspaces HCP separados: `andeslog-lab-aws-740512966122`, `andeslog-lab-azure-fdd833d2` y `andeslog-edge-azure-fdd833d2`. Si se habilita recuperación RDS, usa también `andeslog-recovery-aws-740512966122`. Crea los workspaces en la organización `AndesLog`, con ejecución **Local** y estado remoto, antes de ejecutar Terraform; no reutilices los workspaces con el estado de las cuentas anteriores.

El script identifica la imagen ejecutable `linux/amd64` por su manifest para evitar una rotación cuando solo cambia la atestación de compilación. La inspección por plataforma requiere [API Docker 1.49 o posterior](https://docs.docker.com/reference/cli/docker/image/inspect/); en versiones anteriores se usa el identificador general y podría ocurrir una rotación adicional. La procedencia de la imagen sigue adjunta cuando Docker la genera; esta etiqueta no sustituye la verificación de firmas o de la cadena de suministro.

## Inicio y baja con un comando

### Reactivar la pausa conservadora

Este procedimiento solo aplica si previamente se ejecutó la **pausa conservadora** y sus recursos siguen existiendo. Tras la última baja total, utiliza el procedimiento de despliegue nuevo de la sección siguiente; `reanudar-conservado.ps1` no reconstruye recursos eliminados.

La pausa conservadora mantiene el ALB y su DNS, el certificado ACM, el gateway
de usuarios, los routers Tailscale con sus discos y los datos de RDS y Azure
Files. El ASG queda en cero, se retiran los NAT y se detienen RDS y la Function.
El ERP y la sincronización de archivos no funcionan durante la pausa. Los
recursos conservados siguen generando cargos. **RDS se reinicia automáticamente
tras siete días detenido**; sus discos y backups también se facturan mientras
está detenido.

Para solicitar la pausa selectiva con las sesiones AWS, Azure y HCP vigentes:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\pausar-conservado.ps1 -NotificationEmail "correo@example.com"
```

El script comprueba que el plan solo reduzca la flota y retire los NAT. La
desasignación del router Azure puede quedar pendiente si hay otra operación en
curso; confirma su estado en el portal.

Para reactivar esta pausa con las sesiones AWS, Azure y HCP vigentes:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\reanudar-conservado.ps1 -NotificationEmail "correo@example.com"
```

Si el archivo de configuración local falta, ambos comandos recuperan del estado
HCP los valores no secretos del laboratorio y crean el archivo local ignorado
por Git. Usa la misma organización, workspaces, cuenta AWS y suscripción Azure;
las credenciales se obtienen mediante los inicios de sesión de cada equipo y no
se recuperan del estado. Indica el mismo correo de alertas con
`-NotificationEmail`. Se comprobó la recuperación de esa configuración desde HCP;
un ciclo completo desde un clon limpio todavía requiere una prueba de extremo a
extremo. Los cambios de este repositorio deben estar publicados antes de usarlos
en otro equipo.

El script comprueba primero que el plan solo recree NAT, rutas y capacidad del
ERP; inicia RDS, la Function y los routers y verifica los destinos y readiness
HTTPS. No sustituye la resolución de un router Azure bloqueado ni aprueba una
identidad Tailscale que aún no fue autorizada. El primer ciclo completo de pausa
y reactivación con la configuración HA sigue pendiente de verificación. Al
recrear el ALB, el script de DNS persistente actualiza el destino de Traffic
Manager; el CNAME del propietario no necesita cambiar mientras se conserve ese
perfil. Consulta [DNS persistente](docs/DNS_PERSISTENTE.md).

La reactivación conserva el CIDR autorizado en el ALB. Si la IP pública de la
red cambia, hay que actualizar esa autorización antes de acceder al ERP; la
portabilidad del estado no elimina esa restricción de seguridad.

Para un despliegue nuevo con HTTPS, prepara primero el dominio y la zona DNS
descritos abajo. Tras instalar los requisitos, clonar ambos repositorios como
hermanos y activar las sesiones AWS Academy, Azure y HCP, ejecuta:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\iniciar.ps1
```

El primer uso solicita el correo de las alarmas y lo guarda en
`.lab-runtime/operator-settings.json`, fuera de Git. Para cambiarlo usa
`powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\iniciar.ps1 -NotificationEmail "correo@example.com"`. El script
reutiliza una sesión AWS válida o intenta el perfil `andeslog-academy`, y valida
la cuenta y suscripción antes de aplicar. Los comandos usan `us-east-1` para
AWS, la región definida para este laboratorio. Docker Desktop debe estar iniciado.
Al retomar infraestructura ya desplegada desde otro clon, indica el mismo correo
de alertas para no sustituir accidentalmente sus suscripciones.
Con una zona Route 53, el comando solicita el nombre DNS y el ID de la zona.
Para DNS administrado por otra persona, usa en el primer despliegue:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\iniciar.ps1 -ExternalDns -ErpDnsName "andeslog-erp.wimiline.com"
```

Para recuperar las cuentas de datos conservadas y el snapshot manual de la última baja conocida, la primera ejecución de este entorno sería:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\iniciar.ps1 -ExternalDns -ErpDnsName "andeslog-erp.wimiline.com" -AdoptRetainedAzureData -RdsSnapshot "andeslog-lab-manual-baja-20261116"
```

**Este ciclo todavía no se ha probado en las nubes.** Antes de ejecutarlo, comprueba que el snapshot sigue disponible, cifrado y en la cuenta/región correctas y que siguen existiendo las cuatro cuentas Azure y los contenedores conservados. `-AdoptRetainedAzureData` importa los recursos que correspondan a las funciones habilitadas; si falta alguno, la importación se detiene. No uses ese indicador en una instalación completamente nueva. Si también conservaste los recursos de datos experimentales de auditoría, checkpoint o archivo regional y esas funciones están habilitadas, añade `-AdoptRetainedOptionalAzureData`.

La selección del snapshot se usa solo al **crear** RDS. El script impide cambiarla sobre una base existente porque eso podría provocar su reemplazo. La recuperación de contraseñas, migraciones, integridad de datos y acceso del ERP a una base restaurada sigue requiriendo una prueba real. Al reconstruir en otro equipo, facilita el identificador de snapshot y conserva de forma segura el secreto del ERP; no subas secretos a Git.

La elección se guarda en `.lab-runtime/erp-https-settings.json`, fuera de Git;
en otro clon se especifica nuevamente. Con DNS externo el propietario debe
mantener el CNAME de validación ACM y el CNAME del ERP hacia Traffic Manager.
Si el perfil Traffic Manager ya no existe, el script obtiene su nombre del CNAME público y comprueba que esté libre; lo crea y apunta al ALB al final. Si el nombre fue tomado, falla de forma segura y el propietario debe cambiar el CNAME. El comando incluye ACM HTTPS,
la VPN remota de Azure, el ERP, la integración HTTPS/HMAC y
el camino experimental Tailscale SMB. Si se crean routers Tailscale nuevos, el
script muestra enlaces de autorización, solicita aprobar sus rutas y asignar
`tag:andeslog-aws-router` a los dos routers AWS en el navegador. El endpoint Files solicita `10.20.11.4`; los routers AWS solicitan `10.10.11.250` y `10.10.12.250`, y los Azure usan `10.20.30.4` a `.6`. Tras registrar los cinco routers se guarda un inventario de sus IPv4 Tailscale `100.x` en `.lab-runtime/tailscale-addresses.json`. En futuras recreaciones, el script exige que coincidan antes de activar la ruta HA: si difieren, un administrador debe intentar ajustarlas en Tailscale. No se garantiza que una dirección liberada siga disponible. Copia el inventario al otro equipo si quieres conservar las mismas IP; no contiene claves, pero sí información de red. El perfil P2S
que se descarga debe importarse en Azure VPN Client si cambia el gateway.

Para dar de baja los recursos temporales:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\detener.ps1
```

Para incluir el perfil DNS en la baja añade `-IncluirDNS` al mismo comando. El script pide escribir `ELIMINAR`, detiene la aplicación y consulta la política de snapshot que ya quedó aplicada en el estado RDS. Si el estado exige snapshot final, AWS lo crea al eliminar la base; si un estado anterior lo omite, el script crea y verifica antes una copia manual. Después comprueba la copia y continúa con la baja de Azure. Conserva Azure Files principal y réplica, los Blob de datos, su grupo de recursos y los snapshots RDS; **siguen pudiendo generar cargos**. El identificador de la copia verificada queda en `.lab-runtime/last-rds-final-snapshot.json` y se usa en la siguiente creación desde el mismo equipo. Un clon distinto requiere `-RdsSnapshot`.

Si la baja se interrumpe después de eliminar RDS, vuelve a ejecutar `detener.ps1`: el registro local `.lab-runtime/pending-rds-final-snapshot.json` permite verificar la misma copia aunque ya no existan los outputs de la base. Mientras esa verificación esté pendiente, el despliegue se detiene. No borres ese registro para eludir la comprobación. Si cambias de equipo durante una baja interrumpida, conserva también ese archivo; no contiene credenciales.

El antiguo `lab.ps1 -Action Recreate` se detiene antes de acceder a la nube: no importaba los datos conservados tras la baja. Usa los dos comandos documentados, `detener.ps1` y después `iniciar.ps1 -AdoptRetainedAzureData`, manteniendo las opciones de DNS y recuperación que correspondan al entorno.

Tailscale no se limpia automáticamente: después de la baja, elimina desde **Machines** únicamente los cinco routers desconectados. Si se usa `-IncluirDNS`, el CNAME externo queda apuntando a un nombre liberado: pide al propietario que lo desactive o supervise hasta que se recree. La disponibilidad del nombre no está garantizada. El archivo de correo y el secreto ERP local se conservan.

Las fases nuevas se probaron localmente, incluida una baja simulada, y el
registro Tailscale se probó con los routers activos. Aún **no** se ha probado un
ciclo completo real de baja y recreación con estos dos comandos. Si una fase
falla, corrige la causa y ejecuta de nuevo el mismo comando; los recursos ya
creados permanecen para reanudar y pueden seguir consumiendo créditos.
Tailscale sigue siendo una ruta SMB limitada; no ofrece recuperación completa
de región ni sustituye la VPN remota para usuarios.
Más detalles en [la guía Tailscale](docs/TAILSCALE_PRUEBA.md).

### HTTPS del ERP con dominio propio y ACM

**DNS externo:** se comprobó el 15/11/2026 `andeslog-erp.wimiline.com`, con
certificado ACM emitido, redirección HTTP, login, CSRF y cookies seguras. El
propietario del DNS administra el CNAME de la aplicación y el CNAME de
validación ACM; debe mantener este último para la renovación automática. El
certificado se gestiona en el estado AWS y se vuelve a solicitar al recrear el
laboratorio. El CNAME de la aplicación apunta al perfil Traffic Manager
persistente; `sincronizar-dns.ps1` actualiza su destino cuando cambia el ALB.

La alternativa siguiente aplica a una zona Route 53 delegada. La migración de
un ERP activo requiere un procedimiento específico; no uses `Recreate` ni
`detener.ps1` para evitar esa protección, pues ambos eliminan la base de datos.

Para preparar un despliegue nuevo:

1. Registra un dominio disponible y selecciona un nombre para el ERP, por
   ejemplo `erp.ejemplo.com`.
2. En AWS Route 53 crea una **zona alojada pública** para el dominio. En el
   registrador, delega el dominio a los cuatro servidores NS de esa zona y espera
   a que la delegación sea visible públicamente. Si el dominio ya se utiliza,
   revisa y migra sus registros existentes antes de cambiar los NS.
3. Anota el nombre completo del ERP y el ID de la zona, por ejemplo `Z123ABC`.
   La zona es externa a este Terraform: **se conserva al destruir el laboratorio**
   para mantener la delegación. AWS publica un cargo base de USD 0,50 por mes
   para cada una de las primeras 25 zonas, sin prorrateo mensual, más consultas
   DNS facturables. Si la eliminas, tendrás que configurar de nuevo la delegación.
4. Ejecuta `iniciar.ps1`. El script comprueba la zona y sus NS; Terraform crea
   el certificado ACM con validación DNS, un alias al ALB y el listener HTTPS.
   Al recrear el ALB, Terraform actualizará ese alias en la misma zona. Las
   credenciales cloud, permisos de ACM/Route 53 y la aprobación de Tailscale
   siguen siendo necesarios; la validación del certificado puede tardar.

El navegador se conecta por HTTPS al ALB y HTTP se redirige a HTTPS. El tráfico
entre el ALB y las EC2 sigue usando HTTP dentro de la VPC: no es TLS extremo a
extremo. El ERP usa `APP_ENV=production`, cookies de sesión `Secure` y confía
en el protocolo indicado por su ALB. Tras la primera implementación real se
deben comprobar certificado, dominio, login, CSRF, sesión, formularios y salud.
El certificado público ACM usado por ALB no tiene cargo propio; el ALB, la zona
Route 53 y otros recursos sí pueden facturar. Ver [ACM](https://aws.amazon.com/certificate-manager/pricing/)
y [precios de Route 53](https://aws.amazon.com/route53/pricing/).

La configuración opcional de CloudFront permanece en Terraform, pero el comando
de inicio ya no la activa. La cuenta AWS Academy usada para el ensayo denegó
sus permisos; el código CloudFront tampoco se ha probado en nube.

## Sesiones y credenciales temporales

No guardes credenciales cloud en Git, `terraform.tfvars`, overlays o scripts. Las sesiones caducan; actualízalas desde sus portales oficiales antes de cada ventana de trabajo.

### HCP Terraform

```powershell
$env:TF_CLOUD_ORGANIZATION = "AndesLog"
terraform login
# Correo por entorno; debe coincidir con la suscripción SNS que quieres conservar.
$env:TF_VAR_notification_email = "tu-correo@example.com"
```

Los workspaces de laboratorio, DNS persistente y recuperación deben estar configurados con ejecución **Local** para que Terraform use las sesiones CLI locales. HCP guarda el estado remoto.
No guardes ese valor en Git. La misma variable se usa en ambos roots: si la omites, Terraform puede proponer eliminar las notificaciones de AWS (SNS) y Azure (Action Group y alertas). Confirma el mensaje de AWS SNS para que sus alertas lleguen a la bandeja de entrada.

### AWS

Configura localmente AWS CLI para la cuenta `740512966122` con el método de acceso que hayas habilitado en esa cuenta. No guardes claves en Terraform ni en Git. Lista tus perfiles y selecciona el que corresponda:

```powershell
aws configure list-profiles
$env:AWS_PROFILE = "<NOMBRE_DEL_PERFIL>"
aws sts get-caller-identity
```

`get-caller-identity` debe devolver `740512966122`. `scripts/lab.ps1` también busca automáticamente un perfil coincidente si no defines `AWS_PROFILE`.

### Azure

```powershell
az login
az account set --subscription "fdd833d2-a0d8-4af0-a8d6-efa6d6ce5912"
az account show --query "{subscription:id, tenant:tenantId, user:user.name}" -o table
```

El script valida la suscripción configurada antes de ejecutar Terraform. No pegues contraseñas o códigos MFA en el repositorio ni en el chat.

### Clave SSH de bootstrap

El script crea una EC2 temporal durante la inicialización de PostgreSQL y usa SSH restringido a tu IPv4 pública `/32`. Si no tienes clave, crea una con:

```powershell
ssh-keygen -t ed25519 -f "$env:USERPROFILE\.ssh\id_ed25519"
```

La clave privada permanece local; el script pasa solo la pública. La EC2 de bootstrap se elimina al final del Deploy.

## Opciones avanzadas de despliegue

Los siguientes comandos exponen opciones avanzadas. Para el flujo habitual usa
`iniciar.ps1`; no ejecutes un `Deploy` genérico sobre la prueba Tailscale sin
sus opciones, pues el guardián detendrá la operación para proteger el estado.
Desde la raíz de este repositorio:

```powershell
.\scripts\lab.ps1 -Action Status
.\scripts\lab.ps1 -Action Deploy
```

Para incluir VPN de usuarios Windows y conectar Azure Files:

```powershell
.\scripts\lab.ps1 -Action Deploy -EnableRemoteAccess
```

Para añadir auditoría de respaldos al desplegar:

```powershell
.\scripts\lab.ps1 -Action Deploy -EnableBackupAudit
```

La integración ERP→Azure queda habilitada por defecto. El script prepara la imagen ERP local, publica el paquete Function, crea la base Multi-AZ, migra PostgreSQL, prueba un evento real hasta Blob y rota los nodos web. Las credenciales HMAC y de base de datos se conservan en Secrets Manager/variables locales, no se imprimen. La configuración objetivo actual usa AWS `740512966122` y Azure `fdd833d2-a0d8-4af0-a8d6-efa6d6ce5912`; configura las sesiones CLI para esas cuentas antes de continuar.

**Limitación histórica de la cuenta AWS Academy anterior (`406197219647`):** una política de esa organización denegaba explícitamente `ec2:CreateCustomerGateway`, recurso obligatorio para Site-to-Site VPN administrada por AWS. Esa observación no determina los permisos de la nueva cuenta `740512966122`. El comando de despliegue conserva `-SkipIntercloudVpn` y usa los routers Tailscale; verifica los permisos en la cuenta nueva antes de habilitar la VPN IPsec administrada. Para desplegar AWS Multi-AZ y Azure P2S/Files con el flujo intercloud actual, usa:

```powershell
.\scripts\lab.ps1 -Action Deploy -EnableRemoteAccess -SkipIntercloudVpn -DisableInstanceRefresh
```

Ese comando avanzado, sin `-EnableTailscale`, no crea la ruta privada de prueba. La VPN administrada Site-to-Site requiere que la cuenta permita `CreateCustomerGateway`. El flujo ERP → Azure mediante HTTPS/HMAC sigue siendo independiente. `-DisableInstanceRefresh` también es necesario en esta cuenta: su SCP deniega `autoscaling:StartInstanceRefresh`. El reemplazo automático de nodos por salud del ASG se conserva; el script contempla una rotación gradual alternativa para los cambios de imagen.

Solo sin CloudFront, `-ErpExposure operator` restringe el ALB a la IP pública del equipo. La IP se detecta al iniciar `Deploy`; si cambia, vuelve a ejecutar con esa opción desde la nueva red. `preserve` conserva el CIDR y `-ErpExposure public` vuelve a abrirlo. La restricción no cifra HTTP. Con CloudFront, el ALB admite la lista de CloudFront en vez de la IP del usuario; el script bloquea una restricción `operator` incompatible.

Las subredes de Private Endpoints de Azure Files y Blob incorporan NSG: SMB se permite desde los pools P2S y, cuando se habilita S2S, desde la VPC AWS; HTTPS desde la subred de la Function permite la sincronización y el archivo de eventos. Se deniegan las demás conexiones entrantes a esos endpoints. Estos controles se probaron con proveedores simulados; después del primer despliegue de esta versión verifica VPN/SMB, sincronización FileREST y recepción de eventos antes de usarlos. Azure cambia la política de red de los endpoints; revisa el plan si ya existen recursos. El script serializa las operaciones Azure para reducir errores por VNet `Updating`, lo que puede aumentar el tiempo de despliegue y no impide conflictos causados por otras operaciones concurrentes.

La identidad de la Function que archiva eventos usa por defecto en un entorno nuevo un rol personalizado con lectura, creación y escritura de blobs, sin la acción de borrado, limitado al contenedor de eventos. Exige permisos Azure para crear roles personalizados y asignarlos. En un estado existente, `Deploy` conserva la elección anterior; usa `-ErpBlobRole restricted` para cambiarla explícitamente o `-ErpBlobRole builtin` para optar por `Storage Blob Data Contributor`, que es más amplio. Una asignación puede tardar en propagarse. El 15/11/2026 se aplicó y probó el rol restringido en Azure con un evento sintético, reintento y conflicto; consulta `docs/VERIFICACION_SEGURIDAD_MONITOREO_2026-11-15.md`. El rol todavía permite sobrescribir blobs y otros roles heredados podrían conceder permisos adicionales. No modifica la identidad de sincronización de Azure Files.

El script es el flujo recomendado para el despliegue completo: los túneles IPsec necesitan coordinar ambos roots y sus PSK sensibles. Si una fase falla, se detiene y deja lo creado para diagnóstico. Revisa `Status`, permisos, cuota y gasto antes de reintentar.

### Monitoreo y prueba de carga controlada

Con el ERP desplegado, la prueba existente realiza hasta 300 solicitudes GET secuenciales a `/api/health/ready`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\load-test.ps1
```

Es una caracterización pequeña de solo lectura: hasta 300 GET de readiness en rampas de concurrencia 1/2/5/10, máximo configurable 10. No representa usuarios concurrentes de negocio ni una prueba de capacidad. Para sustentar QoS registra p50/p95/p99, errores HTTP, CPU, destinos saludables, capacidad ASG, conexiones/CPU RDS y estado de todos los túneles.

## Acceso de usuarios a VPN y Azure Files

Con `-EnableRemoteAccess`, el script genera y descarga el perfil vigente de Azure VPN Client en `.lab-runtime\vpn\andeslog-azure-vpn-client.zip`. La copia de Files se crea en Mexico Central por defecto; el valor puede cambiarse con `-AzureFilesDrLocation` si Azure for Students lo permite.

Extrae el ZIP e importa `AzureVPN\azurevpnconfig.xml` en **Azure VPN Client**; OpenVPN Connect no admite este perfil con Microsoft Entra ID. Autentica con una identidad Entra del tenant institucional. Después de cambios de peering, vuelve a importar el perfil recién descargado para recibir la ruta a Mexico Central. El mecanismo reemplaza los usuarios locales `vpn_*`; `scripts/remote-user.ps1` solo informa que ese método fue retirado. Las altas/bajas de identidad corresponden al administrador del tenant.

Azure Files usa otra credencial independiente. Obtén el nombre del storage account desde Azure Portal o con `terraform output -raw files_storage_account_name` en el root Azure. La clave SMB se consulta en **Storage account → Security + networking → Access keys**; no la pegues en comandos, archivos de Git o mensajes.

Después de conectar la VPN en Windows, verifica:

```powershell
$account = "<NOMBRE_STORAGE_ACCOUNT>"
Resolve-DnsName "$account.file.core.windows.net"
Test-NetConnection "$account.file.core.windows.net" -Port 445
net use Z: "\\$account.file.core.windows.net\andeslog" /user:"Azure\$account" * /persistent:yes
```

`net use` solicitará la clave de Azure Files; es distinta a la identidad Entra usada para conectarse a la VPN. El share actual usa Shared Key SMB; no compartas la key entre usuarios finales cuando exista una opción de identidad individual.

### Réplica regional de Azure Files

La ruta prevista no depende de que una persona conecte su VPN. El código local configura `AzureFilesDisasterRecoverySync` con `azure-storage-file-share` mediante FileREST cada minuto. El SDK envía el propósito OAuth `backup` y la Function usa una identidad administrada dedicada con acceso privilegiado de lectura al share primario y de contribución al secundario. La sincronización conserva los archivos exclusivos del destino y omite archivos verificados cuya huella de origen no cambió. En el último despliegue, ya eliminado, la primera ejecución copió 8 archivos (7,340,789 bytes); la segunda omitió los 8.

El código local posterior prepara la copia de ACL de archivos y carpetas, usa un archivo temporal antes de reemplazar cada archivo y verifica contenido y permisos en destino antes de omitirlo. Esto relee archivos completos en cada ciclo y aumenta las operaciones, la duración y el tráfico. **Aún no se ha probado en Azure** ni hay una instantánea consistente del share; los permisos, atributos, restauración y concurrencia deben validarse en nube. Se observó el ciclo de 15 minutos de la versión anterior; falta probar el montaje SMB del share secundario. Ese intervalo no satisface la meta acordada de RPO de cinco minutos.

La versión local más reciente detiene el recorrido si un archivo secundario existente no tiene metadatos de copia verificables o si su contenido, ACL o ETag cambió; no lo sobrescribe en esos casos. Las copias hechas por versiones anteriores no tienen necesariamente esos metadatos y necesitan reconciliación manual antes de continuar. La verificación reduce el riesgo de sobreescritura, pero no implementa un bloqueo de escritores: una modificación puede ocurrir entre la última comprobación y el reemplazo, y las ACL de directorios todavía pueden actualizarse. **No usar el share secundario para escritura durante la sincronización ni afirmar que el failover de Files es seguro hasta implementar y probar el aislamiento de escritores.**

Revisa `Function App → Functions → AzureFilesDisasterRecoverySync → Monitor` y Application Insights → Logs. Consulta las ejecuciones exitosas/error así:

```kusto
AppTraces
| where Message startswith "FILES_DR_SYNC_"
| project TimeGenerated, Message
| order by TimeGenerated desc
```

El código local configura la alerta `AndesLog Azure Files DR sync stale` para buscar cada minuto si no hubo una ejecución exitosa durante cinco minutos. La ingesta de logs puede retrasar el aviso o provocar falsos positivos; el marcador no demuestra consistencia ni RPO. La configuración todavía no se ha probado en nube. En el despliegue anterior, la alerta usaba 45 minutos y Application Insights registró ejecuciones a las 00:30, 00:45 y 01:00 UTC el 10 de noviembre; estas observaciones no garantizan el RPO de cinco minutos.

Si solo cambias el código de la Function y ya aplicaste Terraform, publícalo sin volver a desplegar AWS con:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\publish-azure-functions.ps1
```

El script confirma la suscripción activa y espera a que aparezcan los dos triggers. Para ejecutar de inmediato una sincronización, agrega `-RunSyncNow`; obtiene la clave administrativa en memoria solo para la solicitud HTTPS y no la muestra ni la guarda. `scripts/lab.ps1 -Action Deploy` también publica el paquete como parte del despliegue integral.

Para solicitar una sincronización inmediata desde el cliente, sin conectarte a la VPN ni instalar AzCopy, ejecuta desde la raíz del repositorio:

```powershell
powershell -NoProfile -File scripts/azure-files-dr.ps1 -Action Sync -Execute
```

Este comando invoca la misma Function Timer por HTTPS; no ejecuta otra transferencia en paralelo desde el equipo. La respuesta `202` indica que se aceptó la solicitud, no que terminó la copia. Confirma el marcador `FILES_DR_SYNC_SUCCESS` en Application Insights antes de usar la copia.

El gateway P2S de Mexico Central se crea solo para contingencias porque cobra por hora, junto con DNS Private Resolver e IP públicas. Para activarlo y generar un perfil separado:

```powershell
powershell -NoProfile -File scripts/azure-files-dr.ps1 -Action Activate -Execute
```

Al terminar, elimina el gateway y resolver regionales y conserva la copia de Files con:

```powershell
powershell -NoProfile -File scripts/azure-files-dr.ps1 -Action Deactivate -Execute
```

Antes de aplicar, el script genera un plan guardado y rechaza cambios fuera del gateway, sus IP, subredes y DNS regionales, y los ajustes esperados de la VNet y el peering. Si se bloquea antes de aplicar, restaura el overlay local; si falla durante el apply, puede haber cambios parciales y se conserva el overlay para investigarlos. Esta protección solo se probó con planes y comandos simulados, no con un plan real de Azure; puede detenerse ante valores desconocidos o diferencias de proveedor. No impide que Terraform ejecutado directamente cambie otros recursos ni sustituye la revisión del plan.

El plan temporal puede contener secretos aunque la salida los oculte: se crea en la carpeta temporal del usuario y se elimina al terminar, pero una interrupción abrupta podría dejarlo allí. Protege esa carpeta y elimina cualquier `andeslog-files-dr-*.tfplan` residual. Consulta [planes guardados y datos sensibles](https://developer.hashicorp.com/terraform/cli/commands/plan). La activación es manual; no promueve automáticamente el storage ni cambia la VPN principal. El failover regional de la aplicación y PostgreSQL no está incluido.
## Costos y resiliencia

RDS Multi-AZ, el ALB, los NAT por zona, Azure VPN Gateway zonal, DNS Private Resolver, Private Endpoints y la capacidad duplicada de Files generan cargos. El gateway secundario solo existe al activar el failover; desactívalo después. Despliega solo durante la ventana de práctica y confirma cuotas/costos por región antes de ejecutar. Las rutas usan `10.10.0.0/16` en AWS, `10.20.0.0/16` en Azure primario y `10.22.0.0/16` en la VNet DR.

`CleanupNat` elimina ambos NAT **solo cuando el ASG está vacío**. Mientras estén ausentes, los nodos privados no podrán descargar la imagen y autorreemplazarse:

```powershell
.\scripts\lab.ps1 -Action CleanupNat
```

`Destroy` elimina los recursos temporales y la instancia RDS; conserva los datos indicados y estos pueden seguir facturándose:

```powershell
.\scripts\lab.ps1 -Action PreviewDestroy
.\scripts\lab.ps1 -Action Destroy -ConfirmDataLoss
```

El script retira del estado las cuentas y contenedores de datos de Azure y su Resource Group antes de destruir. Las cuentas, carpetas, blobs y snapshots permanecen en la nube. El plan `PreviewDestroy` puede quedar bloqueado por `prevent_destroy`: esta protección es deliberada y el comando no simula la retirada posterior del estado. Para reincorporar los datos usa las opciones de `iniciar.ps1` descritas arriba.

### Snapshot manual opcional antes de la baja

Si necesitas conservar una copia RDS después de `Destroy`, con la base activa y credenciales AWS vigentes ejecuta:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\backup-rds.ps1 -Action Create -Execute
```

El script valida cuenta, región, origen PostgreSQL cifrado y espera el estado `available`; anota el identificador y ARN que muestra. El snapshot **se conserva fuera de Terraform y sigue facturándose hasta que lo elimines explícitamente**. Si falla o se interrumpe, busca el identificador mostrado en RDS → Snapshots antes de volver a intentarlo para evitar duplicados. La baja guiada asegura una copia final o manual, según la política que ya esté en el estado. Las copias adicionales pueden generar cargos.

Después de destruir, consulta la copia con su identificador, base de origen y región:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\backup-rds.ps1 -Action Status -SnapshotId '<IDENTIFICADOR>' -DbIdentifier 'andeslog-lab-postgres' -Region 'us-east-1'
```

La configuración de [restauración aislada](environments/recovery/aws-restore/README.md) crea otra base privada sin conectar el ERP. El root principal ahora también permite seleccionar un snapshot para crear su RDS; esta ruta nueva solo se probó con proveedores simulados y necesita verificación cloud de credenciales y datos. La prueba histórica aislada está documentada aparte. Antes de borrar el snapshot, conserva su ARN, verifica la recuperación y revisa el costo. Para eliminar una copia manual, selecciónala en AWS RDS → Snapshots → Manual → Actions → Delete snapshot; esto es irreversible.

## Variables y secretos locales

- Cada root usa `terraform.tfvars.example`; los archivos locales `terraform.tfvars` no se versionan.
- `scripts/lab.ps1` guarda valores dinámicos no sensibles en `99-runtime.auto.tfvars.json`, excluido de Git.
- La configuración sensible de los cuatro túneles se obtiene del estado AWS y se entrega al root Azure durante el proceso; no la muestres con `terraform output` en una grabación o pantalla compartida.
- `andeslog.runtime.secret` guarda las credenciales iniciales ERP localmente y está excluido de Git. Se conserva al destruir la infraestructura.
- Los archivos generados para la VPN quedan en `.lab-runtime/`, también excluido de Git.
- Conserva `.terraform.lock.hcl` versionado en ambos roots; no subas `.terraform`, estados, planes, secretos o llaves privadas.

## Validación local de Terraform

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-local.ps1
```

El script crea una copia temporal, desactiva allí los backends HCP, retira credenciales de su proceso y ejecuta `validate` y pruebas Terraform de **plan** con proveedores simulados, además de pruebas PowerShell con servicios simulados. Reutiliza los proveedores locales si están disponibles; en un clon nuevo `terraform init` puede descargarlos del registro oficial. No crea recursos cloud ni comprueba permisos, cuotas, costos, importaciones reales, autenticación Tailscale o recuperación de datos en RDS. En la nube, la réplica de Files copió históricamente ocho archivos y el usuario montó el share; hay que repetir las pruebas contra la versión que se vuelva a desplegar.

Revisión local del **17/11/2026**: validación de los cuatro roots y **108 casos Terraform aprobados** (AWS 57, Azure 28, DNS 5 y restauración 18), además de **11 scripts de pruebas PowerShell**. Se ejecutaron también **72 pruebas del ERP**, incluidas sesiones entre nodos y restauración PostgreSQL local, y **66 pruebas de las Functions**. Se corrigieron dependencias de RBAC de Azure Files, permisos SSM del perfil web propio, reanudación de la baja con snapshot pendiente y consulta de snapshots finales. El ERP rechaza cantidades fuera de rango y redirecciones inseguras, e impide almacenar respuestas dinámicas en la caché HTTP. Estos cambios necesitan reconstruir la imagen en el siguiente despliegue; `iniciar.ps1` utiliza el ERP del repositorio hermano. Esta revisión no desplegó recursos.

## Referencias oficiales

- [AWS Auto Scaling en varias zonas](https://docs.aws.amazon.com/autoscaling/ec2/userguide/as-add-az-console.html) · [Instance Refresh](https://docs.aws.amazon.com/autoscaling/ec2/userguide/instance-refresh-overview.html)
- [Amazon RDS Multi-AZ](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/Concepts.MultiAZSingleStandby.html) · [AWS Site-to-Site VPN, túneles](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPNTunnels.html)
- [Microsoft: Azure y AWS con VPN BGP activa-activa](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-howto-aws-bgp) · [AWS: rutas dinámicas y BGP](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-static-dynamic.html)
- [Azure VPN Gateway HA](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-highlyavailable) · [P2S con Entra](https://learn.microsoft.com/en-us/azure/vpn-gateway/point-to-site-entra-gateway)
- [Azure VPN Client DNS y rutas](https://learn.microsoft.com/en-us/azure/vpn-gateway/azure-vpn-client-optional-configurations) · [Azure Files networking](https://learn.microsoft.com/en-us/azure/storage/files/storage-files-networking-overview)
- [Importaciones Terraform](https://developer.hashicorp.com/terraform/language/import/single-resource) · [IP estática de Private Endpoint](https://learn.microsoft.com/en-us/azure/private-link/manage-private-endpoint) · [Direcciones Tailscale](https://tailscale.com/docs/concepts/ip-and-dns-addresses) · [Snapshot final RDS](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/USER_DeleteInstance.html)
