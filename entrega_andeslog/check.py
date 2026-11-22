from docx import Document
from pathlib import Path
import sys
sys.stdout.reconfigure(encoding='utf-8')
d=Document(r'entrega_andeslog\AndesLog_Informe_plantilla_original.docx')
for p in d.paragraphs:
 if p.style and p.style.name in ('Heading 1','Heading 2'): print(p.style.name,p.text)
for p in d.paragraphs:
 if any(x in p.text for x in ('fictici','académic','laboratorio','[ Insertar','Debe ','Ejemplo:','Indicar:','Para generar')): print('REVISAR',p.text)
print('TABLAS',len(d.tables),'COMENTARIOS',len(d.comments))
for t in d.tables: print(len(t.columns),len(t.rows),[c.text[:30] for c in t.rows[0].cells])
