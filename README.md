# Mesa OCR

PWA local para editar zonas de un PDF y exportarlas a Markdown. La aplicación usa Rails 8.1, SQLite y Active Storage.

## Abrir e instalar la PWA

En Linux necesitás Ruby, Bundler 4, Poppler, FFmpeg y Tesseract 4 o posterior. El entorno de referencia usa Ruby 4.0.7. La instalación descarga las gemas, el modelo de detección y los modelos de OCR que falten para español, inglés, portugués, francés, alemán e italiano. Los idiomas adicionales instalados en Tesseract también aparecen en el editor.

```bash
bin/setup
bin/ocr-editor
```

El lanzador abre [127.0.0.1:4567](http://127.0.0.1:4567) en el navegador. En Chrome o Chromium, usá **Instalar Mesa OCR** o la opción de instalación del navegador. La PWA instalada abre en su propia ventana. Para dejar el servidor en la terminal, ejecutá `OCR_NO_WINDOW=1 bin/ocr-editor`.

Podés trabajar sin Internet con el servidor local en ejecución. Si el servidor está apagado, la PWA muestra cómo volver a iniciarlo.

## Trabajar con un PDF

1. En **Proyectos**, abrí un PDF nuevo o continuá uno de la grilla.
2. Usá **Detectar página** para la página actual o **Detectar todo el PDF** para procesar las páginas pendientes. La página visible tiene prioridad. Podés pausar, reanudar o cancelar la cola.
3. Ajustá los recuadros, sus categorías y el orden. **Marcar como revisada** confirma una página para exportarla. Podés guardar una página revisada como ejemplo y aplicar los ejemplos a las detecciones pendientes de revisión.
4. En **Exportar .md**, elegí **Todo el PDF** o **Elegir páginas**. Podés combinar páginas y rangos, por ejemplo, `2, 5-8, 12`. Si quedan páginas seleccionadas sin revisar, confirmá su aprobación en el aviso. El editor detecta las zonas que falten, aprovecha el texto digital y usa OCR donde hace falta. Podés elegir el idioma, marcar las categorías que quieras incluir o pedir OCR desde la imagen en todas las zonas de texto. La exportación conserva las transcripciones manuales y el orden aprobado.

## Datos locales

`bin/setup` prepara SQLite e importa los proyectos de la versión anterior que encuentre en `projects/`. Conserva el PDF, la última página visitada, las marcas, las transcripciones, los ejemplos, la cola y las exportaciones existentes. La importación se puede repetir con `bin/rails ocr:import_legacy`. Cada PDF se identifica por su huella SHA-256 y su estado se importa una sola vez.

Los datos quedan en `projects/` o en la carpeta indicada por `OCR_DATA_DIR`. Cada exportación tiene su propia carpeta bajo `projects/<proyecto>/exports/`. Si el Markdown incluye figuras o fórmulas, conservá su carpeta `assets/` al moverlo.

## Desarrollo

```bash
bin/rails test
bin/rails zeitwerk:check
```
