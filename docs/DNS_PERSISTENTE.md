# Entrada DNS persistente del ERP

El subdominio `andeslog-erp.wimiline.com` es administrado por un tercero. Su
CNAME apunta una sola vez a `andeslog-erp-13fdbba3.trafficmanager.net`. El
registro CNAME adicional de validación de ACM debe mantenerse. El nombre visible
en el navegador continúa siendo `andeslog-erp.wimiline.com`; cada ALB que
atienda esa dirección necesita un certificado válido para ese nombre.

El perfil Azure Traffic Manager y su grupo `andeslog-edge-rg` viven en el root
`environments/edge/azure` y el workspace HCP `andeslog-edge-azure-fdd833d2`, separado de
los roots del laboratorio. `detener.ps1` conserva esta entrada salvo que se indique `-IncluirDNS`. El perfil y
sus comprobaciones pueden seguir generando cargos, aunque el ERP esté detenido.
Eliminar el perfil puede liberar su nombre y obligar a cambiar el CNAME de nuevo.

En la última baja total el perfil se eliminó; el CNAME externo puede seguir apuntando al nombre liberado. Un tercero podría reclamar ese nombre: el propietario debe desactivar o supervisar el CNAME mientras no esté controlado. En la próxima recreación, `iniciar.ps1` lee el CNAME y verifica que el nombre esté libre antes de iniciar; crea el perfil al final, con el ALB nuevo. La disponibilidad no está garantizada y esta ruta nueva solo tiene pruebas locales simuladas.

Después de crear o reemplazar el ALB, `lab.ps1` llama a
`scripts/sincronizar-dns.ps1` antes de comprobar la URL pública. El script lee
el ALB desde el estado AWS y el nombre del perfil desde el estado HCP; detiene
el proceso si cambian la suscripción o el dominio o si la entrada está en
recuperación. Revisa un plan guardado y solo admite crear la entrada inicial o
cambiar el destino del endpoint principal; no admite reemplazos ni borrados.

Para revisar o sincronizar explícitamente desde un clon autenticado:

```powershell
$env:TF_CLOUD_ORGANIZATION = 'AndesLog'
.\scripts\sincronizar-dns.ps1 -PlanOnly
.\scripts\sincronizar-dns.ps1
```

El workspace HCP debe usar ejecución **Local**. Para una organización distinta
se debe crear o inicializar su workspace y elegir un nombre disponible; el
propietario del dominio debe entonces apuntar el CNAME al nuevo perfil. Nunca se
deben guardar credenciales en el repositorio. La dirección del CNAME por sí sola
no garantiza que exista un segundo ERP recuperable.

El ALB tiene una sonda HTTPS separada en el puerto 8443. Su regla solo reenvía
`GET /api/health/ready` para el host del ERP; otras rutas o métodos devuelven
404. La sonda está accesible públicamente porque las comprobaciones de Traffic
Manager provienen de múltiples direcciones globales. El acceso a la aplicación
por 443 conserva su restricción de red independiente. La respuesta de readiness
expone únicamente el estado del servicio y la base, no credenciales. La sonda
devuelve 503 mientras el ERP o su base estén detenidos.

La configuración implementa por ahora un **cambio regional manual y exclusivo**:
el destino secundario permanece deshabilitado. Antes de usar el modo de
recuperación hay que aislar las escrituras en el primario, promover la base DR y
verificar escrituras en ella. La conmutación de vuelta requiere reconciliar los
datos; cambiar solo el DNS puede causar escrituras divergentes. Esas operaciones
no están automatizadas ni probadas de extremo a extremo todavía. Las banderas
de Terraform son declaraciones del operador, no mecanismos que ejecuten el
aislamiento o la promoción.

Traffic Manager usa caché DNS; el cambio no es instantáneo ni mueve conexiones
ya establecidas. Si todos los destinos habilitados aparecen degradados, Azure
puede devolver igualmente sus nombres. Su sonda HTTPS comprueba la respuesta,
pero no valida el certificado; se debe probar TLS por separado desde un cliente.

Referencias: [monitorización de Traffic Manager](https://learn.microsoft.com/en-us/azure/traffic-manager/traffic-manager-monitoring),
[método de prioridad](https://learn.microsoft.com/en-us/azure/traffic-manager/traffic-manager-routing-methods)
y [estado local con HCP Terraform](https://developer.hashicorp.com/terraform/cloud-docs/workspaces/state).
