# Arquitectura multicloud de AndesLog

El repositorio define roots HCP Terraform para AWS, Azure, DNS persistente y recuperación aislada. `scripts/lab.ps1` coordina despliegue, migración de PostgreSQL, prueba de integración y limpieza del host temporal. Esta descripción distingue la topología prevista por el código de los recursos que sí están desplegados.

## AWS — ERP y PostgreSQL

- VPC `10.10.0.0/16`, con subredes públicas, privadas de aplicación y privadas de datos en dos Availability Zones.
- Application Load Balancer con HTTPS mediante ACM para `andeslog-erp.wimiline.com`, redirección HTTP y Target Group al puerto 8080. El health check `/api/health/live` controla el reemplazo de nodos; la sonda separada de Traffic Manager usa HTTPS 8443 y `/api/health/ready`. El acceso de usuarios por 443 conserva la restricción de IP configurada.
- Auto Scaling Group privado con `min=2`, `desired=2`, `max=3`. La imagen del ERP se guarda en ECR; la configuración sensible del runtime se obtiene de Secrets Manager.
- Cada nodo ejecuta el servidor ERP y un worker outbox como servicios separados. Los eventos se escriben en la misma transacción PostgreSQL; los workers usan lease, `FOR UPDATE SKIP LOCKED`, reintento con backoff e idempotencia.
- RDS PostgreSQL Multi-AZ, sin IP pública, almacenamiento cifrado y backups automáticos de siete días; una copia automatizada se replica a Oregon (`us-west-2`).
- NAT Gateway independiente por AZ permite que las instancias privadas descarguen imágenes y se reemplacen. Ambos generan cargos mientras existan.
- La VM EC2 bootstrap se crea para migrar/configurar la base y se destruye al final del despliegue.

### VPN de red entre nubes

El código Terraform puede crear AWS Virtual Private Gateway, dos Customer Gateways y dos VPN Connections con cuatro túneles IPsec/BGP. En la cuenta AWS Academy actual **no están desplegados**: la política organizativa deniega `ec2:CreateCustomerGateway`. Se usa en cambio una ruta Tailscale privada limitada a TCP 445 hacia Azure Files, con dos routers AWS y tres Azure; su alcance y las pruebas de failover están en [la guía Tailscale](TAILSCALE_PRUEBA.md).

## Azure — servicios corporativos

- La red y el gateway corporativos están en `chilecentral`. Azure VPN Gateway `VpnGw1AZ` está configurado activo-activo; P2S usa Azure VPN Client con identidad Microsoft Entra.
- Azure Files primario mantiene el share `andeslog` en Chile Central, ZRS y acceso público deshabilitado. Su Private Endpoint fue aprobado en el último despliegue; el acceso SMB usa su autenticación de almacenamiento separada de Entra.
- Una cuenta/share `andeslog` independiente en Mexico Central usa ZRS y acceso público deshabilitado; su Private Endpoint fue aprobado en el último despliegue. Peerings globales conectan las VNets corporativa, de integración y de recuperación; la zona DNS privada de Azure Files está vinculada a la VNet de integración.
- `AzureFilesDisasterRecoverySync`, Timer de la Function Flex en West US 2, usa el SDK oficial `azure-storage-file-share` y su propósito OAuth `backup`, autenticado con la identidad administrada de sincronización. Lee el share primario y escribe en el secundario, en una dirección y sin borrar elementos exclusivos del destino. No guarda claves ni SAS.
- El código actual programa el Timer cada minuto y una alerta si no hay éxito durante cinco minutos. La ejecución anterior comprobada en nube usó intervalos de 15 y 45 minutos respectivamente: copió 8 archivos (7,340,789 bytes) y observó ciclos incrementales. La nueva frecuencia y los cambios posteriores aún necesitan prueba real. La marca `FILES_DR_SYNC_SUCCESS` es una señal operativa, no una medición garantizada del RPO ni una instantánea consistente.
- La implementación local prepara la copia de ACL y metadatos y detecta algunos conflictos en archivos del destino, pero estos cambios no se habían probado en Azure en el último despliegue. No se ha validado el montaje del share secundario ni el aislamiento de escritores: la promoción y el acceso de usuarios no son todavía un failover seguro y automático.
- Una cuenta StorageV2 ZRS contiene respaldos Blob. La Function BackupAudit/Event Grid sigue siendo una opción separada (`-EnableBackupAudit`).
- El código incorpora NSG en las subredes de Private Endpoints de Files primario, Files DR y Blob de eventos. Permite SMB desde los pools P2S y los routers Tailscale autorizados hacia el endpoint de Files, y HTTPS desde la subred de la Function; deniega las demás entradas. Se probó la negociación SMB desde ambas subredes AWS, sin probar acceso autenticado de la aplicación a los archivos.

## ERP→Azure — Function y archivo de eventos

El diseño ubica la integración en `westus2`, con una VNet dedicada (`10.30.0.0/16`), la subred delegada a Flex Consumption y la subred de Private Endpoints. Estos recursos son temporales y se eliminan con la baja.

- El ERP registra los eventos de pedidos, viajes, inventario e importaciones CSV en una outbox dentro de PostgreSQL.
- Uno de los workers del ASG envía cada evento por HTTPS con firma HMAC a la Azure Function `andesloglab-erp-13fdbba3`.
- Flex Consumption tiene dos instancias HTTP always-ready y redundancia zonal. La Function valida firma, esquema y tamaño y usa identidad administrada para escribir el evento una sola vez, con su UUID, en `erp-events`.
- El storage de eventos usa ZRS, acceso público y Shared Key deshabilitados; su Private Endpoint fue aprobado en el último despliegue. La zona DNS privada hace que la Function alcance Blob de forma privada. El storage host de Functions está separado y también usa ZRS.
- La misma Function ejecuta la tarea Timer de recuperación de Azure Files. La red de integración tiene peering y enlace DNS privado a los endpoints de Chile Central y Mexico Central; ambas cuentas Files mantienen acceso público deshabilitado.

La entrada HTTPS de la Function es pública y se autentica con HMAC; el acceso al Blob es privado. Esta integración de aplicación AWS→Azure es independiente de la ruta SMB privada por Tailscale.

## Recorrido del tráfico

1. Los usuarios resuelven `andeslog-erp.wimiline.com` mediante Azure Traffic Manager y llegan por HTTPS al ALB, que distribuye solicitudes a nodos saludables en dos AZ. El tramo ALB→ERP usa HTTP dentro de la VPC.
2. El ERP accede a PostgreSQL por TCP/5432 desde las subredes de aplicación; RDS no tiene IP pública y cambia de nodo mediante failover administrado.
3. Los cambios funcionales escriben un evento en la outbox de PostgreSQL. Un worker envía HTTPS/HMAC a Azure Function; esta archiva en Blob a través del Private Endpoint.
4. El Timer configurado en el código intenta sincronizar Chile Central → Mexico Central cada minuto por FileREST y rutas privadas. Una identidad administrada tiene lectura en el origen y escritura en el destino. No se eliminan archivos exclusivos del destino. Ante un incidente, la copia secundaria requiere aislamiento de escritores, reconciliación y pruebas antes de permitir acceso de escritura; el gateway P2S de recuperación es manual. La autenticación SMB es independiente de la VPN.
5. Tailscale transporta únicamente SMB desde las subredes AWS autorizadas al Private Endpoint de Azure Files. La VPN BGP/IPsec administrada está prevista en Terraform, pero deshabilitada en esta cuenta académica.

## Despliegue y límites

Para las cuentas académicas usadas en el laboratorio, el despliegue reproducible es:

```powershell
$env:TF_CLOUD_ORGANIZATION = "AndesLog"
$env:AWS_PROFILE = "andeslog-academy"
.\scripts\iniciar.ps1 -ExternalDns -ErpDnsName "andeslog-erp.wimiline.com"
```

`-SkipIntercloudVpn` respeta la SCP que bloquea Customer Gateways. `-DisableInstanceRefresh` evita la acción de ASG que también está bloqueada; el script realiza una rotación manual y espera a los destinos saludables. No ejecutes AWS/Azure roots por separado para formar la VPN: las claves compartidas se coordinan internamente y nunca deben copiarse a Git.

Traffic Manager mantiene una dirección estable, pero el único destino ERP activo está en la región principal AWS. Los backups RDS replicados requieren restauración; el ERP no tiene un destino regional operativo ni failover de región probado. Files requiere activación manual y prueba de montaje de su copia sincronizada. La prueba de zona de la Function tampoco se ha demostrado. Al destruir, PostgreSQL, Blob y la copia Azure Files administrada por Terraform se eliminan; Azure Files primario y Traffic Manager se conservan y los backups regionales RDS pueden permanecer hasta su vencimiento, con cargos.
