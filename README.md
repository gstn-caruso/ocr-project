# Mesa OCR

Mesa OCR convierte libros, apuntes y otros documentos PDF en Markdown editable. Detecta zonas de texto, títulos, tablas y figuras, y te deja corregir qué se lee y en qué orden antes de exportar. GLM-OCR reconoce el texto directamente desde la imagen de cada zona.

Los PDF se procesan en tu equipo. La aplicación se abre en el navegador como una PWA local y adapta los colores de la interfaz al modo claro u oscuro del sistema.

## Arranque con Docker Compose en Linux

```bash
docker compose up -d --build --wait
```

El editor abre en [127.0.0.1:4567](http://127.0.0.1:4567) y el [panel de administración](http://127.0.0.1:4567/admin) muestra la cola, los workers y el progreso de los trabajos. Compose prepara SQLite y los modelos antes de iniciar el editor y Sidekiq. Redis usa un volumen persistente y un socket privado.

El panel se puede usar en español o inglés. Sus textos y los estados de los trabajos usan los catálogos de Rails I18n.

El editor y Sidekiq comparten `projects/`, por lo que Compose abre los proyectos de la instalación local. Podés elegir otro directorio con `OCR_DATA_DIR` o cambiar el puerto con `OCR_PORT`. Si tu usuario tiene otros identificadores, pasá `OCR_UID` y `OCR_GID` al ejecutar Compose. Usá una sola instalación por directorio de datos.

El reconocimiento usa el Ollama del equipo en `127.0.0.1:11434` con el modelo local `glm-ocr:q8_0`. Instalalo con `ollama pull glm-ocr:q8_0`. Si el modelo no está disponible o no logra leer una zona, se usa Tesseract como respaldo.

## Instalación local sin Docker

Necesitás Git, Ruby (4.0.7 en el entorno de referencia), Bundler 4, `curl`, Poppler (`pdfinfo` y `pdftoppm`), FFmpeg y Tesseract 4 o posterior. Para la cola de Sidekiq instalá Redis 7+ o Valkey 7.2+ con sus herramientas de línea de comandos.

```bash
git clone https://github.com/gstn-caruso/ocr-project.git
cd ocr-project
bin/setup
bin/ocr-editor
```

`bin/setup` prepara SQLite y descarga las gemas, el modelo de detección y los modelos de OCR que falten para español, inglés, portugués, francés, alemán e italiano. El editor también ofrece los idiomas que tengas instalados en Tesseract.

El lanzador abre el editor en [127.0.0.1:4567](http://127.0.0.1:4567). En Chrome o Chromium, usá **Instalar Mesa OCR** para abrirla en su propia ventana. Después de la instalación inicial podés trabajar sin Internet con el servidor local en ejecución. Para iniciar el servidor en primer plano, ejecutá `OCR_NO_WINDOW=1 bin/ocr-editor`.

El lanzador inicia Sidekiq y una instancia privada de Redis o Valkey en el directorio de datos. Si ya tenés una instancia para la cola, podés conectarla con `REDIS_URL`. El progreso y los resultados de OCR y exportación se consultan desde Mesa OCR.

## Trabajar con un PDF

1. En **Proyectos**, elegí **Abrir PDF** o retomá un proyecto guardado. El panel de la izquierda permite seleccionar y filtrar las páginas.
2. Usá **Detectar página** para analizar la página visible o **Detectar todo el PDF** para procesar las pendientes. La página que estás viendo tiene prioridad en la cola, que podés pausar, reanudar o cancelar.
3. Revisá los recuadros numerados en el visor. Usá **Dibujar zona** para agregar uno y el panel **Zonas** para cambiar su categoría, moverlo en el orden de lectura o guardar una transcripción manual. **Rehacer OCR** encola una lectura con GLM-OCR y carga el resultado como borrador.
4. Elegí **Marcar como revisada** para confirmar la página y pasar a la siguiente pendiente.
5. Usá **Exportar .md** para encolar un Markdown del PDF completo o de una selección de páginas. Podés combinar páginas y rangos, por ejemplo, `2, 5-8, 12`. Elegí las categorías que quieras incluir y el idioma para Tesseract. En **Exportaciones** podés seguir el progreso y descargar el archivo.

Sobre la vista previa, girá la rueda para cambiar el zoom alrededor del cursor. Usá **Mayús + rueda** para desplazarte cuando la página está ampliada. La barra del visor también permite elegir un porcentaje o ajustar la vista a la página o al ancho.

Activá **Doble página** para ver dos páginas consecutivas juntas. Hacé clic sobre una página o su número para editarla. Las flechas cambian de par y el zoom se aplica a las dos páginas.

En pantallas anchas, arrastrá los separadores junto a **Páginas** y **Zonas** para cambiar el ancho de los paneles. También podés enfocarlos con el teclado y usar las flechas. El navegador guarda los tamaños. Hacé doble clic en un separador o presioná **Enter** para restablecerlo.

### Orden de lectura y exportación

Mesa OCR numera las zonas de cada columna de arriba abajo antes de pasar a la columna de la derecha. Un título que cruza las columnas inicia una nueva sección. Las notas al pie que pertenecen a una columna se leen con ella. Los fragmentos del pie de página se leen juntos al final, incluido el número de página cuando aparece abajo. Si ajustás el orden en **Zonas**, tu orden tiene prioridad. Las páginas marcadas como revisadas conservan el orden que aprobaste.

Si la selección incluye páginas pendientes, la app te pide confirmar su aprobación para exportar y detecta las zonas que falten. Cada exportación respeta el orden de lectura aprobado y vuelve a reconocer el texto de los recortes con GLM-OCR, incluso si hay texto incorporado al PDF o transcripciones guardadas. Si incluye figuras o fórmulas, mové la carpeta `assets/` junto con el archivo `.md` para conservar las imágenes.

### Comparar con Ollama

Al exportar podés activar **Comparar la lectura de GLM-OCR con Tesseract**. El Markdown conserva la lectura de GLM-OCR cuando está disponible. **Administración** muestra las páginas con discrepancias. **Exportaciones** informa si se usó Tesseract como respaldo.

Con Ollama ejecutándose en `127.0.0.1:11434`, instalá Qwen con `ollama pull qwen3.5:4b` o el modelo especializado con `ollama pull glm-ocr:q8_0`. Seleccioná una zona de texto, título o código, elegí el modelo y usá **Comparar con Ollama** para ver ambas lecturas sobre el mismo recorte. **Usar texto de Ollama** lo carga como borrador para que puedas revisarlo y guardarlo.

GLM-OCR es también el modelo inicial de **Comparar con Ollama**. `OCR_OLLAMA_MODEL` permite agregar otro modelo de visión instalado a ese selector. Usá el nombre completo que aparece en `ollama list`, incluida la etiqueta.

## Datos locales

Los PDF, las marcas, las transcripciones y las exportaciones se guardan en `projects/` o en la carpeta indicada por `OCR_DATA_DIR`. Cada exportación tiene su propia subcarpeta en `projects/<proyecto>/exports/`.

Si venís de una versión anterior, `bin/setup` importa los proyectos existentes junto con su estado y sus exportaciones. También podés ejecutar `bin/rails ocr:import_legacy`. La importación identifica cada PDF por su huella SHA-256 para evitar duplicados.

## Desarrollo

La aplicación usa Rails 8.1, SQLite y Active Storage. Después de correr `bin/setup`, podés ejecutar las pruebas y verificar la carga del código.

```bash
bin/rails test
bin/rails zeitwerk:check
```

La interfaz usa Spectrum CSS 2 con HTML nativo y Stimulus. Rails sirve los estilos incluidos en el repositorio. Las versiones de los paquetes de Adobe figuran en `app/assets/stylesheets/spectrum.css`. El icono de las casillas proviene de `@spectrum-css/ui-icons` 1.1.2 y comparte la licencia en `licenses/spectrum-css.txt`. [Spectrum CSS](https://github.com/adobe/spectrum-css)

### Commits y versiones

Activá el hook local una vez por clon. GitHub Actions también valida los commits y el título de cada pull request hacia `main`.

```bash
git config --local core.hooksPath .githooks
git commit -m "fix(ocr): corrige el orden de lectura"
```

El formato es `tipo(alcance): descripción`, con alcance opcional. `fix` y `perf` incrementan el parche, `feat` incrementa la versión menor y `!` o un pie `BREAKING CHANGE:` incrementan la mayor. Otros tipos, como `docs`, `test` y `chore`, se incluyen en el historial y esperan a la siguiente publicación. Si entran varios cambios juntos en `main`, se aplica el incremento más alto. [Conventional Commits](https://www.conventionalcommits.org/es/v1.0.0/), [SemVer](https://semver.org/lang/es/)

GitHub Actions publica la versión de [`VERSION`](VERSION) como primera etiqueta. En los siguientes pushes a `main`, si hay cambios que requieren una publicación, actualiza ese archivo, crea una etiqueta `vX.Y.Z` en el mismo commit y publica las notas en GitHub Releases.

`VERSION` se incluye en la imagen de Docker y se usa en Rails, el panel de administración, `/api/health`, el manifiesto, el caché de la PWA y `bin/ocr-editor --version`.
