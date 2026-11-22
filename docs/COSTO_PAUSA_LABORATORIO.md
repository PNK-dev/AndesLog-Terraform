# Costo de la pausa conservadora del laboratorio

La pausa conserva el balanceador y su DNS, el gateway de Azure, los datos y otros recursos. No equivale a una baja total ni detiene todos los cargos. La estimación siguiente es una referencia parcial de precios públicos, no una factura ni una garantía de consumo de créditos. Corte de configuración consultada: 15 de noviembre de 2026.

| Recurso conservado | Supuesto de referencia | Costo aproximado |
| --- | --- | ---: |
| ALB AWS en `us-east-1` | USD 0.0225/h de cargo base, sin LCU | USD 16.43/mes |
| Azure VPN Gateway `VpnGw1AZ` en Chile Central | USD 0.21/h; precio retail consultado en noviembre | USD 153.30/mes |
| Azure DNS Private Resolver, endpoint de entrada | Referencia publicada utilizada en el presupuesto del proyecto; confirmar tarifa contratada y región | USD 180/mes |
| **Subtotal parcial** | 730 horas al mes | **USD 349.73/mes**, antes de otros cargos |

Este subtotal supone que los tres recursos están activos durante todo el mes; si se conservan menos horas, el costo base se reduce proporcionalmente. No incluye LCU del ALB, Private Endpoints, direcciones IP, discos, RDS detenido y sus backups, Azure Files y Blob, operaciones, tráfico, monitoreo, impuestos ni descuentos académicos. El importe real depende de las tarifas vigentes y de la facturación de cada cuenta. El presupuesto completo de referencia, con supuestos distintos de producción, está en `PRESUPUESTO_PRODUCCION.md`.

AWS reinicia automáticamente RDS hasta siete días después de cada detención. Consulta `AutomaticRestartTime` de la instancia `andeslog-lab-postgres` para conocer la fecha correspondiente a la pausa actual. Tras reiniciarse también vuelve a generar cargos de cómputo.

Para comprobar el gasto real consulta **Billing and Cost Management → Cost Explorer** en AWS y **Cost Management → Cost analysis** en Azure, filtrando por suscripción, fechas y servicio. Las cifras académicas, límites o créditos dependen de la cuenta; la estimación no determina si quedará saldo disponible.

Fuentes: [precio de Elastic Load Balancing](https://aws.amazon.com/elasticloadbalancing/pricing/), [precio de Azure VPN Gateway](https://azure.microsoft.com/pricing/details/vpn-gateway/), [precio de Azure DNS](https://azure.microsoft.com/pricing/details/dns/), [reinicio automático de RDS detenido](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/USER_StopInstance.html).
