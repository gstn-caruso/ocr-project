# Mesa OCR

Editor local de PDF con zonas editables y exportación a Markdown.

## Abrir el editor

En Linux, necesitás Ruby con Bundler, Poppler, FFmpeg, Tesseract y al menos un idioma de OCR instalado. La instalación descarga las gemas y el modelo de layout. Después el procesamiento es local.

```bash
./bin/setup
./bin/ocr-editor
```

El comando abre la ventana de proyectos en modo aplicación de Chrome o Chromium, si están instalados. También podés entrar en [127.0.0.1:4567](http://127.0.0.1:4567) con el navegador.

## Trabajar con un PDF

1. En **Proyectos**, abrí un PDF nuevo o continuá uno de la grilla.
2. Usá **Detectar página** para la página actual o **Detectar todo el PDF** para procesar las páginas pendientes. Durante la detección del libro, la página visible tiene prioridad.
3. Ajustá los recuadros, sus categorías y el orden. **Marcar como revisada** confirma una página para exportarla. Podés guardar una página revisada como ejemplo y aplicar los ejemplos a las detecciones pendientes de revisión.
4. En **Exportar .md**, elegí el idioma y las categorías a omitir. La exportación recupera el texto disponible en el PDF o hace OCR por zona con Tesseract. Conserva las transcripciones que guardaste a mano y el orden aprobado.

El editor guarda el PDF, las marcas y la última página abierta en `projects/`. Cada exportación tiene su propia carpeta bajo `projects/<proyecto>/exports/`. Si el Markdown contiene figuras o fórmulas recortadas, conservá su carpeta `assets/` al mover el archivo.
