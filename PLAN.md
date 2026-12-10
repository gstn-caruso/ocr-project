# Editor de layout y OCR para PDF

El editor trabaja en la máquina local, guarda los proyectos y entrega Markdown. El Bluebook de Smalltalk-80 es el PDF de prueba.

## Flujo de trabajo

1. **Abrir PDF.** La ventana inicial ofrece **Abrir PDF** y una grilla de proyectos con portada, progreso y última página visitada. Los proyectos guardan el PDF y sus marcas, incluidas las categorías corregidas a mano.
2. **Detectar zonas.** La detección se inicia a pedido con **Detectar página** o **Detectar todo el PDF**. La segunda opción procesa las páginas pendientes y prioriza la página visible. Se puede pausar, reanudar o cancelar la cola. Una vez procesadas todas las páginas, se puede volver a detectar el PDF completo.
3. **Revisar el layout.** El editor superpone recuadros numerados y presenta el tipo de zona y la confianza del detector. Se pueden dibujar, mover, redimensionar, borrar, reclasificar y reordenar zonas. Los cambios manuales se guardan y tienen prioridad al repetir la detección. Las categorías dudosas y los solapamientos sirven para localizar páginas que conviene revisar.
4. **Exportar Markdown.** El usuario puede pedir la exportación desde que abre el PDF. Puede exportar todo el documento o elegir páginas y rangos, las categorías que quiere incluir y el idioma de respaldo. Si quedan páginas seleccionadas sin revisar, el editor muestra el recuento y pide confirmación antes de detectar las zonas faltantes y aprobar esas páginas. GLM-OCR vuelve a reconocer el texto desde la imagen de cada zona. El editor descarga un ZIP con una carpeta que lleva el nombre del PDF. Allí quedan el Markdown en el orden aprobado y sus imágenes. Las transcripciones manuales quedan guardadas en el proyecto.

El flujo sigue el análisis de página previo al reconocimiento que documenta ABBYY FineReader. [Guía de ABBYY FineReader](https://help.abbyy.com/en-us/finereader/16/user_guide/pageanalysis/)

## Markdown

- Los encabezados, los pies y los números de página se omiten por defecto. La categoría **Omitir** excluye una zona individual.
- Los títulos y el texto siguen el orden aprobado. El código usa bloques delimitados. Las tablas con columnas reconocibles pasan a tablas Markdown y las demás conservan su texto en un bloque.
- Las figuras y las fórmulas se conservan como recortes PNG en `assets/`. El Markdown muestra esos recortes mediante rutas relativas.

## Implementación

- La aplicación local corre en Rails y se instala como PWA desde el navegador. Poppler renderiza las páginas para el visor y el reconocimiento por recortes.
- PP-DocLayoutV3 detecta los recuadros, sus tipos, su confianza y el orden propuesto. Si una página tiene contenido visible pero no devuelve zonas, el editor analiza un recorte del contenido y deja la propuesta marcada para revisión. Ruby ejecuta los pesos oficiales en CPU mediante ONNX Runtime. [Pesos ONNX oficiales](https://huggingface.co/PaddlePaddle/PP-DocLayoutV3_onnx) · [ONNX Runtime para Ruby](https://github.com/ankane/onnxruntime-ruby)
- GLM-OCR reconoce contenido por recorte con Ollama local y Tesseract aporta la lectura de respaldo. Active Storage guarda el PDF y SQLite conserva la huella, el estado de cada página, las coordenadas, las correcciones y las transcripciones. Active Job procesa la cola de detección.
- Se instala y se abre con los comandos del [README](README.md).

## Validación con el Bluebook

El [PDF local](../paddleocr-lab/samples/Bluebook.pdf) tiene 742 páginas. Las páginas físicas 27, 79, 100, 101 y 711 permiten revisar título, prosa, diagramas y código. [Resultados del laboratorio](../paddleocr-lab/README.md)

La prueba inicial de PP-DocLayoutV3 desde Ruby obtuvo entre 0,53 y 0,62 s de inferencia por página en cinco imágenes, con seis hilos y los pesos descargados. En la página 101 quedaron sin identificar dos bloques de código que el laboratorio había detectado. La revisión manual permite corregir esos recuadros y categorías antes de exportar.
