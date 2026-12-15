# Decisiones del puente

## Puntos de integración

El proyecto parte de un repositorio vacío y usa el contrato de `docs/mcp/guide/native-bridge.md` del tag nightly-20261213 de JasperEngine. El único método de entrada nativo para Lua es `invoke`. La solicitud contiene su operación y los campos de negocio, con un canal de eventos compartido. La capa Lua conserva las llamadas asíncronas originales y evita repetir lógica específica de cada SDK.

Los SDK verifican disponibilidad, presentan vistas y destruyen objetos en el hilo de interfaz. Los listeners escriben en la cola de eventos de JasperEngine. El juego administra la experiencia de usuario, límites de frecuencia, pantalla de carga, decisiones de audiencia y persistencia de premios. La configuración de red y credenciales pertenece al juego.

## App Open y orientación en Android

Al regresar desde Inicio en vertical, Android puede asignar al juego horizontal sus próximas dimensiones antes de completar la rotación. En Android 34, una actividad publicitaria abierta desde `onResume` llegó a declarar una ventana horizontal mientras su pantalla real aún era vertical. [El foco y el ciclo de vida son independientes en Android](https://developer.android.com/reference/android/app/Activity#onWindowFocusChanged(boolean)). En las [pruebas](TESTS.md#app-open-en-android-112) también se observó la discrepancia con foco y dos fotogramas transcurridos.

- **Carga manual.** El constructor recibe la actividad del juego, como en la [integración de Wortise](https://docs.wortise.com/android-sdk/sdk-integration/app-open/). En los AAR revisados la orientación de la solicitud se obtiene a partir de una actividad. [Google elige la orientación al solicitar el anuncio](https://developers.google.com/admob/android/rel-notes) y [retiró el parámetro explícito de orientación](https://developers.google.com/admob/android/migration). El puente guarda la orientación cuando pide la carga, incluso si cambia antes de recibir `loaded`. Wortise inicia la recarga automática justo antes de llamar a `onAppOpenDismissed`. El puente toma entonces la orientación de la actividad y evita duplicar la solicitud.
- **Presentación manual.** El puente comprueba en el hilo de interfaz el tiempo desde `onResume`, el foco, la visibilidad y las dimensiones de la ventana del juego, su orientación y la de la solicitud. En pantalla completa en la pantalla principal contrasta también la configuración de la aplicación y las rotaciones que ven la ventana y el gestor de pantallas. En multiventana o en otra pantalla manda la geometría del juego. El margen de 500 ms es una decisión del plugin basada en las pruebas. Android puede tardar más en completar una transición.
- **Rechazos.** Antes de reservar el fullscreen o programar el temporizador de presentación, el puente puede devolver `busy` o `not_ready`. Conserva el slot. El juego controla si sigue siendo oportuno presentar. Sin inventario, `tryToShow` solo solicita una carga si hace falta. Se evita una segunda decisión del proveedor que pudiera presentar sin comprobar la ventana.
- **Alcance.** El gestor automático de Wortise controla sus propias presentaciones. La protección se aplica solo al [modo manual de Android](API.md#app-open-manual-al-reanudar-android). No cambia el manifiesto, la orientación solicitada, la actividad de la red ni las vistas publicitarias. El proveedor sigue decidiendo cómo dibujar la creatividad.

## Anclaje a HTML

JasperEngine dibuja los documentos de pantalla y expone su geometría a Lua. El plugin toma el tamaño de documento de `scene:getCanvasScaler().canvasSize` redondeado, igual que `UIDocumentSystem::getLayoutSize` en la nightly de referencia. Para cada eje aplica `origenViewport + posiciónCSS × tamañoViewport / tamañoDocumento`. Redondea la extensión por separado para que una tarjeta de ancho fraccionario conserve su medida durante la traslación. El dispositivo comprueba que la orden corresponde a la pantalla actual antes de colocar la vista.

Cada vínculo tiene un `htmlId` que viaja con la carga, la operación interna `place`, el estado y la liberación. La identidad impide que una orden pendiente manipule un slot ya reutilizado. Solo se espera una respuesta de movimiento a la vez. La ocultación puede enviarse mientras hay una anterior pendiente y descarta su respuesta. El plugin no envía al proveedor el selector, el contenido de la página ni el predicado de visibilidad.

En Android, mover el contenedor solo mediante una traslación podía dejar una franja recortada en el borde que acababa de entrar en pantalla. Desde 1.1.1 el plugin coloca el contenedor en las coordenadas del documento, guarda los márgenes en el `FrameLayout` padre y solicita el redibujado de la zona expuesta, incluidas las vistas web del anuncio. El ancho y el alto ya quedan fijados durante la medición oculta para que otra pasada del padre conserve el ancho de la tarjeta. En iOS se mantiene la traslación de UIKit. En ambos sistemas la vista del proveedor conserva la interacción y el mismo anuncio durante el desplazamiento.

El primer paso de `autoSize` mide con altura disponible cero, sin hacer visible la vista. Android mide el contenido del FrameLayout y UIKit obtiene la altura de Auto Layout. Lua reserva las dimensiones en CSS y solo permite presentar si cabe la vista completa. Los callbacks del proveedor mantienen su significado. El movimiento no genera por sí mismo eventos de impresión ni de ingreso. Véanse la [guía](HTML.md) y las [pruebas](TESTS.md#pruebas-del-anclaje-html).

## Qué se revisó en Unity

Se consultaron la [integración de Unity](https://docs.wortise.com/unity-sdk/sdk-integration/), sus [prácticas recomendadas](https://docs.wortise.com/unity-sdk/best-practices/) y el paquete oficial 1.8.1. El mapeo se contrastó con las firmas de los SDK nativos y con el historial de `Assets/Plugins/Wortise` en Minigames mediante `gh`. Las referencias cortas de abajo son commits de ese historial. El plugin no distribuye código, recursos, valores de producción o frameworks de aquel juego.

| Evidencia histórica | Causa técnica y solución aplicada aquí |
|---|---|
| 43d465df, eadb6668, c801940d, 4af739d4 | El origen de los márgenes y las unidades del juego y del sistema pueden diferir. Usamos WindowInsetsCompat con barras y recortes en Android y safeAreaLayoutGuide en iOS. Los tamaños finales se consultan en el banner. Se exponen medidas lógicas y físicas. |
| 53b2eca9 | Una carga podía adelantarse a la construcción asíncrona de la vista. Crear, configurar, añadir y cargar ocurre en una única llamada serializada en el hilo UI. Si el contenedor aún no tiene ancho el comando falla de forma explícita. |
| 5dbee2d1, 1302d5be, 3ded9f2e | Los símbolos de puente y las referencias de callbacks eran frágiles. El motor registra una clase con contrato tipado en cada destino. El slot es dueño de su delegado. Se comprueban los selectores y métodos al ejecutar las pruebas. |
| df0c92e7, d1332d3f | Una pausa pendiente puede impedir la entrega del evento que debía reanudar el juego. La pausa se adquiere en la notificación de anuncio mostrado y se libera desde código nativo al cerrar, fallar o destruir. Una segunda notificación no incrementa el contador otra vez. |
| 48b3f472, 34da3a28, 045ac372, 1480acb9 | Rutas de recursos, referencia manual de frameworks, dependencias transitivas y ajustes de enlazado rompían la reproducibilidad. El exportador incorpora los metadatos de plugin.yaml y Xcode resuelve el producto SPM oficial. Las pruebas verifican el plist, la ruta de frameworks y el arranque en simulador. |
| 129453cf, ad226595 | El contrato de ingresos y recompensas varió entre versiones. Se traducen directamente los objetos RevenueData, AdValue y Reward de las dos plataformas. El cierre y el éxito de la recompensa son eventos independientes. |

## Ciclo de vida y límites

- Una clave de Wortise y una política de privacidad por proceso. Las configuraciones repetidas e iguales esperan la inicialización pendiente. El plugin rechaza la reinicialización incompatible. En iOS no se intenta cambiar el asset key de un singleton activo.
- Una instancia por slot, retenida hasta destroy. Las callbacks comprueban la identidad de la instancia actual. En iOS el loader Native retiene su delegado, por lo que la destrucción anula explícitamente esa referencia. Android libera las vistas en la destrucción de la actividad. El código de cada escena debe retirar sus propias vistas cuando deje de usarlas.
- Un solo canal de eventos para todas las escenas. En una aplicación que reparte lógica entre varias escenas, la suscripción que otorga premios debe ser única. Los eventos ocurridos mientras el juego estaba pausado se entregan al reanudar.
- No se solicita inventario antes de que termine el CMP. Volver a solicitarlo invalida anuncios y vistas que podrían haber sido preparados con otras opciones. ATT permanece opcional. El plugin no almacena un historial de consentimientos ni una cola persistente de recompensas.
- El cooldown se conserva por unidad y proceso aunque se cambie el slot. `load` no mantiene al juego esperando una red. Las cargas sin callback generan un diagnóstico local tras 90 segundos. Los reintentos y el comportamiento sin conexión se deciden en el juego.
- Se implementan las dos modalidades App Open oficiales. La decisión de presentar en primer plano queda en manos del SDK al elegir el gestor. Para un control preciso usa App Open manual.
- La vista Native contiene el diseño y los enlaces a los recursos registrados en el SDK. Lua solo recibe el resumen de texto y disponibilidad de medios. El plugin no expone manipulación de clics ni entrega los identificadores de publicidad del dispositivo.

## Fuentes de las decisiones de plataforma

Las recomendaciones de [Android](https://docs.wortise.com/android-sdk/best-practices/), [iOS](https://docs.wortise.com/ios-sdk/best-practices/) y [Unity](https://docs.wortise.com/unity-sdk/best-practices/) describen la secuencia de inicio, carga, presentación y liberación. Las guías de [Native en Android](https://docs.wortise.com/android-sdk/sdk-integration/native/) y [Native en iOS](https://docs.wortise.com/ios-sdk/sdk-integration/native/) describen el renderizado mediante los nuevos loaders. Consulta el [historial de versiones](https://docs.wortise.com/changelog/) y [Package.swift 1.8.1](https://github.com/wortise/wortise-ios-sdk-spm/blob/1.8.1/Package.swift) al modificar las dependencias.
