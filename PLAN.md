# Editor de layout y OCR para PDF

El editor trabaja en la máquina local, guarda los proyectos y entrega Markdown. El Bluebook de Smalltalk-80 es el PDF de prueba.

## Flujo de trabajo

1. **Abrir PDF.** La ventana inicial ofrece **Abrir PDF** y una grilla de proyectos con portada, progreso y última página visitada. Los proyectos guardan el PDF y sus marcas, incluidas las categorías corregidas a mano.
2. **Detectar zonas.** La detección se inicia a pedido con **Detectar página** o **Detectar todo el PDF**. La segunda opción procesa las páginas pendientes y prioriza la página visible. Se puede pausar, reanudar o cancelar la cola. Una vez procesadas todas las páginas, se puede volver a detectar el PDF completo.
3. **Revisar el layout.** El editor superpone recuadros numerados y presenta el tipo de zona y la confianza del detector. Se pueden dibujar, mover, redimensionar, borrar, reclasificar y reordenar zonas. Los cambios manuales se guardan y tienen prioridad al repetir la detección. Las categorías dudosas y los solapamientos sirven para localizar páginas que conviene revisar.
4. **Exportar .md.** Se pueden pedir exportaciones en cualquier momento después de revisar al menos una página. El usuario elige el idioma y las categorías a omitir. El editor procesa las zonas de contenido de las páginas revisadas y aprovecha las transcripciones guardadas y el texto digital utilizable. Hace OCR de los recortes que lo requieran. Cada exportación se guarda con la fecha y tiene una vista previa y una descarga del Markdown.

El flujo sigue el análisis de página previo al reconocimiento que documenta ABBYY FineReader. [Guía de ABBYY FineReader](https://help.abbyy.com/en-us/finereader/16/user_guide/pageanalysis/)

## Páginas de ejemplo

**Guardar ejemplo** registra los tipos y las coordenadas de una página revisada. **Aplicar ejemplos** compara páginas de estructura parecida para sugerir categorías en zonas de baja confianza. Si los ejemplos discrepan o la geometría coincide poco, conserva la predicción actual. La propuesta muestra su página de referencia y queda por revisar.

## Markdown

- Los encabezados, los pies y los números de página se omiten por defecto. La categoría **Omitir** excluye una zona individual.
- Los títulos y el texto siguen el orden aprobado. El código usa bloques delimitados. Las tablas con columnas reconocibles pasan a tablas Markdown y las demás conservan su texto en un bloque.
- Las figuras y las fórmulas se pueden conservar como recortes enlazados desde el Markdown. Los recortes se guardan junto al archivo en `assets/`.

## Implementación

- La aplicación web local corre en Ruby y abre en una ventana de navegador en modo aplicación. Poppler renderiza las páginas y lee el texto digital.
- PP-DocLayoutV3 detecta los recuadros, sus tipos, su confianza y el orden propuesto. Si una página tiene contenido visible pero no devuelve zonas, el editor analiza un recorte del contenido y deja la propuesta marcada para revisión. Ruby ejecuta los pesos oficiales en CPU mediante ONNX Runtime. [Pesos ONNX oficiales](https://huggingface.co/PaddlePaddle/PP-DocLayoutV3_onnx) · [ONNX Runtime para Ruby](https://github.com/ankane/onnxruntime-ruby)
- Tesseract reconoce contenido por recorte. Ruby guarda la huella del PDF, el estado de cada página, las coordenadas normalizadas, las correcciones y las transcripciones.
- Se instala y se abre con los comandos del [README](README.md).

## Validación con el Bluebook

El [PDF local](../paddleocr-lab/samples/Bluebook.pdf) tiene 742 páginas. Las páginas físicas 27, 79, 100, 101 y 711 permiten revisar título, prosa, diagramas y código. [Resultados del laboratorio](../paddleocr-lab/README.md)

La prueba inicial de PP-DocLayoutV3 desde Ruby obtuvo entre 0,53 y 0,62 s de inferencia por página en cinco imágenes, con seis hilos y los pesos descargados. En la página 101 quedaron sin identificar dos bloques de código que el laboratorio había detectado. La revisión manual permite corregir esos recuadros y categorías antes de exportar.
