# Topología definida de AndesLog — 18/11/2026

[Diagrama SVG ampliable](TOPOLOGIA_FINAL_2026-11-18.svg) · [PNG de alta resolución](TOPOLOGIA_FINAL_2026-11-18.png)

El diagrama representa la receta de `scripts/iniciar.ps1` y sus valores de laboratorio, no certifica que los recursos estén desplegados. Las IP privadas mostradas son valores configurados; no se inventan IP públicas ni direcciones Tailscale `100.x`.

## Cinco flujos

1. El navegador resuelve el CNAME externo y Traffic Manager. Después conecta por HTTPS al ALB de AWS. Traffic Manager ofrece DNS y sondeo de readiness; no hace de proxy web.
2. El usuario Windows se autentica con Entra mediante Azure VPN Client. Usa DNS privado y accede a Azure Files por SMB con autenticación propia del servicio.
3. Los routers AWS y Azure ofrecen un camino Tailscale acotado a TCP 445 del Private Endpoint de Files. Este camino es independiente de los eventos de negocio del ERP.
4. ERP y worker en AWS guardan cambios y outbox en PostgreSQL. El worker envía el evento firmado por HTTPS a Azure Function, que escribe en Blob privado mediante identidad administrada.
5. Un temporizador de la Function lee Files primario y copia a Files DR por FileREST privado con OAuth. Los peerings unen las redes de Chile, West US 2 y Mexico Central. La promoción de la copia regional sigue siendo manual.

## Redundancia representada

- AWS: ALB, subredes de aplicación y RDS repartidos en dos AZ. El ASG usa dos nodos iniciales en total y un máximo de tres; no son dos nodos por zona. Hay un NAT y un router por AZ. RDS Multi-AZ tiene primario y standby, no dos bases de lectura independientes.
- Azure: VPN Gateway `VpnGw1AZ` activo-activo con IP Standard zonales; almacenamiento ZRS; Function Flex con balanceo zonal y dos instancias HTTP always-ready. Router A no fija zona; B fija zona 1 y C zona 2. El diagrama no afirma que haya un router en cada una de tres zonas.
- En Function Flex, `maximum_instance_count = 3` limita las instancias bajo demanda por grupo de escalado; no es un techo global que incluya las dos instancias HTTP always-ready. Consulta la [documentación oficial de Flex Consumption](https://learn.microsoft.com/en-us/azure/azure-functions/flex-consumption-plan).
- Recuperación: copias regionales RDS en Oregon y Files DR en Mexico Central. El despliegue ordinario no mantiene un ERP regional activo ni conmuta automáticamente todos los servicios frente a una caída regional.

Los módulos opcionales se identifican al pie de la imagen. S3 no estuvo activo en la sesión del 18/11/2026. La VPN Site-to-Site administrada, CloudFront/WAF, BackupAudit/Event Grid, ERP regional y gateway P2S secundario no se dibujan como recursos del inicio ordinario.

## Fuentes del repositorio

- `scripts/iniciar.ps1`, `scripts/lab.ps1`: opciones y fases efectivas de arranque.
- `environments/lab/aws/main.tf`: subredes, ALB, ASG, RDS, NAT y servicios de soporte.
- `environments/lab/aws/tailscale.tf`, `tailscale_ha.tf`, `regional_backup.tf`: routers, supervisión de rutas y copias regionales.
- `environments/lab/azure/main.tf`, `remote_access.tf`, `tailscale.tf`: red corporativa, P2S, DNS, Files y routers.
- `environments/lab/azure/erp_integration.tf`, `files_dr.tf`, `files_dr_sync.tf`: Function, Blob, peerings y copia de archivos.
- `environments/edge/azure/main.tf`: Traffic Manager y sondeo HTTPS dedicado.

## Regeneración local

Con Python y Pillow instalados:

```powershell
python .\scripts\generate-topology.py
```

El generador conserva el diseño y produce SVG y PNG. No consulta las nubes ni usa credenciales. Antes de cambiar el diagrama, confirma que sus valores coincidan con los módulos y opciones de arranque vigentes.
