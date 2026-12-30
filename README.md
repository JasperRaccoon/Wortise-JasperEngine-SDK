# Wortise para JasperEngine

**Versión 1.2.1**. Plugin para Android e iOS con un controlador reutilizable en Lua y C++. Incluye App Open, banner, intersticial, rewarded, Native, ingresos por impresión, consentimiento y pruebas. Verificado con **JasperEngine nightly-20261213**. La protección de Android de 1.2.1 se comprobó con la nightly-20261228. El juego entrega la configuración en memoria. Este repositorio no incluye servicios de configuración, credenciales ni binarios de las redes.

- [Controlador compartido, precarga y recompensas](docs/CONTROLLER.md)
- [Consentimiento, ATT y mediación](docs/PRIVACY.md)
- [Instalación, perfiles y compilación](docs/INTEGRATION.md)
- [Banners y tarjetas Native en HTML/CSS](docs/HTML.md)
- [App Open al volver a un juego en Android](docs/API.md#app-open-manual-al-reanudar-android)
- [Referencia de Lua y eventos](docs/API.md)
- [Matriz comprobable de callbacks](docs/COVERAGE.md)
- [Android Release, Billing y mediación](docs/ANDROID_RELEASE.md)
- [Pruebas reproducibles y límites](docs/TESTS.md)
- [Guía para agentes](llms.txt) y [decisiones de integración](docs/DESIGN.md)

## Instalar

Con Python 3.9 o posterior, ejecuta desde este repositorio

```sh
python3 tools/install.py /ruta/al/juego
python3 tools/install.py /ruta/al/juego --check
```

El instalador lee `luaDir` de `project.yaml`, copia los tres módulos Lua y añade `plugins/native/Wortise`. Conserva la configuración del proyecto. Si la audiencia incluye menores, lee los [perfiles de Android](docs/INTEGRATION.md#público-de-android) antes de instalar.

En **Project Settings → Native Plugins → Wortise**, introduce el Google App ID de cada plataforma de destino. Configura Android con mínimo 24, objetivo 36 e Internet Require. Usa iOS 15 o posterior. Los dos identificadores de Google se fijan en la compilación. **La clave Wortise se entrega al iniciar el proceso. Cada carga recibe su propio placement.**

## Probar

Para probar el flujo de juego sin conexión, añade [WortiseProbe.lua](examples/WortiseProbe.lua) a un objeto de la escena y pulsa Play. El resultado correcto es `wortiseProbeResult == "PASS"`. El mock requiere activación explícita. En móvil esta prueba solo consulta el estado y comprueba el rechazo de una carga previa al inicio.

## Protección de batería en Android

Desde 1.2.1 el plugin evita un cierre de DT Exchange (Fyber) cuando Android entrega un aviso de batería con datos ilegibles. La red sigue activa. Reinstala el plugin y vuelve a exportar. **Si el juego no tiene su propia clase `Application`, no tiene que cambiar nada más.** Si la tiene, sigue la [guía de instalación](docs/INTEGRATION.md#clase-application-en-android).

## Usar el controlador

Crea una sesión por aplicación. El controlador inicia el CMP cuando el juego indica que puede abrir formularios. En iOS pide ATT cuando corresponde. Incluye la explicación de privacidad del juego con `--att-description` o en el plist final. Para C++ usa `python3 tools/export_cpp.py "$BUILD/generated"` y añade el directorio generado a tus includes.

```lua
local W = require("wortise")
local ads = W.controller({
    init = {appKey=config.appKey, test=true},
    att = true,
    placements = {coins={format="rewarded"}},
})

-- En la actualización del juego, antes de atender los botones.
local function update(safeForPrompts, safeForAds, justResumed)
    ads:tick({
        nowMs=math.floor(Engine.systemTime*1000), resumed=justResumed,
        foreground=Engine.isVisible, focused=Engine.isFocused,
        canPrompt=safeForPrompts, canShow=safeForAds,
    })
    while true do
        local event = ads:poll()
        if not event then break end
        if event.type == "rewarded" then grantOnce(event.attemptId) end
    end
end

-- En el botón del vídeo. El juego asigna un identificador de transacción único.
local function onWatch(transactionId)
    return ads:show("coins", transactionId)
end
```

La precarga empieza tras confirmar el permiso para solicitar anuncios. Desactivar la personalización permite continuar cuando Google admite la solicitud. Si el formulario falla se consulta el permiso previo de UMP. Si aún no hay autorización, puedes utilizar una [promoción local sin rastreo](docs/PRIVACY.md) mientras se reintenta. No hay garantía de inventario.

El controlador renueva anuncios caducados, respeta los plazos del proveedor y conserva las recompensas tardías. Wortise administra los reintentos de banner. En prueba, omitir `adUnitId` elige la [unidad pública](https://docs.wortise.com/test-ad-units/). En producción pasa `test=false` e inyecta cada `adUnitId`.

Consulta [la referencia del controlador](docs/CONTROLLER.md) y los ejemplos en [Lua](examples/Controller.lua) y [C++](examples/Controller.cpp). También se conserva la [API de bajo nivel](docs/API.md). Elige una gestión de sesión por juego.

**Si usas App Open manual en Android**, con la API de bajo nivel desde 1.1.2 consulta `W.state(slot)` al volver al juego. Espera a `presentationReady=true` mientras el jugador siga esperando. Una presentación inmediata desde `onResume` puede recibir `busy` durante el giro desde Inicio. El [ejemplo Lua](examples/AppOpenOnResume.lua) limita los reintentos y descarta el intento cuando el jugador interviene. Actualiza el plugin completo y vuelve a exportar Android.

## Colocar un anuncio en HTML

Con el controlador usa `ads:bindHtml(nombre, doc, selector)` antes de habilitar la ubicación. Para la API de bajo nivel, reserva un hueco en un documento de pantalla con `<div id="anuncio"></div>`. Usa la versión 1.1.1 o posterior en Android para que los bordes acompañen al anuncio al desplazar la lista. En el script del mismo GameObject, después del consentimiento, usa

```lua
local W = require("wortise")
local doc = UIDocument(self.scene, self.entity)
self.ad = W.bindHtml(doc, "#anuncio", {
    slot = "noticias", format = "banner", size = "mediumRectangle",
    adUnitId = config.noticias,
})
```

El banner 300 × 250 sigue el desplazamiento del documento. El SDK ajusta el hueco, oculta la vista cuando se recorta y la recupera sin otra carga. Para una tarjeta usa `format="native"`, omite `size` y da al hueco el ancho deseado en CSS. Llama a `self.ad:destroy()` al salir. Consulta [cómo manejar listas y ventanas superpuestas](docs/HTML.md) y el ejemplo [HTML](examples/HtmlAds.html) y [Lua](examples/HtmlAds.lua).
