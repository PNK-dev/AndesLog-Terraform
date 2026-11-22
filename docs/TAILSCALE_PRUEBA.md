# Conectividad privada y redundancia Tailscale

AndesLog usa dos routers Tailscale en AWS, en subredes de aplicación de dos
zonas distintas, y tres routers en Azure: el router anterior y dos adicionales
en las zonas 1 y 2. Publican únicamente las rutas necesarias para conectar las
subredes AWS `10.10.11.0/24` y `10.10.12.0/24` con el endpoint privado de
Azure Files `10.20.11.4/32`. La política solo autoriza TCP 445 hacia ese
endpoint; la autenticación del recurso compartido sigue siendo independiente.

En AWS, cada subred de aplicación tiene una tabla de rutas propia. Un
controlador Lambda, invocado aproximadamente cada minuto por EventBridge, usa
SSM para comprobar la negociación SMB desde ambos routers. Si un router deja de
responder, cambia la ruta de Files al otro; conserva un destino saludable para
evitar cambios innecesarios. CloudWatch supervisa la disponibilidad de los
routers y los errores de ruta. La conmutación no es instantánea: conexiones SMB
existentes pueden interrumpirse y las aplicaciones deben volver a conectarse.

En Azure, Tailscale selecciona uno de los routers que anuncia la misma ruta y
puede escoger otro si deja de estar disponible. Para que ambos routers AWS
puedan transmitir aunque Tailscale seleccione un solo anunciante por prefijo,
AWS aplica SNAT solo al tráfico TCP 445 hacia Files, usando la identidad
Tailscale del router. En Azure se aplica SNAT al reenviar a Files; el servicio
ve la IP privada del router Azure, no la dirección original del cliente AWS.
Las reglas NSG solo permiten el puerto 445 desde los tres routers hacia el
endpoint. Esto reduce la trazabilidad por IP de origen; los accesos a los
archivos todavía requieren su propia autenticación y auditoría.

## Pruebas controladas del 15/11/2026

- Ambos routers AWS negociaron SMB con el endpoint de Files.
- Al detener el router AWS A, el controlador pasó su ruta al router B. Después
  se restauró A; al detener B, el controlador pasó ambas rutas a A.
- Al desasignar el router Azure B, que llevaba el tráfico, Tailscale seleccionó
  el router C en la otra zona y ambos routers AWS volvieron a negociar SMB.
- Durante la prueba inversa apareció un timeout del controlador. Se aumentó su
  memoria a 256 MB y se acotaron las esperas; ejecuciones posteriores con B
  detenido terminaron correctamente. Estos resultados son de laboratorio y no
  garantizan un tiempo de recuperación fijo.
- Con el ERP activo y la corrección aplicada, se detuvo el router AWS A. Las
  dos rutas apuntaron al router B en aproximadamente 40 segundos y después
  ambas instancias ERP negociaron SMB con Files. Se solicitó reiniciar A.

La negociación SMB desde ambos nodos ERP no demuestra lectura o escritura
autenticada desde la aplicación. Para repetirla con la flota activa:

```powershell
.\scripts\test-tailscale-files.ps1
```

El comando verifica las cuentas y efectúa una negociación SMB sin usar
credenciales ni escribir archivos. Con HA activa exige un nodo ERP en cada
subred. La integración de eventos ERP → Azure Function utiliza HTTPS/HMAC por
separado; no se debe presentar como tráfico enviado por este túnel.

## Configuración de la tailnet

La política de ejemplo [tailscale-policy.experimental.json](tailscale-policy.experimental.json)
define `tag:andeslog-aws-router`, propiedad de los administradores, y limita su
acceso a TCP 445 del endpoint. Es una referencia para **fusionar** con la
política existente; no se debe reemplazar una política real sin revisarla.
El propietario de la tailnet debe autorizar los routers nuevos, aprobar las
rutas anunciadas y asignar la etiqueta a los dos routers AWS. Al recrearlos,
sus nombres e identidades pueden cambiar y se repite la autorización y la
asignación de la etiqueta. Si cambia la IP del Private Endpoint, hay que
actualizar la política y volver a probarla. Nunca se almacenan claves de
Tailscale en Terraform.

La implementación es una alternativa académica a la VPN administrada, no una
VPN Site-to-Site de AWS. Depende de los servicios de Tailscale, SSM, Lambda y
EventBridge; la salida de Azure usa conectividad predeterminada por restricciones
de cuota académica. La redundancia zonal no protege frente a una caída completa
de región, una configuración incorrecta de toda la tailnet ni un fallo común de
Azure Files. El rol académico `LabRole` usado por el controlador tiene permisos
más amplios que el rol limitado que Terraform prepara para una cuenta con IAM
administrable.

Referencias: [Site-to-site de Tailscale](https://tailscale.com/docs/features/site-to-site),
[alta disponibilidad de subnet routers](https://tailscale.com/docs/how-to/set-up-high-availability),
[etiquetas](https://tailscale.com/docs/features/tags) y
[puntos de conexión privados de Azure](https://learn.microsoft.com/en-us/azure/private-link/private-endpoint-overview).
