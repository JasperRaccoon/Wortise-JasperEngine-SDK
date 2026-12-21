# Referencia de Lua

Para nuevos juegos, consulta primero el [controlador compartido](CONTROLLER.md). `W.controller(config [, owner])` crea una sesión de publicidad. Los comandos siguientes permiten integrar la API de bajo nivel.

```lua
local W = require("wortise")
```

El módulo usa `Native.callAsync("Wortise", "invoke", {request}, callback, options)` y un único canal `Native.on("Wortise", "event", ...)`. Las llamadas a Wortise y los cambios de vistas ocurren en el hilo de interfaz. JasperEngine entrega las respuestas y eventos a Lua en un frame posterior. Durante una pausa del motor, quedan en cola hasta reanudar.

## Convenciones

- Cada comando asíncrono devuelve un `NativeCall` y acepta como último argumento un callback opcional `function(result, message, code)`. En éxito, `message` y `code` son nil. Comprueba `code` porque una respuesta booleana false puede ser correcta.
- `call:isDone()`, `call:cancel()` y `Coroutine.waitFor(call)` son del motor. Cancelar deja de esperar la respuesta. Un anuncio o diálogo que ya esté en marcha puede continuar. Los plazos de espera del puente son 15 segundos para comandos normales, 90 para inicio y 300 para solicitudes de privacidad.
- `load` y `show` confirman la aceptación local. El resultado asíncrono llega por evento. Gestiona tanto los rechazos del comando como los eventos `failed`. Un rechazo también emite `error` para diagnóstico. No ejecutes una compensación dos veces.
- `slot` es un nombre local no vacío. No uses una clave de aplicación, un identificador de usuario ni el placement real como nombre. El plugin conserva el slot entre escenas. Para recompensas, usa un slot distinto por intento y conserva la asociación con la transacción del juego.
- `W.available()` consulta de forma síncrona si existe la implementación de `invoke`, incluido un mock. `W.version` es la versión de este plugin. `W.status` distingue dispositivo y mock.
- `local id = W.on(function(event) ... end [, owner])` escucha todos los eventos. Con un script como segundo argumento, JasperEngine da de baja el listener al destruir al propietario. Para premios que cruzan escenas, instala un listener persistente sin owner. `W.off(id)` cancela la suscripción. Los anuncios son independientes de las suscripciones.

## Inicio

```lua
W.initialize({
    appKey = config.appKey,
    test = true,
    childDirected = config.childDirected,
    maxAdContentRating = config.rating,
    logLevel = "warn",
}, function(info, message, code)
    if code then return handleFailure(code) end
    requestPrivacy(info.platform)
end)
```

| Opción | Uso |
|---|---|
| `appKey` | String de la app Wortise de la plataforma, obligatorio. La clave se recibe al ejecutar el juego. |
| `test` | Booleano, true por defecto. El SDK recibe el ajuste antes del inicio. Para producción es obligatorio indicar false y enviar una unidad propia por carga. |
| `childDirected` | Booleano antes de inicializar. En Android usa el artefacto Families si la audiencia incluye menores. En iOS configúralo en el propio juego. |
| `maxAdContentRating` | G, PG, T o MA. Por defecto G para menores y perfiles Families. Consulta los límites del [perfil](INTEGRATION.md#público-de-android). |
| `logLevel` | Opcional, debug, info, warn o error. Si se omite conserva el nivel del proveedor. Evita logs detallados en producción y nunca compartas registros crudos. |
| `allowUserData` | Solo Android general. Activa de forma explícita los métodos de datos opcionales. Por defecto false. |
| `mock` | Solo para editor. El simulador Lua requiere true y test activo. El código nativo rechaza true. |

La primera llamada inicia el SDK. Repetirla con la misma configuración espera la misma inicialización o devuelve el estado actual. Una configuración distinta devuelve `already_initialized`. No hay API oficial para cambiar de app key en un proceso ya iniciado. `destroyAll` libera anuncios y deja el SDK inicializado.

| Comando | Resultado |
|---|---|
| `W.initialize(config, cb)` | Estado cuando termina la inicialización. También emite `initialized` una vez. |
| `W.wait(cb)` | Estado tras finalizar la inicialización ya iniciada. Antes de iniciar devuelve `not_initialized`. |
| `W.status(cb)` | Tabla con `platform` (android, ios, editor), `mock`, `version`, `initialized`, `sdkReady` (isReady del proveedor), `ready` (callback de inicio completado), `test`, `childDirected`, `maxAdContentRating` y `consentFinished`. Incluye `audience` en Android y `tracking` en iOS. |

## Privacidad

Llama desde una vista activa y sin otro diálogo. `requestConsent` debe completar en cada arranque antes de cargar o mostrar anuncios. El estado `shown` indica si apareció el formulario. Nunca lo interpretes como autorización del usuario.

| Comando | Comportamiento |
|---|---|
| `W.requestConsent(cb)` o `W.requestConsent({force=false}, cb)` | Solicita el CMP de Wortise cuando es necesario. Devuelve el resumen de consentimiento más `shown`. |
| `W.requestConsent({force=true}, cb)` | Abre la solicitud explícita desde ajustes. Al iniciar cualquier petición CMP se destruyen los slots anteriores, incluso banners y gestores automáticos. Vuelve a cargar los que necesites tras el callback. |
| `W.requestConsent({edit=true}, cb)` | Usa `ConsentManager.edit` en Android y `ConsentForm.presentPrivacyOptionsForm` en iOS. Úsalo cuando UMP requiera opciones de privacidad. No combinar con force. |
| `W.getConsent(cb)` | `{finished, exists, canCollectData, canRequestPersonalizedAds, canRequestAds, consentStatus, privacyOptionsRequired}` y `tracking` en iOS. `finished` se refiere al flujo de este proceso. Nunca devuelve cadenas de consentimiento en bruto. |
| `W.requestTracking(cb)` | Opcional en iOS. Tras el CMP y antes de la primera carga. Requiere la descripción de uso en Info.plist y una aplicación activa. Devuelve `{status}` con authorized, denied, restricted, notDetermined o unknown. No expone el IDFA. |
| `W.requestLocation(cb)` | Solo Android general. Requiere el CMP finalizado, `canCollectData=true`, la declaración de ambos permisos de ubicación en el manifiesto del juego y una llamada explícita. Devuelve `{coarse, fine}` con booleanos. Nunca devuelve coordenadas. |

Antes de cargar y mostrar se requieren `finished=true` y `canRequestAds=true`. La personalización es independiente. `consentStatus` usa `unknown`, `required`, `notRequired` u `obtained`. Tras un error, vuelve a leer `W.getConsent` y utiliza una decisión anterior solo si UMP la acepta. `privacyOptionsRequired` indica cuándo ofrecer un acceso visible a las opciones. Más información en [privacidad](PRIVACY.md).

Si el sistema aún está cerrando otro prompt, espera a que el juego recupere el foco antes de reintentar un `busy`. Una pantalla completa activa impide abrir privacidad. Antes de invalidar anuncios, termina cualquier transacción pendiente de recompensa.

### Datos opcionales de Android

El puente mantiene la compatibilidad con AdSettings y DataManager de Android. No lee ni escribe los campos de perfil por iniciativa propia. Desactiva esta superficie salvo que tu juego realmente la necesite, y úsala solo con las autorizaciones específicas que correspondan. No envíes datos personales en pruebas ni los imprimas. El editor solo simula el borrado.

| Comando | Resultado |
|---|---|
| `W.setUserData(fields, cb)` | Actualiza solo los campos proporcionados, con `age` entero de 0 a 150, `gender` FEMALE o MALE, `emails` lista de strings y `userId` string. Devuelve true. |
| `W.addEmail(value, cb)` | Añade un valor con DataManager. Devuelve true. |
| `W.getUserData(cb)` | Devuelve al llamador los campos que conserva el SDK. No los emite por el canal de eventos. |
| `W.clearUserData(cb)` | Borra estos cuatro campos mediante sus setters nativos, incluso tras revocar el permiso. No borra el consentimiento. |

Las tres primeras llamadas requieren perfil general, `allowUserData=true`, CMP finalizado y `canCollectData=true`. No están disponibles en iOS. El juego es responsable de borrar datos anteriores que dejen de ser aplicables, también al cambiar de usuario.

## Carga de anuncios

```lua
W.load({
    slot="menu", format="banner", adUnitId=config.menu,
    position="bottom", size="adaptive", collapsible=true, refreshSeconds=60,
}, onCommand)
```

Los nombres de formato son sensibles a mayúsculas. Cada carga recibe `slot`, `format`, `adUnitId` y, de forma opcional, `agent` para `RequestParameters`. El agente debe ser una etiqueta técnica no sensible. Con test activo y sin unidad se usa `W.testUnits[format]`. Los identificadores `test-*` de un formato distinto o usados en producción se rechazan.

| Formato | Unidad pública | Opciones |
|---|---|---|
| `appOpen` | test-app-open | `managed`, `autoReload` |
| `interstitial` | test-interstitial | Mostrar una vez en una pausa natural |
| `rewarded` | test-rewarded | Mostrar por decisión del jugador, adjudicar solo por `rewarded` |
| `banner` | test-banner | `position`, `margin`, `size`, `width`, `height`, `collapsible`, `refreshSeconds` |
| `native` | test-native | `position`, `margin`, tarjeta nativa enlazada al SDK, `assets` |

Una carga duplicada de un slot disponible o en curso devuelve `busy`, salvo la sustitución por cambio de orientación de App Open en Android. Tras consumir un fullscreen, una nueva carga crea otro objeto. Un cambio de unidad u opciones en el mismo slot sustituye al objeto anterior. El puente descarta callbacks de objetos retirados. Evita sustituir una recompensa cuyo resultado siga pendiente. La carga inicial de una vista no la hace visible. Para banners y Native de posición fija usa `show` al recibir `loaded`.

### Casos de prueba sin red en el editor

Para Play, llama a `W.initialize({appKey="editor", mock=true, test=true}, cb)` y después a `W.requestConsent`. El mock contesta sin abrir formularios. El campo opcional `mockOutcome` de `W.load` permite probar las siguientes rutas. En Android e iOS, incluirlo devuelve `mock_disabled` al validar la carga.

| Valor | Secuencia simulada |
|---|---|
| Omitido | Carga y presentación correctas. En rewarded se concede el premio antes de cerrar. |
| `noFill` | `failed` de carga con `NO_FILL`. |
| `showFailed` | `loaded` seguido de `failed` de presentación con `RENDER_ERROR` al llamar a `show`. |
| `dismissed` | Solo rewarded. Finalización sin éxito y cierre sin premio. |
| `lateReward` | Solo rewarded. `dismissed` seguido de `completed` y `rewarded`. |

El mock reproduce el orden de eventos con una cola local. No simula la duración de los anuncios, los tiempos de red o de cooldown, los refrescos periódicos ni la geometría de un dispositivo. [WortiseProbe](../examples/WortiseProbe.lua) ejecuta el último caso en Play.

### App Open

El modo manual es predeterminado. `W.tryToShow(slot, cb)` solo sirve para App Open manual. Devuelve true si despachó la presentación y false si necesitaba cargar. Si el primer anuncio aún está en carga, no duplica la solicitud. Activa `autoReload=true` para que el SDK prepare otro al cerrar.

El modo `managed=true` usa AppOpenManager o WAAppOpenManager. El SDK presenta automáticamente al volver a primer plano y `autoReload` se activa por defecto. Inícialo después del CMP y, si lo usas, ATT. El gestor puede mostrar un anuncio al regresar de otra pantalla del sistema. Elige el modo manual si tu juego debe filtrar esos regresos. No combines ambos modos ni llames a show en cada reanudación si el gestor ya lo hace.

#### App Open manual al reanudar Android

Desde **1.1.2**, precarga con el juego en primer plano y una ventana ya medida. `W.load` puede devolver `busy` si la ventana aún está cambiando de orientación. El plazo de 500 ms tras reanudar se aplica a la presentación. Puedes cargar durante ese plazo si la geometría ya concuerda.

En un slot manual de Android, `W.state` y los eventos que incluyen su estado añaden estos campos. En iOS, Play y el modo automático se omiten.

- `presentationReady` indica que el anuncio está disponible, la orientación corresponde a la carga y la ventana está enfocada, visible y lista para presentar. El puente vuelve a comprobarlo al ejecutar `W.show` o `W.tryToShow`.
- `resumeRemainingMs` indica cuántos milisegundos faltan para completar los 500 ms contados desde el último `onResume`. Cero permite comprobar el resto de condiciones. Este plazo es independiente de `cooldownRemainingMs`, que limita nuevas cargas tras un fallo de red.
- `orientationMismatch` indica que el anuncio disponible se pidió en otra orientación. `loaded` y `W.isLoaded` aún pueden ser verdaderos. Descarta esta oportunidad y usa `W.load` con el mismo slot para preparar un anuncio nuevo cuando el juego esté estable. La sustitución retira la instancia anterior y emite `destroyed`.

Si la ventana aún no está lista, presentar devuelve `busy` y conserva el anuncio. Si la ventana ya es estable pero el anuncio corresponde a otra orientación, devuelve `not_ready`. Ambos rechazos llegan al callback y al evento `error` antes de llamar al proveedor. Ninguno programa un intento futuro. Sin anuncio disponible, `W.show` conserva el error `not_loaded`. En ese caso `W.tryToShow` acepta o mantiene una carga y devuelve false, salvo que haya un impedimento como `busy` o `cooldown`.

El [ejemplo para Android](../examples/AppOpenOnResume.lua) consulta el estado de un slot precargado y envía como máximo una orden de presentación por regreso. Copia el archivo al directorio Lua del juego. Aporta un reloj monotónico en milisegundos independiente de la pausa, un predicado que compruebe la pantalla, la frecuencia y la interacción del usuario, y un callback para el resultado de `show`.

```lua
local Resume = require("AppOpenOnResume")
local launch = Resume.new("entrada", nowMs, canShowWhileReturning, onShowResult)

-- Al volver desde segundo plano, si el jugador sigue esperando.
launch:foreground()
-- Cada fotograma después de procesar la entrada.
launch:update()
-- En el primer toque, al salir del menú, comprar, pausar o destruir la escena.
launch:cancel()
```

Los 1,2 s del ejemplo son un límite del juego. Al vencer, el intento caduca aunque siga en curso una consulta. Si el regreso ya terminó o falta inventario, deja que el usuario continúe. Una vez enviada la presentación, cancelar el intento ya no puede cerrar el anuncio. Consulta las [recomendaciones de Google sobre pantallas de espera](https://developers.google.com/admob/android/app-open#best_practices).

### Banners y tarjetas

Las distancias son enteros en dp de Android o puntos de iOS. Las vistas se anclan al área segura. El juego puede reservar espacio a partir de `heightPx` e `insetPx`. Los cambios de geometría se notifican con `layout`. Si cambia el ancho disponible al rotar y necesitas una nueva medida adaptativa, retira y vuelve a crear la vista en la siguiente transición de pantalla.

- `position` admite topLeft, top, topRight, center, bottomLeft, bottom y bottomRight. Por defecto bottom. Solo se permite una vista visible en cada banda superior, central o inferior. Una tarjeta Native ocupa el ancho seguro completo. `margin` añade separación vertical al borde elegido.
- `adaptive` es el banner anclado por defecto. Acepta `width` y usa el ancho seguro si se omite. `collapsible=true` requiere este tamaño en la banda superior o inferior. La posición del despliegue coincide con la del banner y solo se solicita para el primer anuncio de esa instancia.
- `inline` acepta `width` y un máximo opcional `height`. El SDK determina la altura final. Para desplazarlo con un documento usa `W.bindHtml`.
- `banner`, `largeBanner`, `mediumRectangle`, `leaderboard` equivalen a 320×50, 320×100, 300×250 y 728×90. También se admiten `height50`, `height90`, `height250`, `height280`, `custom` y `matchView`. Los dos últimos requieren `width` y `height`. Escoge medidas que quepan en pantalla.
- `refreshSeconds` admite 0 para desactivar o un entero de 30 a 120. Omitirlo conserva el valor del proveedor. El puente convierte a milisegundos en Android. Deja los reintentos y refrescos del banner al SDK.
- Para cambiar el diseño de Native, edita `android/res/layout/wortise_native_card.xml` y `wortiseNativeCard()` en `ios/WortiseViews.swift`. Conserva los enlaces a headline, llamada a la acción, opciones, identificación publicitaria y un espacio de medios de al menos 120×120. La interacción la gestiona el SDK.

### Anclaje a un elemento HTML

`local ad = W.bindHtml(document, selector, config [, cb])` crea el slot y devuelve un controlador de tipo `WortiseHtmlBinding`. Úsalo después del consentimiento. El primer argumento es un `UIDocument` de pantalla. El segundo es un selector CSS como `"#anuncio"`. Se sigue el primer elemento coincidente, incluso si cambia tras recargar el documento. [Guía, medición y límites](HTML.md).

| Opción | Uso |
|---|---|
| `slot`, `adUnitId`, `agent` | Las mismas reglas que en `load`. El slot debe estar libre. |
| `format` | `banner` por defecto o `native`. |
| `size`, `width`, `height`, `refreshSeconds` | Opciones del banner. El tamaño por defecto es `mediumRectangle`. Las medidas solicitadas al proveedor están en dp o puntos. |
| `autoSize` | True por defecto. Ajusta el ancho y la altura del hueco para banners y solo la altura para Native. Con false el juego reserva todo el espacio. |
| `when` | Función Lua opcional sin argumentos. Devuelve true solo si el anuncio puede estar a la vista. Se evalúa al dibujar, sin enviarla al código nativo. |

El callback de carga y los eventos conservan los significados de `load`. El controlador gestiona la presentación. Omite `position`, `margin` y los banners desplegables. Los comandos directos `W.show` y `W.hide` rechazan un slot vinculado.

| Controlador | Efecto |
|---|---|
| `ad:setVisible(false)` | Oculta la vista de inmediato mediante el puente. Mantiene el anuncio cargado. |
| `ad:setVisible(true)` | Vuelve a comprobar visibilidad y espacio antes de mostrar. |
| `ad:sync()` | Evalúa de nuevo el documento. La actualización por fotograma ya es automática. |
| `ad:destroy()` | Retira suscripciones, restaura las dimensiones que escribió el SDK y libera el slot. Puede repetirse. |
| `ad.slot`, `ad.showing`, `ad.destroyed`, `ad.reason` | Identificador local, última visibilidad confirmada del contenedor nativo, fin del vínculo y último estado o código de fallo. |

En un slot HTML, `W.state` y los eventos de vista incluyen `htmlId`, `position="html"` y `placement`. Una vez colocada la vista, `xPx` e `yPx` representan su esquina superior izquierda en píxeles de pantalla. Los eventos `shown` y `hidden` indican cambios de visibilidad. El movimiento sin cambio de tamaño se consulta con `W.state`. El evento `destroyed` identifica el vínculo que se retiró. Una nueva solicitud de consentimiento destruye también estos vínculos.

## Control de cada slot

| Llamada | Resultado |
|---|---|
| `W.load(config, cb)` | Estado tras despachar la solicitud, antes del resultado de red. |
| `W.isLoaded(slot, cb)` | Booleano que consulta disponibilidad, false si el slot no existe. |
| `W.isDestroyed(slot, cb)` | True si el SDK marca el objeto como destruido o si ya no hay objeto para el slot, incluso si nunca se creó. |
| `W.state(slot, cb)` | Estado actual. Un slot inexistente devuelve `unknown_slot`. |
| `W.show(slot, cb)` | True si se despachó la presentación o la vista ya estaba visible. Rechaza `not_loaded` si no hay anuncio disponible. |
| `W.tryToShow(slot, cb)` | App Open manual, descrito arriba. |
| `W.hide(slot, cb)` | Oculta un banner o una tarjeta Native sin destruirlos. |
| `W.pause(slot, cb)` y `W.resume(slot, cb)` | Control manual adicional del banner Android. El plugin ya observa el ciclo de vida. iOS pausa el refresco por visibilidad. |
| `W.setRefresh(slot, seconds, cb)` | Cambia el intervalo del banner existente. |
| `W.assets(slot, cb)` | Native cargado. Devuelve campos opcionales headline, body, advertiser, callToAction, price, store y rating más hasIcon, hasMedia e imageCount. Los objetos multimedia permanecen en la vista del SDK. |
| `W.destroy(slot, cb)` | Libera vista, anuncio, loader y temporizadores. Idempotente. |
| `W.destroyAll(cb)` | Libera todos los slots del plugin. No cancela listeners Lua. |

El estado incluye `slot`, `format`, `loaded`, `loading`, `showing`, `destroyed`, `managed`, `autoReload`, `inCooldown` y `cooldownRemainingMs`. Una vista ya creada añade `position`, `width`, `height`, `widthPx`, `heightPx` e `insetPx`. Un banner añade `collapsible`, `autoRefreshEnabled`, `refreshSeconds` y, en Android, `paused`. Espera al layout para utilizar medidas definitivas.

### Visibilidad e impresiones de banners y Native

En un banner o una tarjeta Native, `loaded=true` indica que el puente recibió una carga satisfactoria y el anuncio sigue disponible. El evento `shown` y el estado `showing=true` indican que el plugin hizo visible el contenedor nativo. Puede conservar esas medidas y ese estado aunque el contenido tarde en reaparecer tras un vídeo. El puente no comprueba los píxeles de la creatividad.

Para contar impresiones usa únicamente `impression`. Ocultar y volver a mostrar la misma vista puede emitir otro `shown` sin una nueva impresión. Para ingresos usa `revenue`. No bloquees el regreso al juego esperando ninguno de esos eventos.

Si un banner tarda en reaparecer, conserva su instancia y deja que Wortise gestione el refresco. Comprueba en `W.state` las medidas, `loading`, `autoRefreshEnabled` y, en Android, `paused`. Si el juego llamó a `W.pause` explícitamente, debe equilibrarlo con `W.resume`. Evita pedir otra carga para forzar el refresco, como indican las guías de [Android](https://docs.wortise.com/android-sdk/best-practices/) e [iOS](https://docs.wortise.com/ios-sdk/best-practices/).

## Eventos

| `e.type` | Datos y acción |
|---|---|
| initialized | Estado del SDK. |
| consent, consentChanged | Estado del CMP. Solo consent incluye shown. |
| tracking, location | Igual que la respuesta del permiso de plataforma. |
| loaded | El anuncio terminó de cargar. Un banner puede emitirlo en cada refresco. |
| failed | `phase` load o show, `code`, `message` y estado. En error de presentación restaura el flujo del juego. |
| shown, dismissed | Inicio y fin de pantalla completa. El plugin equilibra la pausa nativa al mostrar, cerrar o fallar. Para vistas se emite shown al hacerlas visibles. |
| layout, hidden | Cambio de medidas u ocultación de una vista. |
| clicked, impression | El SDK notificó una interacción o impresión. |
| completed | `reward={success, amount, label?}`. También puede llegar con success=false. |
| rewarded | Solo una vez por objeto al recibir una finalización satisfactoria. Es el único evento de concesión del plugin. |
| revenue | `revenue={value, currency?, precision?, source?}`. Valor original del SDK sin conversión. Precision puede ser estimated, precise o publisher_defined. |
| destroyed | El slot fue liberado. |
| error | Fallo al procesar un comando, con op, code, message y slot si procede. |

Los eventos del anuncio incluyen `slot` y `format`. El orden de `dismissed` respecto a `completed` no está garantizado por la documentación de Wortise. Reanuda el juego en dismissed o en un fallo de show. Acepta una finalización tardía mientras el slot siga activo. Retirarlo, sustituirlo o cambiar el consentimiento descarta los callbacks posteriores en el flujo de bajo nivel. El controlador utiliza internamente `keepDismissedRewards=true` al actualizar la privacidad para conservar solo los delegados de vídeos ya cerrados que aún esperan confirmación. Guarda una clave de concesión idempotente por transacción si la recompensa tiene valor persistente. El puente no conserva eventos al finalizar el proceso.

## Errores y recuperación

| Código | Acción |
|---|---|
| bad_args, families_required, missing_permission, missing_usage_description | Corrige configuración o parámetros. |
| consent_pending | El CMP terminó pero UMP aún no permite la solicitud. Vuelve a consultar desde una pantalla segura. |
| not_initialized, consent_required, not_ready | Espera el inicio, el CMP o la vista del juego. Con `orientationMismatch`, vuelve a cargar App Open para la nueva orientación. |
| busy | Ya hay una petición, anuncio o diálogo activo, o la ventana de App Open aún no está lista. Consulta `W.state` antes de reintentar. |
| already_initialized | Mantén la configuración de proceso o inicia uno nuevo. |
| unknown_slot, not_loaded, render_error | Comprueba el slot, espera loaded o retira la vista que no se pudo renderizar. |
| cooldown | Consulta `cooldownRemainingMs` en el evento `failed`, en la notificación `error` de un rechazo por cooldown o en el estado del slot anterior. Espera al menos 30 segundos tras un fallo de carga de fullscreen o Native. Cambiar solo el nombre del slot no evita la espera. |
| unsupported, privacy_restricted, mock_disabled | Comprueba plataforma, audiencia, autorizaciones y modo de prueba. |
| sdk_error, timeout, cancelled, unavailable, not_found | Conserva una ruta de juego sin anuncios. Comprueba la instalación y la actividad de la pantalla. |

Los fallos del SDK conservan códigos como `NO_FILL`, `TIMEOUT` y `RENDER_ERROR`. El puente emite un fallo de carga si pasan 90 segundos sin callback y comprueba la presentación a los 10 segundos si no recibió confirmación. Estos plazos no cancelan trabajo interno del proveedor. Evita bloquear la interfaz mientras esperas.

[Callbacks por plataforma](COVERAGE.md) · [Ejemplo Lua](../examples/Ads.lua) · [Comprobaciones](TESTS.md)
