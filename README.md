# Mesa OCR

Mesa OCR convierte libros, apuntes y otros documentos PDF en Markdown editable. Detecta zonas de texto, títulos, tablas y figuras, y te deja corregir qué se lee y en qué orden antes de exportar. Aprovecha el texto incorporado al PDF y usa Tesseract para reconocer el de las páginas escaneadas.

Los PDF se procesan en tu equipo. La aplicación se abre en el navegador como una PWA local y adapta los colores de la interfaz al modo claro u oscuro del sistema.

## Instalación en Linux

Necesitás Git, Ruby (4.0.7 en el entorno de referencia), Bundler 4, `curl`, Poppler (`pdfinfo`, `pdftoppm` y `pdftotext`), FFmpeg y Tesseract 4 o posterior.

```bash
git clone https://github.com/gstn-caruso/ocr-project.git
cd ocr-project
bin/setup
bin/ocr-editor
```

`bin/setup` prepara SQLite y descarga las gemas, el modelo de detección y los modelos de OCR que falten para español, inglés, portugués, francés, alemán e italiano. El editor también ofrece los idiomas que tengas instalados en Tesseract.

El lanzador abre el editor en [127.0.0.1:4567](http://127.0.0.1:4567). En Chrome o Chromium, usá **Instalar Mesa OCR** para abrirla en su propia ventana. Después de la instalación inicial podés trabajar sin Internet con el servidor local en ejecución. Para iniciar el servidor en primer plano, ejecutá `OCR_NO_WINDOW=1 bin/ocr-editor`.

## Trabajar con un PDF

1. En **Proyectos**, elegí **Abrir PDF** o retomá un proyecto guardado. El panel de la izquierda permite seleccionar y filtrar las páginas.
2. Usá **Detectar página** para analizar la página visible o **Detectar todo el PDF** para procesar las pendientes. La página que estás viendo tiene prioridad en la cola, que podés pausar, reanudar o cancelar.
3. Revisá los recuadros numerados en el visor. Usá **Dibujar zona** para agregar uno y el panel **Zonas** para cambiar su categoría, moverlo en el orden de lectura o guardar una transcripción manual.
4. Elegí **Marcar como revisada** para confirmar la página. Si otras páginas tienen una estructura similar, podés guardar esta como ejemplo y aplicar los ejemplos para sugerir categorías.
5. Usá **Exportar .md** para generar un solo Markdown del PDF completo o de una selección de páginas. Podés combinar páginas y rangos, por ejemplo, `2, 5-8, 12`. Elegí el idioma del OCR y las categorías que quieras incluir. **Hacer OCR desde la imagen** fuerza el reconocimiento incluso si el PDF trae texto digital.

### Orden de lectura y exportación

Cuando encuentra columnas en paralelo, Mesa OCR propone leer cada columna completa de arriba abajo antes de pasar a la siguiente, de izquierda a derecha. Los números sobre el PDF muestran el orden de lectura. Si lo ajustás en **Zonas**, tu orden tiene prioridad.

Si la selección incluye páginas pendientes, la app te pide confirmar su aprobación para exportar y detecta las zonas que falten. El Markdown respeta el orden aprobado y usa las transcripciones que guardaste. Si incluye figuras o fórmulas, mové la carpeta `assets/` junto con el archivo `.md` para conservar las imágenes.

## Datos locales

Los PDF, las marcas, las transcripciones y las exportaciones se guardan en `projects/` o en la carpeta indicada por `OCR_DATA_DIR`. Cada exportación tiene su propia subcarpeta en `projects/<proyecto>/exports/`.

Si venís de una versión anterior, `bin/setup` importa los proyectos existentes junto con su estado y sus exportaciones. También podés ejecutar `bin/rails ocr:import_legacy`. La importación identifica cada PDF por su huella SHA-256 para evitar duplicados.

## Desarrollo

La aplicación usa Rails 8.1, SQLite y Active Storage. Después de correr `bin/setup`, podés ejecutar las pruebas y verificar la carga del código.

```bash
bin/rails test
bin/rails zeitwerk:check
```
