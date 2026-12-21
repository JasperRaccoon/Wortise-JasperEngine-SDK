# Controlador de anuncios para Lua y C++

Desde la versión 1.2.0 se puede crear una sesión de publicidad por proceso. El controlador administra los cinco formatos, el consentimiento, ATT y el inventario. Los juegos eligen las oportunidades de presentación y registran sus propias recompensas. Los dos lenguajes ejecutan [la misma política](../lua/wortise_controller.lua).

- [Ejemplo en Lua](../examples/Controller.lua) con menú, banner, vídeo, tarjeta HTML y promoción local.
- [Ejemplo en C++](../examples/Controller.cpp) con la API de JasperEngine y un rectángulo medido por el HUD.
- [Instalación](INTEGRATION.md) y [auditoría de privacidad de iOS](PRIVACY.md).

## Arranque

Instala el plugin nativo y sus dependencias. Proporciona los Google App ID al exportar. Inyecta la clave de Wortise al iniciar y los identificadores de unidad por plataforma. El modo de prueba es el predeterminado. Para producción, define `test=false` y especifica `adUnitId` para cada placement. Omite las ubicaciones que el juego no utilice. Conserva la sesión entre escenas.

### Lua

```lua
local W = require("wortise")
local ads = W.controller({
    init = {appKey=config.appKey, test=true},
    att = true,
    placements = {
        coins = {format="rewarded"},
        level = {format="interstitial", enabled=false},
        menu = {format="banner", size="adaptive", position="bottom", enabled=false,
                refreshSeconds=60, localAsset="promocionLocal"},
    },
})
```

En Play usa `init={appKey="editor", mock=true, test=true}`. La sesión instala su propio listener. No crees un segundo controlador ni invoques por separado `initialize`, el CMP, ATT o los comandos de inventario para los mismos anuncios.

En cada actualización, después de leer el estado del juego y antes de aceptar una oportunidad, ejecuta algo equivalente a

```lua
local automatic = store.synced and not store.noAds()
ads:enable("level", automatic)
ads:enable("menu", automatic)
ads:tick({
    nowMs=math.floor(Engine.systemTime*1000),
    foreground=Engine.isVisible, focused=Engine.isFocused,
    resumed=justResumed, canPrompt=onSplashOrMenu and not store.busy,
    canShow=not store.busy and not modalOpen,
})
local banner = ads:status("menu")
ads:visible("menu", menuVisible and automatic and fitsReservedSpace(banner))
while true do
    local e = ads:poll()
    if not e then break end
    if e.type == "rewarded" and e.name == "coins" then
        grantCoinsOnce(e.attemptId)
    elseif e.type == "dismissed" or (e.type == "failed" and e.phase == "show") then
        resumeGame(e.name)
    end
end
```

En el botón del vídeo llama a `ads:show("coins", transactionId)`. En una pausa natural y solo cuando lo permitan los límites del juego, llama a `ads:show("level")`. Un resultado falso deja pasar la oportunidad. Nunca programes otra aparición al recibir `loaded` por una pulsación pasada.

### C++ nativo

En la preparación de la compilación, exporta la cabecera a una carpeta de includes del juego. Si utilizas un archivo Git parcial, incluye `cpp/WortiseController.hpp`, `tools/export_cpp.py` y `lua/wortise_controller.lua` además de `plugins/native/Wortise`.

```sh
python3 tools/export_cpp.py "$BUILD/generated"
python3 tools/export_cpp.py "$BUILD/generated" --check
```

También puedes usar `tools/install.py GAME --cpp-dir src/generated`. La cabecera resultante incorpora el código de la política en tiempo de compilación. Usa `NativeBridge`, `LuaJson` y la biblioteca Lua 5.4 de JasperEngine en un estado privado. No hace falta que el proyecto cargue scripts del juego ni lea ficheros en ejecución. Utiliza las rutas include y las bibliotecas de la misma versión del motor. El archivo fuente en `cpp/` es una plantilla.

```cpp
#include "WortiseController.hpp"
using Json = wortise::Controller::Json;
wortise::Controller ads(Json{
    {"init", {{"appKey",key}, {"test",true}}},
    {"att",true},
    {"placements",{
        {"coins",{{"format","rewarded"}}},
        {"launch",{{"format","appOpen"},{"enabled",false}}}
    }}
});
```

Usa `ads.tick(frame)` con los mismos campos que en Lua. Recorre los eventos con `for (auto e=ads.poll(); !e.is_null(); e=ads.poll())`. La llamada `ads.show("coins", transactionId)` devuelve un booleano. Todos los métodos se usan en el hilo del juego. Mantén vivo el controlador hasta procesar las recompensas pendientes y llama a `stop()` antes de liberar el motor. Un `AsyncOwner` opcional en el constructor debe durar toda la sesión.

## Contrato de la sesión

| Método | Comportamiento |
|---|---|
| `tick(frame)` | Drena respuestas y eventos, revisa plazos y precarga lo habilitado. Se llama incluso fuera del menú. |
| `poll()` | Extrae el evento siguiente o devuelve nil en Lua y null en C++. Vacía la cola cada fotograma. |
| `enable(name, bool)` | Activa la precarga o retira el inventario. No interrumpe una presentación en curso ni descarta el crédito tardío. |
| `ready(name)` | Verifica que hay inventario y se permite presentar ahora. El nativo comprueba de nuevo al mostrar. |
| `show(name [, attemptId])` | Envía una sola petición inmediata para una pantalla completa disponible. True confirma el envío. El resultado llega por eventos. |
| `visible(name, bool)` | Muestra u oculta un banner o tarjeta. Un true mantiene la intención de mostrar al cargar. Pasa false al salir del menú o abrir otro panel. |
| `place(name, rect)` | Coloca una vista con `manualLayout=true` en el rectángulo medido. Usa `visible(name,false)` para retirarla de inmediato. |
| `bindHtml(name, doc, selector [, options])` | Solo Lua. Vincula una vista inactiva **antes** de su carga. Acepta `when` y `autoSize`. |
| `unbindHtml(name)` | Solo Lua. Deshabilita la vista y suelta el documento. Para otra escena vuelve a vincular y habilitar. |
| `privacy()` | Desde un botón de ajustes con foco y `canPrompt=true`. Retira inventario y vuelve a comprobar las decisiones antes de la siguiente carga. Devuelve false si no puede iniciar ahora. |
| `status()` | Devuelve `phase`, `platform`, `prompting`, `active`, `retryAtMs`, `canRequestAds` efectivo del controlador y `consent` con el último estado del proveedor. |
| `status(name)` | Devuelve `enabled`, `state`, `loaded`, `ready`, `slot`, `showing`, tamaño disponible en píxeles y `retryAtMs`. Puede incluir `localAsset`, `placing`, `placement`, `presentationReady` y `resumeRemainingMs`. |
| `stop()` | Libera inventario y suscripciones de la sesión. Devuelve false si hay una presentación o un crédito pendiente. Sigue llamando a tick y poll en ese caso. |

### Entradas por fotograma

- `nowMs` debe aumentar o mantenerse. Usa tiempo monotónico real en milisegundos, incluido el paso por segundo plano. No sumes deltas del menú.
- `foreground` y `focused` requieren true para iniciar, cargar o mostrar. Si se suspende la actualización, envía `resumed=true` una vez en el primer fotograma de vuelta. El controlador vuelve a consultar los permisos.
- `canPrompt=true` permite formularios. Actívalo al comienzo en una vista segura, en ajustes y en el menú cuando corresponda. Apágalo durante la partida y las compras. Nunca esperes a que haya publicidad para dejar jugar.
- `canShow=true` autoriza la presentación en la interfaz actual. `canLoad=false` suspende precargas nuevas sin borrar el inventario. La precarga está activa por defecto.
- Para un jugador sin publicidad, desactiva los formatos automáticos. El juego decide si ofrece vídeos voluntarios. Aplica sus propias reglas de frecuencia, navegación, interacción, compras y regreso desde Inicio.

### Privacidad y precarga

El controlador inicia Wortise, pide al proveedor que consulte el CMP cuando proceda y comprueba `finished` y `canRequestAds`. En iOS pide ATT por defecto para una audiencia apta si la personalización está permitida y el estado sigue en `notDetermined`. Espera al foco y vuelve a consultar el permiso. Un rechazo de ATT permite continuar sin IDFA. `att=false` desactiva la solicitud propia. Las fases son `initialize`, `consent`, `tracking`, `check`, `ready` y `stopped`. Si el plugin nativo es anterior a 1.2.0 y no devuelve `canRequestAds`, el controlador detiene los formularios en la fase `incompatible` con el código `update_native_plugin`. Actualiza los archivos nativos y vuelve a compilar.

Un fallo de conexión vuelve a consultar UMP. Se usa una decisión anterior solo si UMP aún la acepta. Que la personalización esté desactivada no impide pedir inventario elegible. Si UMP no autoriza solicitudes, `privacyPending` incluye el próximo plazo. Se reintenta a los 30, 60, 120 y hasta 240 segundos con una vista segura. Una decisión nueva invalida creatividades preparadas antes del cambio. Muestra el acceso de ajustes cuando `status().consent.privacyOptionsRequired` sea true. Consulta [qué puede mostrarse sin consentimiento](PRIVACY.md).

Para promociones propias, una ubicación no recompensada puede definir `localAsset` con un nombre de recurso incluido en el juego. Cuando falle la inicialización o falte autorización, `status(name).localAsset` lo ofrecerá si el juego permite mostrar y no hay otro diálogo. El juego pinta ese recurso en su espacio reservado y lo retira cuando el campo desaparezca. Por ejemplo, el [menú Lua](../examples/Controller.lua) usa un elemento vacío `<div id="house-ad" style="display:none;pointer-events:none"></div>` y texto localizado proporcionado por el juego, con la indicación «Publicidad». Usa solo contenido empaquetado, sin red, identificadores, enlaces, medición ni recompensas. El controlador nunca genera impresiones o ingresos de red para esa promoción. Sin recurso proporcionado no hay campaña local.

### Reintentos y caducidad

El controlador acepta las opciones de [carga](API.md) salvo `slot`, `htmlId`, `managed` y `autoReload`, que controla la sesión. Usa App Open manual. Cada precarga tiene un slot nuevo. Las unidades se configuran al construir la sesión. El juego puede activar o desactivar ubicaciones por separado.

- Intersticial, rewarded, App Open y Native se retiran a los 50 minutos desde la solicitud por defecto. El campo opcional `ttlMs` acepta de 30.000 a 3.300.000 ms. Los anuncios en pantalla completa ya iniciados se dejan terminar. Cada 30 s se comprueba la disponibilidad de las pantallas completas preparadas. Un anuncio inválido o caducado se repone en primer plano.
- Tras un fallo se utiliza el mayor plazo entre `cooldownRemainingMs` del proveedor y la espera progresiva de 30, 60, 120 y 240 segundos. Se respeta un plazo nativo incluso si supera los cuatro minutos. Un fallo de ventana o una vista aún no disponible se trata por separado.
- Un banner conserva su vista tras un fallo de carga o refresco. El estado `providerRetry` espera al próximo `loaded` del proveedor. No uses un temporizador propio para destruirlo y recargarlo. La política anterior de caducidad excluye los banners.
- En Android se comprueba la disponibilidad de la ventana de App Open al reanudar y se respeta el margen nativo de 500 ms. Solo el juego decide si la oportunidad sigue vigente. Un `busy` no consume el anuncio ni programa una presentación. Cancela la oportunidad ante entrada del jugador, compra o navegación. [Detalles del regreso](API.md#app-open-manual-al-reanudar-android).

### Recompensas

Pasa un `attemptId` único, sin datos personales, en cada vídeo. Solo `rewarded` con `reward.success=true` concede el premio. El evento lleva `name`, `slot`, `attemptId` y `reward`. El controlador ignora duplicados y rechaza reutilizar el identificador de un intento aceptado durante la sesión. Después de `dismissed` reanuda el juego y permite la siguiente precarga. Un vídeo cerrado sin confirmación conserva su delegado hasta 120 s. `lateRewardMs` se configura por sesión entre 30.000 y 600.000 ms. Las respuestas acumuladas durante una pausa se procesan antes de purgar el delegado. Un resultado negativo o `rewardExpired` cierra la espera sin conceder nada.

Guarda la transacción y su premio de forma atómica en el juego. No otorgues por `completed`, `dismissed`, impresión o retorno del botón. Si se cierra el proceso, se destruye la actividad o la red responde tras el plazo, no hay garantía de recuperación. Para saldos persistentes considera verificación en servidor cuando la red la ofrezca.

### Vistas nativas

Para Lua, usa una ubicación `{format="native",enabled=false}`, llama a `ads:bindHtml("news", doc, "#native-ad")`, habilítala y controla su visibilidad. El vínculo observa el desplazamiento, la geometría y el recorte. Para retirar otra capa del menú, oculta la tarjeta antes de cubrirla. Ver [HTML y CSS](HTML.md).

Para un HUD medido por el juego declara `manualLayout=true` en la ubicación de banner o Native. Omite `position`, `margin` y `collapsible`. Cuando `ready(name)` sea true, llama a `place` con `xPx`, `yPx`, `widthPx`, `heightPx`, `screenWidthPx` y `screenHeightPx`, todos enteros físicos. El rectángulo debe estar completamente expuesto. Un true acepta la medición. Comprueba `showing` y `placement` en el resultado de `status(name)` o en `layout`. Si cambia mientras hay una petición pendiente vuelve a medir. Un área fuera de pantalla retira la vista. Tras una pausa entrega medidas nuevas. No superpongas botones ni modifiques la creatividad.
