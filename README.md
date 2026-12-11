# Mesa OCR

Editor local para convertir PDF en Markdown editable. Detectá las zonas de una página escaneada, corregí sus categorías y su orden de lectura, y descargá un ZIP con el texto y los recortes de figuras y fórmulas.

![Mesa OCR en modo oscuro con una página de dos columnas, zonas numeradas y el panel de transcripción](./docs/images/editor.png)

## Instalación

### Docker Compose en Linux

```bash
git clone https://github.com/gstn-caruso/ocr-project.git
cd ocr-project
docker compose up -d --build --wait
```

Abrí [Mesa OCR en 127.0.0.1:4567](http://127.0.0.1:4567). En el primer arranque, Compose descarga el detector y los datos de idioma de Tesseract que falten, prepara las bases SQLite e inicia Rails y el worker de Solid Queue.

Para actualizar, ejecutá el mismo comando de Compose desde el repositorio actualizado. Podés confirmar la versión del servidor en [`/api/health`](http://127.0.0.1:4567/api/health).

### Instalación local sin Docker

En Linux, necesitás Git, Ruby 4.0, Bundler 4, `curl`, Poppler (`pdfinfo` y `pdftoppm`), FFmpeg, Tesseract 4 o posterior, `sha256sum` y `flock`.

```bash
git clone https://github.com/gstn-caruso/ocr-project.git
cd ocr-project
bin/setup
bin/ocr-editor
```

`bin/setup` instala las gemas, prepara las bases SQLite y descarga el detector y los modelos de Tesseract que falten para español, inglés, portugués, francés, alemán e italiano. El lanzador abre el editor e inicia el worker de Solid Queue en segundo plano. Usá `OCR_NO_WINDOW=1 bin/ocr-editor` para iniciar Rails en primer plano.

Con cualquiera de las dos instalaciones, Chrome o Chromium ofrecen **Instalar Mesa OCR** para abrir la aplicación en su propia ventana. Con los modelos descargados y el servidor local en ejecución, podés trabajar sin conexión a Internet con Tesseract u Ollama local.

## Del PDF al ZIP

1. **Abrí el PDF.** Elegí **Abrir PDF** en la biblioteca de proyectos. Al volver a un proyecto, retomás la última página visitada.
2. **Detectá las zonas.** Usá **Detectar página** para analizar la página visible o **Detectar todo el PDF** para procesar las pendientes. La página visible tiene prioridad en la cola, que podés pausar, reanudar o cancelar.
3. **Revisá los recuadros numerados.** Dibujá, mové o ajustá zonas en el visor. En **Zonas** podés cambiar la categoría, eliminar un recuadro o moverlo en el orden de lectura. Usá el filtro **Con alertas** para localizar páginas que requieren atención.
4. **Confirmá el orden.** Elegí **Marcar como revisada** para aprobar la página y avanzar a la siguiente pendiente. Podés usar **Reabrir revisión** si necesitás corregirla después.
5. **Exportá Markdown.** Elegí todo el PDF o páginas y rangos, como `2, 5-8, 12`. Seleccioná las categorías, el motor de OCR y el idioma para Tesseract. Si hay páginas seleccionadas sin revisar, **Aprobar y descargar ZIP** detecta las zonas que faltan y aprueba esas páginas antes de exportar.

La numeración propone leer cada columna de arriba abajo antes de pasar a la siguiente. Los títulos que atraviesan columnas abren una sección y los fragmentos del pie se agrupan al final. El Markdown sigue el orden que aprobaste.

### Qué contiene el ZIP

El archivo contiene una carpeta con el nombre del PDF y un único archivo Markdown. Si incluís figuras o fórmulas, sus recortes PNG van en `assets/` y el Markdown los enlaza con rutas relativas.

El código se exporta en bloques delimitados. Las tablas se convierten a Markdown cuando el OCR devuelve columnas reconocibles. En los demás casos, su texto queda en un bloque. Los encabezados, pies y números de página se excluyen por defecto. Elegí **Omitir** para excluir una zona individual.

Las transcripciones manuales quedan guardadas en el proyecto. Al exportar, el motor que elegiste vuelve a reconocer el texto de los recortes.

### Controles del visor

- **Zoom.** Usá los botones, un porcentaje o el ajuste a la página o al ancho. Con el mouse, la rueda amplía alrededor del cursor y **Mayús + rueda** desplaza la vista ampliada.
- **Doble página.** Mostrá dos páginas consecutivas y seleccioná cuál querés editar. Las flechas navegan por pares y el zoom se aplica a las dos.
- **Paneles.** En pantallas anchas, ajustá el ancho de **Páginas** y **Zonas** arrastrando sus separadores o usando las flechas del teclado. Restablecé el ancho con doble clic o **Enter**. En pantallas estrechas, **Páginas** queda arriba del visor y **Zonas** debajo.

## Motores de OCR

**Tesseract** viene preparado con la instalación y funciona en el equipo. Elegí el idioma del documento en **Idioma para Tesseract**. Ese idioma también se usa para la lectura de respaldo si Ollama falla durante el reconocimiento.

Para usar **Ollama local**, ejecutá Ollama en el mismo equipo en `127.0.0.1:11434` y descargá un modelo compatible con imágenes. Mesa OCR prioriza GLM-OCR cuando está instalado, y también podés elegir otros modelos, como `qwen3.5:4b`.

```bash
ollama pull glm-ocr:q8_0
```

En una zona de texto, título o código, **Rehacer OCR** carga la lectura como borrador. Con un modelo de Ollama seleccionado, **Comparar con Ollama** muestra ambas lecturas del recorte. Podés editar el borrador y usar **Guardar transcripción** para conservarlo en el proyecto. Para comparar durante una exportación, activá **Comparar la lectura de Ollama con Tesseract**. Al iniciar la descarga, el editor muestra cuántas lecturas difirieron y cuántas usaron Tesseract de respaldo.

Para usar **Ollama remoto**, configurá `OCR_OLLAMA_URL` con la dirección del servidor, como `http://equipo-ocr:11434`. Para la API alojada de Ollama, usá `https://ollama.com` y configurá `OCR_OLLAMA_API_KEY` con tu clave. Al elegir un modelo del grupo **Ollama remoto**, Mesa OCR envía los recortes al servidor configurado. [Autenticación de Ollama](https://github.com/ollama/ollama/blob/main/docs/api/authentication.mdx)

## Datos y administración

Los PDF, las marcas, las transcripciones y la cola se guardan en `projects/` por defecto. La cola usa su propia base SQLite, `development_queue.sqlite3` en la configuración predeterminada. Usá una sola instalación por directorio de datos. Al actualizar desde versiones anteriores, la preparación de Compose y `bin/setup` importan los proyectos existentes. También podés ejecutar `bin/rails ocr:import_legacy`. La importación usa la huella SHA-256 del PDF para evitar duplicados.

La copia temporal del ZIP se elimina al servir la descarga o a los 30 minutos si queda pendiente. Guardá el ZIP descargado para conservar el resultado de esa exportación.

| Variable | Para qué sirve |
| --- | --- |
| `OCR_PORT` | Puerto del editor. El predeterminado es `4567`. |
| `OCR_DATA_DIR` | Directorio de proyectos y de la cola. El predeterminado es `projects/`. |
| `OCR_UID` y `OCR_GID` | Identificadores del usuario que ejecuta los procesos en Compose. Ambos usan `1000` por defecto. |
| `OCR_OLLAMA_MODEL` | Prioriza el modelo local indicado si está instalado. |
| `OCR_OLLAMA_URL` y `OCR_OLLAMA_API_KEY` | Dirección y, si el servidor lo requiere, token de Ollama remoto. |

En el panel de administración podés seguir los trabajos por proyecto en español o inglés. Si Compose falla al arrancar, consultá `docker compose ps` y `docker compose logs prepare web worker`. En una instalación nativa, el registro de la cola está en `worker.log` dentro de `OCR_DATA_DIR`. [Panel de administración](http://127.0.0.1:4567/admin)

## Arquitectura

El navegador usa Stimulus para interactuar con Rails. Rails guarda los proyectos y la cola en bases SQLite separadas. Solid Queue ejecuta las importaciones, la detección, el OCR de zonas, las comparaciones y las exportaciones en un worker de dos hilos separado de Puma. Un dispatcher activa los trabajos programados, como el vencimiento de los ZIP. El supervisor busca trabajos interrumpidos al arrancar y programa una revisión cada minuto.

```mermaid
flowchart TB
    accTitle: Arquitectura de Mesa OCR
    accDescr: Rails recibe las solicitudes del navegador y encola trabajos en SQLite. El worker de Solid Queue ejecuta la detección y el OCR.
    browser["Navegador<br/>PWA y Stimulus"] -->|"HTTP local"| rails["Servidor web<br/>Rails"]
    rails -->|"Encola trabajos"| queue["Base de la cola<br/>SQLite"]
    queue <--> worker["Worker<br/>Solid Queue"]
    rails <-->|"Proyectos y descargas"| storage["Datos locales<br/>SQLite y archivos"]
    worker <-->|"PDF, zonas y resultados"| storage
    rails -->|"Vista previa"| poppler["Poppler"]
    worker -->|"Renderizado y recortes"| images["Poppler y FFmpeg"]
    worker -->|"Detección en CPU"| layout["PP-DocLayoutV3<br/>ONNX Runtime"]
    worker -->|"Reconocimiento"| recognition["Tesseract u Ollama"]
```

Active Storage guarda los PDF en disco. Poppler renderiza las páginas y FFmpeg prepara los recortes para el detector y el OCR. La interfaz usa HTML nativo y [Spectrum CSS](https://github.com/adobe/spectrum-css). Las versiones de esos estilos están en [`spectrum.css`](app/assets/stylesheets/spectrum.css) y su licencia se conserva en [`licenses/spectrum-css.txt`](licenses/spectrum-css.txt).

## Desarrollo

Después de `bin/setup`, ejecutá las pruebas y verificá la carga del código.

```bash
bin/rails test
bin/rails zeitwerk:check
bin/jobs check
```

El [plan del proyecto](PLAN.md) describe la prueba con el Bluebook de Smalltalk-80, incluidas las páginas de referencia y los resultados de detección.

### Commits y versiones

Activá el hook local con `git config --local core.hooksPath .githooks`. GitHub Actions valida los commits y el título de cada pull request hacia `main`.

Usá el formato `tipo(alcance): descripción`. `fix` y `perf` incrementan el parche, `feat` incrementa la versión menor y `!` o un pie `BREAKING CHANGE:` incrementan la mayor. Tipos como `docs`, `test` y `chore` se incluyen en el historial de la siguiente publicación. [Conventional Commits](https://www.conventionalcommits.org/es/v1.0.0/) · [SemVer](https://semver.org/lang/es/)

Cuando corresponde publicar, GitHub Actions actualiza [`VERSION`](VERSION), crea la etiqueta `vX.Y.Z` y publica las notas en GitHub Releases. Podés consultar la versión del checkout con `bin/ocr-editor --version`.
