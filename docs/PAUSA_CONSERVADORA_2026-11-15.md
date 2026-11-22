# Pausa conservadora — 15 de noviembre de 2026

Esta pausa conserva el ALB y su nombre DNS, el certificado ACM, el gateway VPN
de usuarios, los routers Tailscale con sus discos y los datos de RDS y Azure
Files. **No es una baja total y siguen existiendo cargos.** El ERP y la copia
automática de archivos no funcionan mientras las cargas estén detenidas.

## Resultado observado

- ASG web: mínimo y capacidad deseada cero; sin EC2 de aplicación.
- RDS `andeslog-lab-postgres`: `stopped`, con los datos conservados. En la
  consulta de esta pausa, AWS informó el reinicio automático para el 22/11/2026
  a las 8:49 p. m., hora de Perú; vuelve a consultar el estado por si cambia.
  Continúan los cargos de almacenamiento y backups.
- Los dos NAT Gateway y sus direcciones y rutas de salida fueron eliminados
  mediante Terraform. El overlay local registra la pausa.
- Los dos routers Tailscale de AWS: `stopped`, con sus discos conservados.
- Function `andesloglab-erp-13fdbba3`: `Stopped`; el procesamiento de eventos
  y la sincronización de Files quedan detenidos.
- Los tres routers Azure `andeslog-lab-tailscale-az-a`, `-b` y `-c`:
  `VM deallocated`; se conservan sus discos. Se probó la negociación SMB y la
  conmutación antes de detenerlos, pero el túnel no opera mientras los routers
  están apagados. Permanecen recursos de diagnóstico Run Command y las entradas
  de dispositivos en Tailscale.
- Se pausaron el controlador Tailscale y la notificación de antigüedad del
  backup regional de RDS. La alarma Azure de copia Files puede avisar que la
  sincronización está atrasada, porque la Function está detenida.

## Recursos conservados

En AWS permanecen ALB y listeners, certificado ACM, VPC y seguridad, ASG sin
instancias, RDS y los discos de los routers, ECR, Secrets Manager, CloudWatch y
SNS. El CNAME externo de `andeslog-erp.wimiline.com` apunta al perfil persistente
de Traffic Manager, que apunta al ALB. La copia regional de backups RDS se
conserva en Oregon conforme a su retención. El ERP no responde operativamente
porque no tiene destinos activos; es esperable que Traffic Manager indique el
destino como degradado durante la pausa.

En Azure permanecen el VPN Gateway, IP públicas, redes, DNS Private Resolver,
zonas DNS, Private Endpoints, cuenta y share principal `andeslog`, copia en
Mexico Central, cuentas de Blob, plan Flex, Function detenida, identidades y
monitoreo. La copia regional no se actualiza mientras la Function está detenida.
El gateway, el resolver, los Private Endpoints, el almacenamiento, las IP y
los discos conservados pueden generar cargos.

## Comandos posteriores

```powershell
# Comprobar el plan de reactivación sin modificar recursos.
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\reanudar-conservado.ps1 -NotificationEmail "correo@example.com" -PlanOnly

# Reactivar el laboratorio conservado.
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\reanudar-conservado.ps1 -NotificationEmail "correo@example.com"

# Solicitar una nueva pausa conservadora en el futuro.
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\pausar-conservado.ps1 -NotificationEmail "correo@example.com"
```

Se requieren sesiones vigentes de la misma cuenta AWS, suscripción Azure y
organización HCP. Si falta el archivo local, los scripts recuperan los valores
no secretos desde HCP; el correo debe indicarse por parámetro. Ambos scripts
pasaron su comprobación `-PlanOnly`, y la recuperación de configuración desde
HCP se verificó. Aún falta probar el ciclo completo desde un clon limpio. Si se
recrea una VM se necesitará registrar el nuevo router y aprobar de nuevo su
ruta. Si se recrea el ALB, hay que sincronizar su destino con Traffic Manager;
el CNAME del propietario no cambia mientras se conserve el perfil.
