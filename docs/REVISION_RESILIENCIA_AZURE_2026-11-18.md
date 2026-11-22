# Revisión Azure: disponibilidad y estado observado

Lectura inicial realizada el **18/11/2026, aproximadamente 21:27, hora de Perú**, antes del nuevo despliegue, mediante revisión de código y consultas Azure de solo lectura. La actualización posterior registra verificaciones durante el despliegue y preparación autorizada de la inscripción Tailscale; no se consultaron claves. Los resultados siguientes distinguen lo existente de lo que Terraform prepara.

## Recursos realmente observados

Suscripción: **Azure for Students**, `75b45f81-0930-4278-8fd9-896cec6eebe1`, estado `Enabled`. En `andeslog-lab-rg` se encontraron únicamente estas cuatro cuentas de almacenamiento:

| Recurso | Región | Redundancia | Estado | Red pública |
|---|---|---|---|---|
| `andeslogfs13fdbba3679` — Azure Files principal | Chile Central | Standard_ZRS | Succeeded | Disabled |
| `andesldr730ec83ce31552d0` — Azure Files réplica | Mexico Central | Standard_ZRS | Succeeded | Disabled |
| `andesloge13fdbba3679` — archivo Blob de eventos ERP | West US 2 | Standard_ZRS | Succeeded | Disabled |
| `andeslog13fdbba367907` — Blob de respaldos | Chile Central | Standard_ZRS | Succeeded | Enabled |

Ambas cuentas Files conservan la carpeta compartida `andeslog`, protocolo SMB, cuota de **10 GiB**, nivel `TransactionOptimized`. La cuenta principal requiere TLS 1.2, deshabilita Blob anónimo y conserva Shared Key para el montaje SMB. No se leyeron archivos ni claves.

**No estaban presentes en esta lectura** las VNet, máquinas Tailscale, VPN Gateway, Private Endpoints, Function, plan FC1 ni componentes de monitoreo. Por tanto, esta revisión no demuestra conectividad, ejecución de eventos, sincronización de archivos o failover del nuevo despliegue. Deben comprobarse cuando finalice su creación.

### Actualización durante el despliegue, aproximadamente 22:16 Perú

Las consultas directas posteriores confirmaron `andeslog-lab-vpngw` en `Succeeded`, `VpnGw1AZ`, `activeActive=true`, BGP deshabilitado, Chile Central. También se verificaron las tres VM Tailscale con `Succeeded`, `VM running` y agente `Ready`: A sin zona explícita, B en zona 1 y C en zona 2. La inscripción de estas VM se preparó con el comando existente de `scripts/tailscale-enroll.ps1`, anunciando únicamente `10.20.11.4/32` y `--snat-subnet-routes=false`. La autorización humana de las máquinas/rutas y la prueba de tráfico todavía estaban pendientes; no se incluyen enlaces de inscripción en este documento.

### Actualización de rutas y endpoints, 22:21 Perú

Después de que el usuario aprobara las rutas, se ejecutó únicamente `New-StatusCommand` del script existente. Las tres VM devolvieron `ANDESLOG_ROUTE_READY`, que comprueba `BackendState=Running` y presencia de `10.20.11.4/32` en `AllowedIPs`:

| VM | Hostname Tailscale observado | IPv4 Tailscale observada |
|---|---|---|
| Azure A | `andeslog-ts-az-a` | `100.104.23.80` |
| Azure B | `andeslog-ts-az-b` | `100.97.126.0` |
| Azure C | `andeslog-ts-az-c` | `100.98.64.83` |

Estas IP identifican este despliegue. La consulta confirma autorización, no transferencia SMB ni failover.

Los tres endpoints estaban en `Succeeded` y con conexión `Approved`: `andeslog-lab-files-pe` (**10.20.11.4**), `andeslog-lab-files-dr-pe` (**10.22.11.4**) y `andeslog-lab-erp-events-pe` (**10.30.1.4**). Las IP de los dos últimos se comprobaron en sus NIC. También existe ya el host Storage de la Function `andeslogh13fdbba3679`, West US 2, `Standard_ZRS`, `Succeeded`, red pública habilitada. Las cuatro cuentas anteriores conservan sus estados y redundancia. En esta actualización no se comprobó la Function, que seguía en creación.

### Function publicada, comprobación de las 22:39 Perú

La consulta ARM de `andesloglab-erp-13fdbba3` confirmó `state=Running`, `httpsOnly=true` y red pública habilitada. El host es `andesloglab-erp-13fdbba3.azurewebsites.net`. La lista de funciones publicadas contiene `ErpEventIngest` con disparador HTTP y `AzureFilesDisasterRecoverySync` con disparador de temporizador; ambas Python y `isDisabled=false`.

En el workspace `andeslog-lab-erp-monitor-13fdbb-logs` (`e8b86f2e-507b-430a-9fb9-75cec1a96c1c`) se consultó `AppTraces` para mensajes con prefijo `FILES_DR_SYNC_` durante los últimos 15 minutos. La consulta no devolvió registros; después de esperar 60 segundos se repitió una sola vez con el mismo resultado. **Todavía no hay evidencia en esa ventana de una sincronización completada ni de un fallo de sincronización**; la ausencia de trazas no permite afirmar uno u otro. No se invocó manualmente el temporizador.

La cuenta de eventos `andesloge13fdbba3679` mantiene `Succeeded`, `Standard_ZRS`, `publicNetworkAccess=Disabled`, `allowBlobPublicAccess=false` y `allowSharedKeyAccess=false`.

### Sincronización Files DR confirmada, 22:48 Perú

Una consulta posterior, una vez transcurrido tiempo adicional de ingestión, encontró trazas `FILES_DR_SYNC_SUCCESS` cada minuto entre aproximadamente 22:38 y 22:47 Perú. Identifican la cuenta primaria `andeslogfs13fdbba3679`, secundaria `andesldr730ec83ce31552d0`, share `andeslog`, y duraciones de unos 8,3–8,8 segundos. Las trazas del host confirman que esas invocaciones de `AzureFilesDisasterRecoverySync` finalizaron en `Succeeded`.

En `AppRequests`, la consulta de los últimos 30 minutos devolvió **10 ejecuciones del temporizador: 10 correctas, 0 fallidas**, duración media **8.576 ms**. Las métricas de plataforma Flex disponibles en la consulta contabilizaban **8 ejecuciones always-ready y 0 on-demand**; son métricas de la aplicación con un ritmo de publicación distinto, no un contador exclusivo del temporizador. La identidad de las ejecuciones del timer se verificó en `AppRequests`.

La ausencia inicial de trazas quedó superada por esta evidencia; no fue necesario modificar permisos, telemetría ni invocar manualmente el timer. Esto acredita la ejecución correcta de la rutina de sincronización entre las cuentas; una prueba de recuperación de un archivo testigo y comparación de su contenido es una evidencia adicional distinta.

El resumen de las ejecuciones de 22:38, 22:39 y 22:40 especifica `bytes_copied=0`, `copied=0`, `directories=1`, `skipped=8`: encontró ocho archivos ya sincronizados y los omitió. Por tanto, estas observaciones **no documentan transferencia de un archivo nuevo**. No se añadieron archivos de prueba durante esta revisión de solo lectura.

### Prueba nueva de transferencia y lectura de réplica, completada a las 22:56 Perú

Se autorizó y ejecutó después una prueba específica de escritura, sin modificar archivos existentes. Se creó en el share primario el archivo único `dr-evidence-20261118-0d3b26aceed0.txt`, con **108 bytes de texto no sensible**. El temporizador habitual lo copió a la cuenta secundaria; el archivo se leyó desde la réplica y se compararon contenido y SHA-256. La espera medida desde la verificación del primario hasta la lectura correcta de la réplica fue de **32,4 segundos**.

| Comprobación | Resultado |
|---|---|
| Origen | `andeslogfs13fdbba3679 / andeslog / dr-evidence-20261118-0d3b26aceed0.txt` |
| Réplica | `andesldr730ec83ce31552d0 / andeslog / dr-evidence-20261118-0d3b26aceed0.txt` |
| SHA-256 origen | `d893c5c92942b15dfe71f22494bdfd82cbe8200131bd42004c6e8336f8db3829` |
| SHA-256 réplica | `d893c5c92942b15dfe71f22494bdfd82cbe8200131bd42004c6e8336f8db3829` |
| Resultado remoto | `ANDESLOG_DR_SUCCESS`; ejecución `Succeeded`, código 0 |

La prueba usó SAS de diez minutos limitados a ese archivo: creación/escritura/lectura en el primario y solo lectura en la réplica, entregados mediante parámetros protegidos de Managed Run Command. Las claves de cuenta se mantuvieron solo en memoria local. Se habilitaron temporalmente dos reglas privadas TCP 443 desde `10.20.30.4/32` a `10.20.11.4/32` y `10.22.11.4/32`, respectivamente. **Ambas reglas se eliminaron y se verificó su ausencia**. El recurso temporal Managed Run Command también se eliminó; como ARM borra de forma asíncrona, se confirmó después que su lista estaba vacía. El cuerpo local con SAS se eliminó y el directorio privado quedó vacío. No se abrió acceso público ni se cambió RBAC o Terraform.

El archivo testigo se conserva en ambas cuentas para mostrar la evidencia. Esta prueba acredita transferencia y lectura íntegra de un archivo nuevo entre regiones; no equivale a probar recuperación de todo el ERP ni caída completa de una región.

## Lo configurado para el próximo despliegue

El comando `scripts/iniciar.ps1` habilita acceso remoto y Tailscale HA, y deshabilita los túneles nativos entre nubes. El archivo local `99-runtime.auto.tfvars.json` coincide con estas opciones en el momento de la revisión.

| Componente | Configuración del código | Alcance real de la resiliencia |
|---|---|---|
| VPN remota `andeslog-lab-vpngw` | Chile Central; `VpnGw1AZ`; `active_active=true`; IP públicas Standard con zonas `1,2,3`; OpenVPN + Entra ID | Un recurso administrado con dos instancias y redundancia zonal. No son tres gateways ni prueba de reconexión del cliente. |
| Router Azure A `andeslog-lab-tailscale-az-a` | `Standard_B2als_v2`; IP privada `10.20.30.4`; zona no especificada | Recurso regional; no debe dibujarse asignado a una zona conocida. |
| Router Azure B `andeslog-lab-tailscale-az-b` | Mismo tamaño; `10.20.30.5`; zona **1** | Junto con C evita depender de una sola zona para el conjunto de routers. |
| Router Azure C `andeslog-lab-tailscale-az-c` | Mismo tamaño; `10.20.30.6`; zona **2** | Requiere autorización de la máquina y ruta en Tailscale. Los discos de cada router son StandardSSD_LRS, no ZRS. |
| Files y Blob | Cuentas Standard_ZRS | Redundancia síncrona entre zonas de la misma región; no implica failover regional. |
| Private Endpoint Files | `andeslog-lab-files-pe`; IP prevista `10.20.11.4` | El servicio Private Endpoint es independiente de una zona; un solo endpoint no equivale a una sola VM. |
| DNS privado | Private DNS y DNS Private Resolver; entrada prevista `10.20.254.4` | Private Resolver incorpora redundancia zonal en regiones compatibles; el servicio sigue siendo regional. |
| Function ERP `andesloglab-erp-13fdbba3` | West US 2; plan `andeslog-lab-erp-ingest-plan`, **FC1**, `zone_balancing_enabled=true`; Python 3.12; 512 MB; grupo HTTP con **2 always-ready**; `maximum_instance_count=3`; host Storage ZRS | Redundancia zonal del servicio administrado. La consulta `az functionapp list-flexconsumption-locations --zone-redundant true` incluyó `westus2`. La disponibilidad de la región no sustituye el despliegue ni prueba de ejecución. |
| Copia regional Files | Timer `AzureFilesDisasterRecoverySync`, cada minuto, de Chile a México mediante identidad administrada y endpoints privados | Copia asíncrona y recuperación manual; la frecuencia no garantiza RPO de un minuto, copia atómica ni promoción automática. |

Fuentes de configuración: `environments/lab/azure/main.tf`, `tailscale.tf`, `erp_integration.tf`, `files_dr.tf`, `variables.tf`, y `scripts/iniciar.ps1`.

En Flex Consumption, `maximum_instance_count=3` limita las instancias **on-demand por grupo**, no el total incluyendo always-ready. La configuración declara dos always-ready para HTTP, pero no permite afirmar que la aplicación tenga solo dos instancias totales: la plataforma mantiene al menos dos always-ready por función o grupo de escalado cuando está habilitada la redundancia zonal, incluso si ese grupo no las declara explícitamente. Véanse [límites de Flex Consumption](https://learn.microsoft.com/en-us/azure/azure-functions/flex-consumption-plan) y [distribución zonal](https://learn.microsoft.com/en-us/azure/reliability/reliability-functions?pivots=flex-consumption).

## Flujos que deben representarse correctamente

1. **Negocio ERP:** el ERP en AWS envía eventos por **HTTPS público autenticado con HMAC** a la Function de Azure. La Function usa identidad administrada para guardar los eventos en Blob privado a través de Private Endpoint. Este flujo usa ambas nubes, pero no atraviesa Tailscale.
2. **Conectividad privada:** los routers Tailscale conectan las subredes AWS `10.10.11.0/24` y `10.10.12.0/24` con `10.20.11.4/32`, con permiso acotado a **SMB TCP 445**. La disponibilidad exige máquinas, rutas y permisos aprobados; su creación por sí sola no demuestra tráfico.
3. **Usuarios corporativos:** el cliente Windows se conecta por OpenVPN/Entra al VPN Gateway; resuelve Azure Files a su dirección privada y accede a la carpeta por SMB.
4. **Respaldo regional Files:** la Function accede por peering a las redes privadas de Chile y México para sincronizar los archivos. Es diferente del archivo de eventos del ERP.

## Opciones que no deben presentarse como activas

- `enable_intercloud_vpn=false` y `enable_aws_vpn_connections=false`: no se despliegan las cuatro conexiones IPsec nativas AWS–Azure.
- `enable_backup_audit=false`: no se despliega la Function independiente de auditoría de backups ni su Event Grid asociado.
- `enable_files_dr_gateway=false`: no hay segundo VPN Gateway de acceso remoto en México.
- Replicación regional del archivo de eventos, Function secundaria de ingesta y checkpoint experimental de Files permanecen deshabilitados por defecto.

La alta disponibilidad descrita cubre fallos zonales donde se configura. No elimina dependencias externas como Tailscale, permisos, DNS público, límites de la suscripción o la caída completa de la región principal. El acceso saliente de los routers Azure usa `default_outbound_access_enabled=true`, no un NAT Gateway explícito.

## Evidencias pendientes después del despliegue

- Consultar VMs y registrar sus zonas reales y `PowerState/running`.
- Consultar gateway: `Succeeded`, `VpnGw1AZ`, `activeActive=true`, zonas de las IP públicas; probar reconexión P2S.
- Consultar plan FC1 y Function: redundancia zonal, `Running`, endpoint HTTPS y recepción de un evento ERP identificable en Blob.
- Confirmar Private Endpoints aprobados y resolución privada; probar SMB desde ambas subredes AWS.
- Ejecutar prueba controlada de pérdida de un router y recuperación; no describirla como caída real de toda una zona.
- Subir un archivo testigo a Files y demostrar su copia y lectura desde México. Revisar el log del timer y distinguir la copia de la recuperación completa.

## Documentación oficial consultada

- [Redundancia de Azure Storage](https://learn.microsoft.com/en-us/azure/storage/common/storage-redundancy): ZRS conserva copias síncronas en distintas zonas de la misma región.
- [Fiabilidad de Azure Functions](https://learn.microsoft.com/en-us/azure/reliability/reliability-functions?pivots=flex-consumption): Flex redundante distribuye instancias always-ready entre al menos dos zonas; el almacenamiento host también debe ser ZRS. La redundancia eleva el mínimo de instancias facturadas.
- [VPN Gateway activo-activo](https://learn.microsoft.com/en-us/azure/vpn-gateway/about-active-active-gateways) y [gateway zonal](https://learn.microsoft.com/en-us/azure/vpn-gateway/create-zone-redundant-vnet-gateway): modos de instancia y configuración de redundancia zonal.
- [Fiabilidad de DNS Private Resolver](https://learn.microsoft.com/en-us/azure/dns/private-resolver-reliability): redundancia zonal automática en regiones compatibles.
- [Preguntas frecuentes de Private Link](https://learn.microsoft.com/en-us/azure/private-link/private-link-faq): Private Endpoints independientes de zona; su disponibilidad no protege por sí sola un backend sin redundancia.
