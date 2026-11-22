# Prueba controlada de autoescalado

Desde la raiz de Terraform, con la infraestructura activa, las sesiones vigentes
y el ERP accesible:

```powershell
.\scripts\test-autoscaling.ps1 -Execute
```

La prueba usa la politica existente `ASGAverageCPUUtilization` con objetivo de
60%. Genera CPU sintetica real en los dos nodos iniciales mediante SSM, limitada
a 85% de sus vCPU. Espera que la alarma administrada por Auto Scaling aumente
la capacidad de dos a tres y que el nuevo nodo este sano en el ALB. Despues
detiene la carga y espera el retorno automatico a dos nodos en dos zonas.
No cambia la politica, los limites, el estado de las alarmas ni la capacidad
deseada. La observación predeterminada permite hasta 37 minutos y el límite configurable es 40 minutos; el nodo adicional genera consumo
mientras exista. La monitorizacion detallada del EC2 publica CPU cada minuto.

Es una demostracion del mecanismo de escalado por CPU. **No mide cuantos
usuarios ni peticiones HTTP admite el ERP.** Para medir trafico del ERP utiliza
por separado `scripts/load-test.ps1` y conserva sus resultados.

## Condiciones y resultado

- El ASG debe iniciar estable: minimo y deseado iguales (al menos dos), maximo
  igual a deseado mas uno y no mayor a cuatro; todos sus nodos sanos en dos AZ.
- La politica debe conservar el objetivo de CPU al 60% y permitir scale-in.
  Los nodos iniciales deben tener SSM Online y detailed monitoring activado.
- Durante la prueba se consulta `/api/health/ready` una vez por segundo desde
  un proceso independiente. Una respuesta incorrecta detiene la prueba y la
  carga. Esta sonda comprueba tambien la disponibilidad de PostgreSQL.
- El exito exige actividades `Successful` causadas por las alarmas reales de
  esta politica durante la ventana de la prueba, un nuevo target sano y retorno
  automatico a la capacidad inicial. Un cambio manual de capacidad no cuenta.
- El informe JSON queda en `.lab-runtime/andeslog-asg-probe-*/result.json`;
  contiene instancias, AZ, actividad de la politica, CPU, sondeos y resultado.

## Parada y errores

La carga corre en un servicio systemd transitorio distinto por ejecucion. Tiene
un limite remoto de 12 minutos por defecto y `KillMode=control-group`, que
elimina tambien sus procesos hijos. El bloque `finally` solicita ademas detener
ese servicio; si se pierde la terminal o la conexion, el limite remoto sigue
vigente. No se escriben datos empresariales ni se instala software en los nodos.

La espera de reducción incluye la evaluación sostenida de la alarma Low y el
drenaje de conexiones del ALB, configurado en 300 segundos. El plazo de
observación no mantiene la carga activa: se detiene al verificar el tercer
destino sano, o al vencer su límite remoto. No se acorta el drenaje para hacer
pasar la prueba.

Si falla readiness, falta autorizacion o vence un plazo, se guarda el diagnostico
y no se declara exito. La prueba no fuerza una reduccion manual: revisa el ASG
en EC2 > Auto Scaling groups > Activity y verifica que la politica lo devuelva
al minimo despues de terminar la carga. No dejes un nodo adicional sin revisar;
si decides dar de baja toda la arquitectura, utiliza el comando habitual de
baja del proyecto. Una reduccion manual posterior es limpieza, no evidencia de
que la politica funciono.

## Evidencia en AWS

1. EC2 > Auto Scaling groups > `andeslog-lab-web-asg` > Automatic scaling:
   politica de CPU 60%, minimo/deseado/maximo antes de comenzar.
2. Monitoring: CPU media, `GroupDesiredCapacity` y `GroupInServiceInstances`
   durante la misma ventana temporal (selecciona periodo de un minuto).
3. Activity: las dos acciones exitosas con sus causas de alarma High y Low.
4. EC2 > Target Groups > grupo web > Targets: tercer nodo `healthy` al crecer;
   despues, dos nodos sanos en dos zonas. El informe guarda estas observaciones
   para no depender de capturar justo el momento.

Pruebas locales de los criterios y limites, sin nube:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\tests\test-autoscaling.ps1
```

Referencias oficiales: [Target tracking y alarmas administradas](https://docs.aws.amazon.com/autoscaling/ec2/userguide/as-scaling-target-tracking.html),
[tiempo de calentamiento](https://docs.aws.amazon.com/autoscaling/ec2/userguide/ec2-auto-scaling-default-instance-warmup.html),
[estados de SSM Run Command](https://docs.aws.amazon.com/systems-manager/latest/userguide/monitor-commands.html).
