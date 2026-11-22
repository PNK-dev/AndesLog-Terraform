from pathlib import Path
p=Path.cwd().parent/'Grand Finale'/'Guion_Video_AndesLog_10min.md'
s=p.read_text(encoding='utf-8-sig')
s=s.replace('las dos VM de Tailscale','los routers Tailscale').replace('Tailscale conecta dos routers para una prueba SMB limitada','Tailscale conecta routers de ambas nubes para una prueba SMB limitada').replace('y el enlace tiene un router por nube, sin conmutación automática','; se probaron fallas individuales de routers y una conmutación de rutas AWS en aproximadamente 40 segundos, sin demostrar acceso autenticado a archivos').replace('290 sondas correctas y la flota tardó 324,3 segundos','300 sondas sin falla y el reemplazo se observó en 335 segundos').replace('p95 de 224 milisegundos','p95 de aproximadamente 264 milisegundos').replace('y añadir redundancia al enlace Tailscale','y ampliar las pruebas de la ruta redundante Tailscale')
s=s.replace('El nombre de dominio apunta al balanceador de AWS','El nombre de dominio resuelve a través de Traffic Manager hacia el balanceador de AWS')
s=s.replace('el último corte el entorno estaba', 'el último registro el entorno estaba')
s=s.replace('vbjoemiguel@gmail.com','correo-operador@example.com')
s=s.replace('Si tienes capturas verificables del ensayo, muéstralas con su fecha.','Si tienes capturas verificables del ensayo, muéstralas con su fecha. Las cifras se refieren al ensayo de la documentación de resiliencia del 10/11; no las presentes como resultados de otra prueba.')
s += '\n## Nota de coherencia para la grabación\n\nLa configuración más reciente documenta dos routers AWS y tres routers Azure; el diagrama anterior de Grand Finale y el Excel aún muestran la versión sin alta disponibilidad. No los uses en el video hasta corregirlos. El punto DNS de Traffic Manager mantiene un único destino ERP activo. La alarma por correo fue simulada. Las métricas y fallas históricas deben mostrarse con su fecha y no sustituyen una demostración actual.\n'
Path('entrega_andeslog/Guion_Demostracion_AndesLog_10min.md').write_text(s,encoding='utf-8')
print('Guion listo')
