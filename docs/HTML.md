# Anuncios dentro de un documento HTML

Disponible desde **Wortise para JasperEngine 1.1.0** para Android e iOS. El juego reserva un elemento vacío en un documento HTML de pantalla. Lua sigue su posición y la vista de Wortise se centra sobre él. El SDK de cada plataforma conserva los medios, los controles de privacidad, los toques, las impresiones y los clics.

**En Android usa 1.1.1 o posterior.** Esta revisión corrige el recorte de los bordes de banners y tarjetas durante el desplazamiento. Si usas 1.1.0, [actualiza el plugin](INTEGRATION.md#copiar-el-plugin), exporta y vuelve a compilar el juego. La API Lua sigue igual.

Para la sesión 1.2.0, vincula una ubicación desactivada mediante `ads:bindHtml(nombre, doc, selector)`, actívala y usa `ads:visible(nombre, visible)`. El [controlador](CONTROLLER.md) conserva el banner al fallar una carga y admite también `place` con medidas del HUD en píxeles. La siguiente referencia describe la API de bajo nivel.

## Primera integración

1. [Instala el plugin](INTEGRATION.md) y vuelve a exportar el juego. El instalador incluye `wortise.lua`, `wortise_html.lua` y `wortise_controller.lua`. Los ejemplos se copian por separado.
2. En un documento de pantalla con la escena en modo Overlay u Overlay Above Layers, reserva un hueco. Evita poner botones, enlaces, márgenes negativos u otros controles dentro o encima del hueco.
3. Tras el inicio y el consentimiento, crea **un vínculo por hueco**. El vínculo carga y presenta el anuncio. No necesita llamadas por fotograma desde el juego.
4. Libera el vínculo al salir de la pantalla. Si vuelves a abrir el consentimiento, espera a que termine antes de crear otros vínculos.

Un banner en una lista desplazable puede usar este HTML.

```html
<style>
  body { margin: 0; }
  #lista { height: 100vh; overflow-y: auto; overflow-x: hidden; }
  #anuncio { width: 300px; height: 250px; margin: 32px auto; }
</style>
<div id="lista">
  <article>Noticias de la semana</article>
  <div id="anuncio"></div>
  <article>Próximos desafíos</article>
</div>
```

En el script del mismo GameObject llama a esta función una vez que el documento y el CMP estén listos. En modo de prueba puedes omitir `unidad`. En producción pasa el ID de la unidad de banner de la plataforma correspondiente.

```lua
local W = require("wortise")

function Noticias:abrir(unidad)
    local doc = UIDocument(self.scene, self.entity)
    self.ad = W.bindHtml(doc, "#anuncio", {
        slot = "noticias-principal",
        format = "banner",
        size = "mediumRectangle",
        adUnitId = unidad,
    })
end

function Noticias:onDestroy()
    if self.ad then self.ad:destroy() end
end
```

Si usas `<script type="text/lua">`, el primer argumento puede ser el global `document`. Para controlar explícitamente la salida, los cambios de escena y las recargas, el ejemplo usa un ScriptInstance.

## Elegir el formato

- **Banner MREC**. Es el predeterminado de `bindHtml`. Mide 300 × 250 dp en Android o puntos en iOS. Puedes elegir otro [tamaño de banner](API.md#banners-y-tarjetas), también `inline`. Si el tamaño depende del ancho y quieres solicitar otro tras una rotación, destruye y vuelve a crear el vínculo en una transición apropiada.
- **Native**. Establece `#anuncio { width: 90%; margin: 32px auto; }` y usa el código de abajo en lugar del banner. La tarjeta aprovecha el ancho CSS y mide su altura con los recursos de la creatividad. El área de medios necesita al menos 120 dp o puntos de ancho, más los 16 del relleno de la plantilla. Para cambiar colores, tipografía o componentes del anuncio edita la [plantilla de la plataforma](API.md#banners-y-tarjetas). Las reglas CSS controlan el hueco y el resto de la página.

```lua
self.ad = W.bindHtml(doc, "#anuncio", {
    slot = "noticias-tarjeta",
    format = "native",
    adUnitId = unidadNative,
})
```

El selector se evalúa dentro del documento. Usa identificadores únicos en listas. Si el diseño reemplaza el nodo, el vínculo encuentra el primero que vuelva a coincidir. Cada vínculo conserva su propio anuncio y necesita un slot libre. Para cambiar la unidad libera el anterior con `ad:destroy()`.

## Medidas y visibilidad

El CSS de JasperEngine trabaja en unidades del documento. Un píxel CSS puede ocupar varios píxeles de pantalla o una fracción de uno. El módulo usa `getBoundingClientRect()`, el tamaño del Canvas Scaler de la escena, `Engine.viewRect`, el tamaño de pantalla y `Screen.safeAreaPixels`. Así respeta el origen del área de juego aunque haya bandas negras, recorte o distinta escala en cada eje.

- Con `autoSize=true` (predeterminado), el SDK mide primero con la vista oculta. Después ajusta el ancho y la altura del banner en CSS, o solo la altura para Native. Al destruir el vínculo restaura las propiedades en línea que todavía tengan el valor escrito por el SDK. Deja un ancho positivo, evita bordes y rellenos en el hueco y usa un contenedor exterior para decorar. Con flex, evita que el hueco se contraiga.
- Con `autoSize=false`, el juego establece ambas dimensiones. El anuncio debe caber entero. Si sobra espacio se centra, y si falta se oculta. Las vistas conservan su tamaño nativo.
- El motor evalúa la geometría en `Engine.onDraw`. Las órdenes se envían al hilo de interfaz cuando cambia la posición, la medida o la visibilidad. El movimiento se agrupa si hay una orden pendiente y una ocultación puede adelantarse a su respuesta. La sincronización es asíncrona y puede haber un pequeño desfase durante un desplazamiento rápido.
- El vínculo se oculta cuando falta el nodo, la página está desactivada, el hueco está parcialmente recortado por un contenedor con scroll, sale del área segura o se abre un `dialog[open]` en el mismo documento. Vuelve a aparecer cuando cabe y está visible. Un cambio de visibilidad conserva el anuncio. Los refrescos de banner siguen a cargo del proveedor.
- La vista nativa recibe los toques que empiezan en ella. Deja espacio libre a los lados o entre elementos para iniciar el desplazamiento de la lista. No reenvíes activaciones al anuncio ni superpongas controles del juego sobre él.

### Otros menús y capas

El SDK no conoce la oclusión arbitraria de otros documentos, paneles, sprites, escenas o elementos con `z-index`. Cuando tu juego abre una ventana personalizada, oculta la publicidad antes de mostrarla.

```lua
self.ad:setVisible(false)
-- Abrir el menú y, cuando se cierre, volver a permitir el anuncio.
self.ad:setVisible(true)
```

También puedes indicar `when = function() return not self.menuAbierto end` en la configuración. Devuelve un booleano sin efectos secundarios. Si cambias la condición y necesitas evaluarla en ese momento, usa `self.ad:sync()`.

Usa rectángulos sin rotación, máscaras ni transformaciones de perspectiva. Se admiten desplazamientos y traslaciones en pantalla. El vínculo permanece oculto para documentos en textura, en el mundo 3D, con la escena en modo Camera o sin interacción. Los anuncios desplegables, la posición fija y los márgenes de `W.load` son incompatibles con el anclaje HTML. En su lugar usa el contenedor CSS para posicionar el hueco.

## Diagnóstico

El callback opcional de `W.bindHtml` confirma la aceptación de la carga. Los resultados del proveedor se reciben con `W.on`. El controlador informa de `showing`, `destroyed` y `reason`.

| Estado o código | Qué comprobar |
|---|---|
| `loading` | Espera el resultado de red. |
| `visible` | El contenedor nativo está colocado. El contenido puede tardar en reaparecer tras un vídeo. Consulta [visibilidad e impresiones](API.md#visibilidad-e-impresiones-de-banners-y-native). |
| `hidden` | Revisa el selector, visibilidad del documento, recortes, diálogos, foco y la condición `when`. |
| `too_small` | Es normal durante la medición inicial. Si persiste, revisa el tamaño CSS y el espacio disponible. |
| `unsafe`, `viewport`, `invalidated` | La vista nativa detectó insets, cambio de tamaño o una transición. Tras un cambio de geometría se vuelve a evaluar el hueco. |
| `overlap` | Se superpone con otro anuncio visible. Deja una separación real entre ambos huecos. |
| `busy` | El slot ya estaba ocupado al vincularlo, o hay una presentación temporal en curso. Consulta `ad.destroyed`. |
| `document_error` | Comprueba el objeto UIDocument, la condición Lua y la versión de JasperEngine. |
| Fallo de carga de banner | El vínculo sigue activo. Conserva la vista y espera el siguiente `loaded` del proveedor. |
| `destroyed` u otro fallo terminal | El vínculo terminó. Retira el hueco si conviene. Para reintentar respeta el tiempo de espera del proveedor. |

En caso de `failed` o rechazo de carga, el vínculo finaliza. No reintenta por fotograma. `W.state(slot, cb)` devuelve las últimas medidas y la ubicación del anuncio en píxeles mientras exista. Consulta la [referencia completa](API.md#anclaje-a-un-elemento-html).

## Ejemplo y pruebas

Copia [HtmlAds.html](../examples/HtmlAds.html) a la carpeta de recursos y [HtmlAds.lua](../examples/HtmlAds.lua) al directorio Lua. Crea un UI Document con el HTML, ponle el nombre `HtmlAds` y adjunta el script al mismo GameObject.

```lua
-- Después del CMP. Usa nil como unidad únicamente con test=true.
local panel = GameObject.find("HtmlAds"):getScript("HtmlAds")
panel:open("noticias", "banner", unidad, false)
-- Para sustituirlo por una tarjeta, llama a panel:open con "native" y su unidad.
-- Para salir de la pantalla usa panel:close().
```

En Play, prepara el [mock explícito](API.md#casos-de-prueba-sin-red-en-el-editor) y pasa `true` como cuarto argumento para ver el hueco de prueba. En el mock cada dp o punto equivale a un píxel de pantalla y la altura de una tarjeta es sintética. En dispositivos se mide la vista de la plataforma. Los [runners móviles](TESTS.md) usan objetos locales y no solicitan anuncios.
