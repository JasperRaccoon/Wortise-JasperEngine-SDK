# Wortise para JasperEngine

Plugin nativo con una API Lua para Android e iOS. Incluye App Open, banner, intersticial, rewarded, Native, ingresos por impresión, consentimiento y pruebas. Verificado con **JasperEngine nightly-20261213**. El juego entrega la configuración en memoria. Este repositorio no incluye servicios de configuración, credenciales ni binarios de las redes.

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

El instalador lee `luaDir` de `project.yaml`, copia el módulo y añade `plugins/native/Wortise`. Conserva la configuración del proyecto. Si la audiencia incluye menores, lee los [perfiles de Android](docs/INTEGRATION.md#público-de-android) antes de instalar.

En **Project Settings → Native Plugins → Wortise**, introduce el Google App ID de cada plataforma de destino. Configura Android con mínimo 24, objetivo 36 e Internet Require. Usa iOS 15 o posterior. Los dos identificadores de Google se fijan en la compilación. **La clave Wortise se entrega al iniciar el proceso. Cada carga recibe su propio placement.**

## Probar

Para probar el flujo de juego sin conexión, añade [WortiseProbe.lua](examples/WortiseProbe.lua) a un objeto de la escena y pulsa Play. El resultado correcto es `wortiseProbeResult == "PASS"`. El mock requiere activación explícita. En móvil esta prueba solo consulta el estado y comprueba el rechazo de una carga previa al inicio.

Para solicitar anuncios de prueba en móvil, inicia una vez desde una pantalla activa y registra los eventos antes de cargar.

```lua
local W = require("wortise")

local function start(appKey, grantReward, reportError)
    local listener = W.on(function(e)
        if e.slot ~= "continue-1" then return end
        if e.type == "rewarded" then grantReward(e.slot) end
        if e.type == "failed" then reportError(e.code) end
    end)
    W.initialize({appKey=appKey, test=true}, function(_, _, code)
        if code then return reportError(code) end
        W.requestConsent(function(_, _, cmpError)
            if cmpError then return reportError(cmpError) end
            W.load({slot="continue-1", format="rewarded"}, function(_, _, loadError)
                if loadError then reportError(loadError) end
            end)
        end)
    end)
    return listener
end

-- Llama a esta función solo al pulsar el botón de continuar.
local function onContinue(onUnavailable)
    W.isLoaded("continue-1", function(ready)
        if not ready then return onUnavailable() end
        W.show("continue-1", function(_, _, code)
            if code then onUnavailable() end
        end)
    end)
end
```

En modo de prueba, omitir `adUnitId` elige la [unidad pública del formato](https://docs.wortise.com/test-ad-units/).
En producción, usa `test=false` de forma explícita e inyecta cada `adUnitId`. El juego debe controlar los límites de frecuencia, la elegibilidad y la persistencia de los premios. Libera el slot con `W.destroy` y la suscripción con `W.off` cuando ya no esperes eventos.

El [ejemplo de integración](examples/Ads.lua) incluye los cinco formatos, ATT opcional, placements dinámicos, cierre de sesión de la escena y manejo de errores.

**Si usas App Open manual en Android**, desde 1.1.2 consulta `W.state(slot)` al volver al juego. Espera a `presentationReady=true` mientras el jugador siga esperando. Una presentación inmediata desde `onResume` puede recibir `busy` durante el giro desde Inicio. El [ejemplo Lua](examples/AppOpenOnResume.lua) limita los reintentos y descarta el intento cuando el jugador interviene. Actualiza el plugin completo y vuelve a exportar Android.

## Colocar un anuncio en HTML

Reserva un hueco en un documento de pantalla con `<div id="anuncio"></div>`. Usa la versión 1.1.1 o posterior en Android para que los bordes acompañen al anuncio al desplazar la lista. En el script del mismo GameObject, después del consentimiento, usa

```lua
local W = require("wortise")
local doc = UIDocument(self.scene, self.entity)
self.ad = W.bindHtml(doc, "#anuncio", {
    slot = "noticias", format = "banner", size = "mediumRectangle",
    adUnitId = config.noticias,
})
```

El banner 300 × 250 sigue el desplazamiento del documento. El SDK ajusta el hueco, oculta la vista cuando se recorta y la recupera sin otra carga. Para una tarjeta usa `format="native"`, omite `size` y da al hueco el ancho deseado en CSS. Llama a `self.ad:destroy()` al salir. Consulta [cómo manejar listas y ventanas superpuestas](docs/HTML.md) y el ejemplo [HTML](examples/HtmlAds.html) y [Lua](examples/HtmlAds.lua).
