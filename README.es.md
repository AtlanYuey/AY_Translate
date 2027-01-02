<p align="center">
  <a href="README.md">简体中文</a> ·
  <a href="README.en.md">English</a> ·
  <b>Español</b> ·
  <a href="README.ja.md">日本語</a> ·
  <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <img src="ScreenTranslate/BrandAssets.xcassets/AYBrandIcon.imageset/AYBrandIcon.png" width="112" alt="Icono de la aplicación">
</p>

<h1 align="center">AY Translate</h1>

<p align="center">
  <strong>Lee la traducción en el mismo lugar que el texto original</strong><br>
  iPhone · iPad&nbsp; | &nbsp;iOS / iPadOS 26.5+
</p>

<p align="center">
  <a href="https://github.com/AtlanYuey/AY_Translate/releases/latest"><strong>Descargar la última versión</strong></a> ·
  <a href="#funciones">Funciones</a> ·
  <a href="#primeros-pasos">Primeros pasos</a> ·
  <a href="#ajustes">Ajustes</a> ·
  <a href="https://github.com/AtlanYuey/AY_Translate/releases">Novedades</a>
</p>

<p align="center">
  <img src="docs/images/demo-original.png" width="32%" alt="Original en inglés">
  <img src="docs/images/demo-translated.png" width="32%" alt="La misma imagen traducida al chino">
</p>

<p align="center"><sub>Izquierda: original en inglés. Derecha: traducción al chino simplificado con la fuente integrada AtlanYuey Sans. La app genera la composición, los colores y el fondo; la posición del texto y las traducciones del ejemplo están predefinidas.</sub></p>

## Funciones

AY Translate te deja elegir por separado los motores de reconocimiento y traducción, y coloca el resultado sobre la captura. Puedes leer manga, pantallas de juegos o páginas web en su contexto y volver a la imagen original para comparar.

<p align="center">
  <img src="docs/images/es/home.png" width="23%" alt="Pantalla de traducción">
  <img src="docs/images/es/providers.png" width="23%" alt="Elegir un proveedor de IA">
  <img src="docs/images/es/order.png" width="23%" alt="Orden de uso">
  <img src="docs/images/es/font.png" width="23%" alt="Tipo de letra de la traducción">
</p>

<p align="center"><sub>Traducir · Proveedores · Orden de uso · Tipo de letra. Capturas del simulador de iOS con configuraciones de ejemplo.</sub></p>

| Función | Qué puedes hacer |
| --- | --- |
| Traducción sobre la imagen | Lee el resultado en la posición, el tamaño y la orientación del texto original, con el fondo reconstruido y el mismo color y contorno de letra. En el manga, el texto se agrupa por bocadillos y admite japonés en vertical. |
| Procesamiento local por defecto | Usa Apple Vision, modelos integrados para el texto de manga y la traducción de Apple, sin cuenta ni clave de API. La primera vez, el sistema puede pedirte que descargues los modelos de idioma. En dispositivos con Apple Intelligence puedes activar **Traducir con Apple Intelligence**: el texto resulta más natural, aunque tarda más. |
| Tipo de letra | Elige entre las fuentes de Apple, [AtlanYuey Sans](https://github.com/AtlanYuey/AY-Fonts) (incluida, también en versión redondeada) o importa tus archivos TTF, OTF y TTC. |
| 45 proveedores de IA | OpenAI, Claude, Gemini, Grok, Mistral, DeepSeek, Qwen, Kimi, OpenRouter y muchos más, además de cualquier servicio compatible, incluidos los que alojes tú. |
| Iniciar sesión con ChatGPT | Con un plan Go, Plus, Pro o Business basta con entrar en tu cuenta, sin clave de API. Es una función preliminar de OpenAI y puede cambiar. |
| Modelos y precios | Busca en la lista de modelos y consulta el precio y si admiten imágenes. Los precios de los modelos habituales se actualizan solos, o puedes escribir los tuyos. |
| Orden de uso | Ordena los servicios por separado para el OCR y la traducción: mantén pulsado y arrastra. Si uno falla o alcanza su límite de gasto, se prueba el siguiente. El motor local queda como último recurso. |
| OCR con ayuda de IA | Empieza en el dispositivo y recurre a la IA cuando hace falta una segunda lectura, por ejemplo con texto manuscrito, letras decorativas o palabras omitidas. Puedes pedir que la app te consulte antes de usar la IA. |
| Atajo para capturas | Asigna el atajo incluido al botón de acción o a Tocar atrás y lee la traducción sobre la aplicación que estabas usando. |
| Coste y privacidad | Consulta el uso y el coste de cada servicio y fija límites mensuales. Con tu permiso, el OCR con IA envía la imagen al proveedor elegido y la traducción con IA envía el texto reconocido. Guardar el historial es opcional. |
| Dispositivos e idiomas | Se adapta al iPhone, al iPad y al iPhone plegable, en vertical y en horizontal. La interfaz está en 12 idiomas y puedes traducir a 11. |

## Primeros pasos

1. Descarga el IPA sin firmar desde la página de versiones. Firma **la aplicación principal y la extensión para compartir** con tu certificado antes de instalar. Si la herramienta acepta un solo perfil de aprovisionamiento, comprueba que cubra ambos identificadores de paquete. [Guía de firma en chino](docs/Signing-and-iCloud.md)
2. Abre **Traducir**, elige el idioma de origen y el de destino y toca **Elegir imagen para traducir**. También puedes seleccionar AY Translate en el menú Compartir de iOS.
3. Para traducir una captura, añade el atajo en **Ajustes → Acciones rápidas → Botón de acción y Atajos**. Después, asígnalo al botón de acción o a Tocar atrás en los ajustes del sistema.
4. Para usar IA, abre **Ajustes → Motor de OCR** o **Motor de traducción** y toca **Añadir servicio de IA** en el orden de uso. Elige un proveedor, pega la clave de API y selecciona un modelo; al guardar, el servicio se añade al orden. Si tienes un plan de ChatGPT, elige **ChatGPT** e inicia sesión, sin clave.

Pellizca o arrastra la imagen para ver los detalles. Toca dos veces para alternar el zoom. Toca el icono inferior derecho para pasar del original a la traducción. Mantenlo pulsado para leer el texto completo, copiar cualquiera de las dos versiones o consultar los tiempos de procesamiento y el uso de IA.

Para compilar la app necesitas Xcode 26.6 o posterior. Las versiones publicadas se compilan con Xcode 27.3.

## Ajustes

| Qué quieres cambiar | Dónde |
| --- | --- |
| Idioma de la interfaz | Ajustes → Idioma de la aplicación |
| Idioma de origen, motor de OCR, ayuda de IA y orden de servicios | Ajustes → Reconocimiento de texto |
| Idioma de destino, motor de traducción y orden de servicios | Ajustes → Traducción |
| Modelos, parámetros de solicitud, pruebas de OCR o traducción, uso y costes | Ajustes → Servicios de IA → Selecciona un servicio |
| Tipo de letra, tamaño y estilo del texto, vista inicial y detalles al tocar | Ajustes → Visualización |
| Guardar o borrar el historial | Ajustes → Historial de traducción |
| Sincronizar con iCloud o copiar la configuración | Ajustes → Sincronizar configuración |
| Revocar permisos de procesamiento en la nube | Ajustes → Privacidad |
| Versión, diagnóstico y licencias de código abierto | Ajustes → Acerca de AY Translate |

Con una cuenta de Apple Developer puedes activar la sincronización de ajustes en iCloud y decidir por separado si quieres sincronizar las claves de API. Las capturas y el historial quedan fuera de la sincronización. [Configurar iCloud (en chino)](docs/Signing-and-iCloud.md)

---

Basado en Translate Screen, de Bahaa y sus colaboradores. Publicado con la licencia Apache 2.0. [Proyecto original](https://github.com/0xffvirus/translate-screen) · [Licencia](LICENSE) · [Créditos y avisos de terceros](NOTICE)
