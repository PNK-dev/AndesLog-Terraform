# Odoo Community: operación segura del laboratorio

## Alcance y decisiones

El despliegue usa la imagen oficial odoo:19.0-20261015, resuelve el digest del registro antes de modificar la nube y transfiere esa imagen a una sola EC2 privada. El ALB dirige a Odoo por HTTP interno en 8069. PostgreSQL 16 continúa en una EC2 privada separada. Cada instancia usa un EBS gp3 cifrado para datos persistentes.

Esta topología conserva compatibilidad con la cuenta académica actual y no está diseñada para alta disponibilidad. La instancia Odoo y PostgreSQL son puntos únicos de falla. Para producción se debe evaluar ECS/Fargate o un clúster administrado, RDS Multi-AZ, almacenamiento compartido de filestore, secretos administrados, escalado, TLS obligatorio y una estrategia de restauración. El filestore y PostgreSQL se respaldan y restauran como un conjunto.

El despliegue instala los módulos Community stock, sale_management, purchase y fleet, sin datos de demostración, y carga traducciones es_PE. Estos módulos proporcionan inventario, ventas, compras y gestión de flota. El módulo Fleet administra vehículos y costes; no implementa por sí solo la planificación de tráfico ni el ciclo de viajes personalizado del ERP anterior. No se importan automáticamente datos de la base anterior.

## Controles de seguridad

- Odoo y PostgreSQL no tienen IP pública. El ALB solo admite HTTP desde la IP administrativa /32 mientras no se configure un certificado ACM; en ese modo el tráfico externo no está cifrado.
- Para usuarios fuera del equipo de administración, configura un dominio propio, certificado ACM validado y alb_domain_name/alb_certificate_arn. Terraform redirige HTTP a HTTPS. No habilites 0.0.0.0/0 para HTTP.
- La EC2 Odoo solo permite TCP 8069 desde el security group del ALB. PostgreSQL 5432 solo acepta desde la subred de aplicación. El rol de Odoo no es superusuario ni puede crear roles o bases.
- Odoo usa proxy_mode, db_name, dbfilter fijo y list_db = False. El ALB deniega /web/database/*; la consola de bases de datos se usa mediante administración restringida.
- IMDSv2 es obligatorio y los EBS de raíz, base y filestore están cifrados. El filestore se monta desde un volumen separado que sobrevive al reemplazo de la EC2 web.
- Las contraseñas aleatorias de administrador, gestor y PostgreSQL se conservan en environments/lab/aws/odoo.runtime.secret, ignorado por Git. La configuración de Odoo se copia por SSH y se instala con permisos de lectura para el GID de Odoo descubierto desde la imagen. No se envían secretos a Terraform, user_data, salidas ni logs.
- La imagen se selecciona con un tag fechado y se fija por digest SHA-256 en el overlay local y en user_data; no se usa latest.
- En el futuro, sustituye el acceso SSH por Systems Manager Session Manager y guarda las credenciales en AWS Secrets Manager si la cuenta académica permite sus roles y endpoints.

Odoo recomienda TLS para proteger credenciales de inicio de sesión, activar el modo proxy detrás del balanceador, deshabilitar el gestor de bases expuesto a Internet, fijar el filtro de bases de datos y usar un usuario PostgreSQL sin privilegios elevados. Esta configuración aplica esos controles donde el laboratorio lo permite. El modo HTTP restringido sigue siendo solo para pruebas.

## Pruebas locales

Ejecuta desde la raíz del repositorio con Docker Desktop iniciado y modo Linux:

    .\scripts\test-odoo.ps1

El script descarga la imagen oficial fechada de Odoo y PostgreSQL, levanta contenedores y volumen con nombres aleatorios, crea una base de prueba, instala los módulos, verifica /web/health?db_server_status=true, verifica que la consola de bases no esté disponible y elimina únicamente sus contenedores, red, volumen y carpeta temporal. No usa credenciales cloud, Terraform ni datos existentes. Si Docker Engine no está iniciado, la prueba termina antes de crear los contenedores.

Valida por separado la sintaxis e integridad de Terraform:

    terraform -chdir=environments/lab/aws fmt -check
    terraform -chdir=environments/lab/aws validate
    terraform -chdir=environments/lab/azure fmt -check
    terraform -chdir=environments/lab/azure validate

## Actualizar la versión

No cambies el tag mayor de Odoo durante una actualización normal. Para actualizar a una nueva build 19, primero ejecuta las pruebas locales, revisa el release y conserva el backup anterior. El despliegue registra un digest nuevo; eso reemplaza la EC2 web y vuelve a conectar el volumen de filestore. Prueba plugins y personalizaciones antes de ejecutar Deploy. Un cambio de versión mayor requiere respaldar y migrar la base mediante la ruta de actualización oficial de Odoo.

## Backup y restauración

Un backup válido contiene, en la misma ventana de mantenimiento:

1. Un pg_dump formato custom de andeslog_odoo.
2. El directorio de filestore /var/lib/odoo/filestore/andeslog_odoo.
3. Un manifiesto con fecha, versión/digest de Odoo y hashes SHA-256 de cada archivo.

Pausa el servicio andeslog-web antes del dump y la copia del filestore; reanúdalo al terminar. No guardes la copia únicamente en el volumen EBS que vas a destruir. Sube el archivo completo con scripts/upload-backup.ps1 a Azure Blob (y S3 opcional si la cuenta académica lo permite). La Function BackupAudit solo registra tamaño/hash; no prueba recuperación.

Para recuperar, despliega la misma versión de Odoo/PostgreSQL, detén Odoo, restaura el dump con un usuario propietario compatible, copia el filestore a /var/lib/odoo/filestore/andeslog_odoo con el UID/GID de Odoo de esa imagen, verifica hashes y permisos, arranca Odoo y prueba login, adjuntos y módulos antes de abrir el acceso a usuarios.

## Credenciales iniciales

El administrador inicial inicia sesión como andeslog.admin; usa ODOO_ADMIN_LOGIN y ODOO_ADMIN_PASSWORD del archivo local de secretos. Se cambia el login predeterminado admin de Odoo. ODOO_MASTER_PASSWORD protege las funciones administrativas, pero la interfaz de gestión de base de datos está deshabilitada. ODOO_DB_PASSWORD se usa solo para el rol PostgreSQL no privilegiado andeslog_app.

Mantén el archivo de secretos y la clave SSH fuera de Git. Para migrar a otro equipo, transfiérelos por un canal seguro. Si se pierden mientras existe la base, no generes contraseñas nuevas: recupera los valores previos o restablece las credenciales mediante una operación administrativa controlada.
