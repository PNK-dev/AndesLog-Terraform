# Restauración regional experimental de RDS

Esta configuración prepara una instancia PostgreSQL desde un backup automático replicado o un snapshot manual disponible en la región de restauración. Utiliza el workspace HCP Terraform independiente `andeslog-recovery-aws-740512966122`: no consulta el estado Terraform de la región primaria ni cambia la aplicación. `enable_restore` y `aws_account_id` deben suministrarse explícitamente; sin ellos no se debe poder aplicar. La restauración crea recursos facturables. El 15/11/2026 se restauró un backup replicado en una VPC aislada de Oregon y la instancia llegó a `available`, cifrada y Multi-AZ; no se verificaron sus datos ni la recuperación del ERP.

La instancia prevista es privada, Multi-AZ y tiene protección contra borrado. Puede usar una VPC y dos o más subredes existentes, o crear una red nueva y aislada con `create_isolated_network=true`. Esta última opción crea una VPC, dos subredes de zonas distintas y una tabla de rutas sin gateway a Internet. Al elegirla, deja vacíos `vpc_id` y `subnet_ids`; su CIDR por defecto es `10.254.0.0/16`. Sin un grupo de seguridad de verificación explícito, la base no acepta conexiones entrantes. Una regla opcional permite TCP 5432 desde ese único grupo, que debe estar en la misma VPC y asignado exclusivamente a un verificador autorizado. En redes existentes, no asignar IP pública automáticamente **no demuestra que sus rutas sean privadas**: revisa tablas de rutas, NACL, grupos de seguridad y DNS antes de utilizarlas.

El backup debe estar disponible en la misma cuenta y región seleccionadas, y su clave KMS debe ser accesible. Se puede solicitar el último punto restaurable o un instante UTC explícito; hay que comprobar que esté dentro de la ventana disponible. Si la región primaria falla, el ARN debe haberse registrado o poder recuperarse desde AWS o el estado remoto de forma independiente. La restauración puede tardar más que el objetivo de 30 minutos y puede no incluir transacciones recientes; se deben medir el tiempo y los datos efectivamente recuperados.

## Preparar un plan con un snapshot manual

Primero crea y confirma la copia con `scripts/backup-rds.ps1 -Action Create -Execute` desde el repositorio principal. El snapshot se mantiene al dar de baja RDS y sigue teniendo costo. Guarda su ARN y región; asegúrate de que no se haya eliminado la clave KMS necesaria. Si también eliminaste la VPC y subredes, tendrás que recrear una red apropiada antes de restaurar.

Con una VPC y dos subredes de base ya existentes en `us-east-1`, sesiones AWS/HCP válidas y un workspace HCP `andeslog-recovery-aws-740512966122` de ejecución local, prepara un **plan, sin aplicarlo automáticamente**:

```powershell
$env:TF_CLOUD_ORGANIZATION = 'AndesLog'
$env:TF_VAR_aws_account_id = '<CUENTA_AWS_DE_12_DIGITOS>'
$env:TF_VAR_enable_restore = 'true'
$env:TF_VAR_aws_region = 'us-east-1'
$env:TF_VAR_snapshot_arn = '<ARN_COMPLETO_DEL_SNAPSHOT_MANUAL>'
$env:TF_VAR_backup_arn = ''
$env:TF_VAR_restore_time_utc = ''
$env:TF_VAR_recovery_id = 'prueba-001'
$env:TF_VAR_vpc_id = (terraform -chdir=environments/lab/aws output -raw vpc_id)
$env:TF_VAR_subnet_ids = (terraform -chdir=environments/lab/aws output -json database_private_subnet_ids | Out-String).Trim()
terraform -chdir=environments/recovery/aws-restore init
terraform -chdir=environments/recovery/aws-restore plan
```

Ejecuta los comandos desde la raíz del repositorio. Los outputs de la red solo están disponibles tras aplicar esta versión del root principal; si no existen, obtén los identificadores actuales en AWS y revisa sus rutas. Usa **solo uno** de `snapshot_arn` y `backup_arn`; un snapshot corresponde a su momento de captura y no acepta `restore_time_utc`. La consulta Terraform rechaza un snapshot no disponible, sin cifrar, de otro motor, cuenta o región. Comprueba también el tipo de clave y permisos KMS. Revisa el plan y el costo antes de cualquier `apply`.

Sin `probe_security_group_id`, la base restaurada no acepta conexiones entrantes. Para verificarla, define un SG de un verificador aislado y autorizado en la misma VPC, vuelve a revisar el plan y aplica en una ventana controlada. Terraform no crea ese verificador. Una base restaurada no aporta por sí sola las contraseñas necesarias: la eliminación de RDS puede eliminar el secreto maestro administrado; prepara un procedimiento seguro de restablecimiento o recuperación de credenciales antes de ensayar. La restauración no transfiere datos a la base nueva del ERP, no cambia el endpoint del ERP y no demuestra RTO/RPO ni integridad hasta comprobarlos.

Este root **no hace failover del ERP, no habilita escrituras de negocio, no hace fencing y no prueba integridad ni consistencia de la base**. Para aceptarlo se necesita verificar migraciones, usuarios y datos de negocio con un verificador aislado; además, comprobar RPO, permisos, cifrado, costo y limpieza en una ventana autorizada. No se debe conectar a producción ni anunciar recuperación hasta completar esas pruebas.

El verificador experimental `scripts/verify_erp_restore.py` puede guardar una referencia de solo lectura y compararla con una base diferente. Calcula conteos y SHA-256 sobre columnas seleccionadas de usuarios, almacenes, inventario, pedidos, viajes y outbox, junto con la revisión Alembic. Usa una transacción PostgreSQL `REPEATABLE READ`, rechaza una base en recuperación y exige el host esperado. No guarda los registros ni la contraseña, pero el archivo contiene identidad de la base, conteos y hashes que pueden revelar información por inferencia: protégelo y guárdalo fuera de Git. No incluye los hashes de contraseñas, todas las propiedades de la base ni objetos externos; una coincidencia no demuestra login, integridad completa o ausencia de corrupción.

Para que una comparación exacta tenga sentido, la referencia debe corresponder al mismo punto de datos que se pretende restaurar. Si hubo escrituras o entregas de outbox entre ambos momentos, una diferencia puede ser normal y no prueba pérdida. El instrumento no verifica por sí mismo la procedencia del backup ni la autenticidad de la referencia, no mide RPO y no impide que el origen y el destino sean la misma base mediante alias DNS. Limita filas por tabla, tamaño de fila y tiempo cooperativo; una consulta en curso puede exceder el plazo y una transacción prolongada afecta al mantenimiento de PostgreSQL. El archivo de referencia se crea sin sobrescribir uno existente, pero en Windows el modo Unix no sustituye una ACL privada. Se probó con `pg_dump`/`pg_restore` y datos sintéticos locales, no con RDS ni con identidad o red en AWS.

La ayuda está disponible con `python scripts/verify_erp_restore.py --help` desde la raíz de Terraform. Las conexiones requieren un servicio libpq, archivo de CA y TLS `verify-full`; `capture` crea una referencia nueva y `verify` devuelve `0` solo si la revisión y todas las tablas examinadas coinciden, `2` si difieren y `1` si no se pudo completar la comprobación. Se necesita un rol con `SELECT` limitado a las columnas verificadas y a `alembic_version`. No se deben proporcionar contraseñas como argumentos ni asumir que una referencia queda íntegra sin almacenamiento y controles externos.

## Baja y conservación

Un `plan` o `apply` con `enable_restore=false` puede proponer borrar la restauración previamente creada. No ejecutes cambios sin revisar el plan y confirmar que la cuenta, el workspace y el identificador corresponden a la instancia que se quiere modificar. La protección de borrado viene activada: hay que desactivarla expresamente en una aplicación separada antes de destruir esa instancia. Por defecto se pide un snapshot final, que puede seguir generando cargos después de `destroy`; su nombre incluye `recovery_id` y debe ser único. Omitirlo elimina la base restaurada sin esa copia final y solo debe hacerse cuando se acepta la pérdida de sus datos. Los backups replicados anteriores se gestionan aparte y también pueden seguir facturándose. En el ejercicio aislado del 15/11/2026 se eliminó la copia temporal y su red después de confirmar que el backup original seguía replicando; se omitió el snapshot final únicamente para esa copia de prueba.

El estado HCP debe protegerse porque contiene identificadores y datos de la infraestructura. Para probar solamente la configuración local, el root se puede inicializar sin backend y ejecutar `terraform test`, que usa el proveedor simulado; eso no demuestra el funcionamiento en AWS. No se requiere ejecutar un `apply` para esas pruebas.

Referencias: [restaurar un backup replicado a un momento concreto](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/AutomatedBackups.PiTR.html) · [restauración point-in-time](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/USER_PIT.html) · [requisitos de redes de RDS](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/USER_VPC.WorkingWithRDSInstanceinaVPC.html).
