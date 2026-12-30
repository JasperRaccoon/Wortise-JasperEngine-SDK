# Instalación y compilación

## Antes de empezar

El SDK se distribuye como código fuente. Se ha probado con JasperEngine nightly-20261213, Gradle 9.6.0, Android Gradle Plugin 9.4.1, JDK 21 y Xcode 26.6. El modo fuente incluye el módulo Gradle `np-Wortise` y añade los archivos Swift al destino iOS. Los binarios de Wortise se resuelven desde sus repositorios públicos.

| Dato | Momento | Origen |
|---|---|---|
| Paquete Android y bundle ID iOS | Al compilar | Ajustes del juego |
| Google App ID de Android | Al compilar | Campo Google App ID del panel, formato con `~` |
| Google App ID de iOS | Al compilar | Campo equivalente de la aplicación iOS |
| App key o asset key de Wortise | Al iniciar | `W.initialize({appKey=...})` con la clave de la plataforma actual |
| Ad unit ID de Wortise | En cada solicitud | `W.load({slot=...,format=...,adUnitId=...})` |
| Slot | Durante la sesión | Identificador local y no sensible elegido por el juego |

El plugin no descarga configuración. Puedes pasar tablas ya disponibles en el juego o datos entregados por su propio sistema de configuración. No cargues código remoto, claves privadas ni tokens de administración. Los datos incluidos en el paquete son visibles para quien lo inspeccione. No imprimas el contenido de las solicitudes en logs.

## Copiar el plugin

```sh
python3 tools/install.py /ruta/al/juego
```

También puedes copiar `plugins/native/Wortise/` a la misma ruta bajo la raíz del proyecto y los tres archivos `lua/wortise.lua`, `lua/wortise_html.lua` y `lua/wortise_controller.lua` a la carpeta Lua de ese proyecto. El nombre **Wortise** debe conservarse, ya que el exportador lo usa para el namespace de recursos. Para un `luaDir` no estándar usa `--lua-dir scripts/lua`, relativo a la raíz del proyecto. El módulo se importa con `require("wortise")`.

Para C++ puedes añadir `--cpp-dir src/generated` o generar solo la cabecera con `python3 tools/export_cpp.py "$BUILD/generated"`. El [controlador](CONTROLLER.md) comparte la lógica entre C++ y Lua y admite documentos HTML o rectángulos medidos por el juego.

**Migración a 1.2.0**. Vuelve a exportar ambas plataformas. La API nativa comprueba ahora el permiso de Google al cargar y mostrar. Trata `consent_pending` como una decisión pendiente. Si adoptas el controlador, elimina los bucles de precarga y reintento anteriores y el segundo listener de concesión de premios. Mantén los límites de frecuencia, filtros de compra, geometría, contabilidad del premio y cancelaciones de oportunidades del juego.

**Migración a 1.2.1**. Reinstala el plugin con `--force`, manteniendo tus otros argumentos, y vuelve a exportar Android. La API de Lua, C++ e iOS no cambia. Si el juego declara su propia clase `Application`, lee [cómo conservarla](#clase-application-en-android).

Si actualizas desde la versión 1.0, revisa los cambios locales, especialmente si personalizaste la tarjeta. Instala el plugin y los tres módulos de la misma versión. Vuelve a exportar y compilar para incorporar la operación nativa de [anclaje a HTML](HTML.md) en Android e iOS. Los anuncios con posición fija conservan su API.

`--check` comprueba contenidos sin escribir. Al actualizar, revisa diferencias y añade `--force` para reemplazar los archivos del SDK. El instalador conserva archivos ajenos y nunca borra versiones antiguas ni edita `project.yaml`. Al migrar desde otro wrapper, elimina las dependencias, clases y entradas duplicadas de aquel wrapper. Mantén una única integración de Google Mobile Ads por plataforma.

## Público de Android

Selecciona la variante del juego en el momento de instalar. Usa el mismo argumento en futuras comprobaciones y actualizaciones.

```sh
python3 tools/install.py /ruta/al/juego --audience general
python3 tools/install.py /ruta/al/juego --audience mixed
python3 tools/install.py /ruta/al/juego --audience children
```

| Opción | Artefacto | Política del puente |
|---|---|---|
| general, predeterminada | android-sdk 1.8.0 | Rechaza `childDirected=true`. Los datos opcionales están desactivados de serie. |
| mixed | android-sdk-families 1.8.1 | Por defecto trata la edad desconocida como menor. Admite G y PG. El juego declara explícitamente un adulto con `childDirected=false`. |
| children | android-sdk-families 1.8.1 | Exige `childDirected=true` y G, ambos predeterminados. Incluye la regla de eliminación de `AD_ID`. |

Los perfiles Families retiran los repositorios adicionales de mediación y desactivan la interfaz de datos opcionales y de ubicación. Verifica los adaptadores y permisos del paquete **final** si hay otros plugins. El perfil del instalador es específico de Android. En iOS proporciona siempre los ajustes de privacidad que correspondan a tu audiencia antes de iniciar. El plugin no determina la edad del usuario.

Consulta [Families en Android](https://docs.wortise.com/android-sdk/families/) y [privacidad en iOS](https://docs.wortise.com/ios-sdk/privacy/).

## Ajustes de JasperEngine

Guarda los valores en **Project Settings → Native Plugins → Wortise**. En un proyecto nuevo, el fragmento correspondiente de `project.yaml` tiene esta forma. Integra los campos en la sección existente.

```yaml
nativePlugins:
  Wortise:
    GOOGLE_APP_ID_ANDROID: "<Google App ID para Android>"
    GOOGLE_APP_ID_IOS: "<Google App ID para iOS>"
```

El editor requiere solo el ID del destino correspondiente. Una exportación de todas las plataformas necesita los dos. Para pruebas usa los identificadores públicos de ejemplo de [Google Android](https://developers.google.com/admob/android/quick-start) y [Google iOS](https://developers.google.com/admob/ios/quick-start). Los proyectos de prueba del repositorio contienen exclusivamente esas muestras públicas.

Un agente conectado al editor puede ejecutar `set_project_settings` con este cuerpo, reemplazando los marcadores desde el entorno autorizado.

```json
{
  "values": {
    "native_plugins.Wortise.GOOGLE_APP_ID_ANDROID": "<android>",
    "native_plugins.Wortise.GOOGLE_APP_ID_IOS": "<ios>",
    "android.min_sdk": 24,
    "android.target_sdk": 36,
    "android.internet_access": "require",
    "ios.deployment_target": "15.0"
  }
}
```

Conserva valores más altos si el juego ya los utiliza. Ejecuta `native_plugins` con `{"action":"list"}` y comprueba que `missing_values` y `conflicts` estén vacíos. Evita publicar su salida sin filtrar porque contiene los valores resueltos.

### CI con identificadores de Google por compilación

En una copia de trabajo desechable y limpia, define las variables `GOOGLE_APP_ID_ANDROID` y `GOOGLE_APP_ID_IOS` a través del sistema de CI y ejecuta

```sh
python3 tools/install.py "$GAME_STAGING" --google-from-env both
```

También se admite `android` o `ios`. El instalador valida el formato y sustituye los placeholders de ese destino solo en el plugin instalado. El valor queda en el artefacto. No subas el directorio de staging al control de versiones ni mezcles esta opción con valores duplicados para el mismo destino. Los SDK de Google leen estos campos del manifiesto y del plist al arrancar. No existe sustitución compatible desde Lua tras iniciar la aplicación.

## Android

1. Configura SDK mínimo 24, target y compile SDK 36 o superior, Internet Access Require. La nightly usa Kotlin integrado en AGP. Si mantienes una plantilla propia, respeta los [mínimos de Wortise](https://docs.wortise.com/android-sdk/sdk-integration/) incluidos AGP 8.9.1, Gradle 8.11.1 y Kotlin 2.2.
2. Genera el proyecto con el editor. Para una ruta reproducible usa `build_project` con `mode="source"`. El plugin necesita la ruta de compilación con Gradle. El APK precompilado sin código Java no basta.
3. En `workspaces/androidstudio`, ejecuta `./gradlew :app:assembleDebug` o utiliza la compilación Gradle del editor. Se generan la clase de registro, el módulo `np-Wortise`, los recursos y las reglas de conservación. No añadas un segundo AAR, Google Mobile Ads ni versiones forzadas de sus adaptadores.
4. Si el juego usa ubicación por una función propia, declara explícitamente los permisos coarse y fine en el proyecto y pide autorización desde una pantalla apropiada. La integración por defecto no los añade. Revisa [targeting](https://docs.wortise.com/android-sdk/sdk-integration/targeting/) y [las declaraciones de datos](https://docs.wortise.com/).

El perfil general conserva Pangle Ads y excluye el componente opcional de TikTok App Events que intenta usar APIs eliminadas de Play Billing. Respeta la exclusión de Gradle del plugin y su archivo `android/proguard-rules.pro` al actualizar. Vuelve a exportar para regenerar ambos módulos. Consulta la [verificación de Release con RevenueCat](ANDROID_RELEASE.md) si usas compras o ves avisos de adaptadores.

### Clase Application en Android

El plugin declara `io.jasper.wortise.WortiseApplication` en su manifiesto para [proteger el receiver de batería de DT Exchange](DESIGN.md#receiver-de-batería-de-dt-exchange). JasperEngine no declara ninguna clase propia, por lo que un juego sin `Application` no tiene que hacer nada.

Si el juego ya tiene la suya, el fusor de manifiestos detiene la compilación con `Attribute application@name ... is also present`. Para conservar ambas

1. Guarda la clase del juego en `plugins/native/android/`. Debe ser pública, no `final` y con constructor público sin parámetros. También vale una clase de un SDK declarado en `gradle_dependencies`.
2. Retira su `android:name` del manifiesto del juego.
3. Instala con el nombre completo de la clase. Usa el mismo argumento en futuras comprobaciones y actualizaciones.

```sh
python3 tools/install.py /ruta/al/juego --application-base com.ejemplo.GameApplication --force
```

`WortiseApplication` pasa a heredar de esa clase, y las conversiones `(GameApplication) getApplicationContext()` siguen funcionando. No resuelvas el conflicto con `tools:replace`, porque retira la protección.

## iOS

1. Usa un deployment target de iOS 15 o superior. La plantilla de la nightly admite Swift Package Manager. El manifest declara el producto completo `WortiseSDK` desde 1.8.1, el framework de ATT, el identificador de Google y los 59 identificadores públicos SKAdNetwork de la [guía de iOS](https://docs.wortise.com/ios-sdk/sdk-integration/).
2. El controlador solicita ATT por defecto para usuarios aptos. Proporciona una explicación propia con `--att-description` o añade una sola entrada en `ios.plist_entries.NSUserTrackingUsageDescription`. Localízala en la aplicación. La API de bajo nivel requiere `requestTracking` explícito. Si falta la descripción, la llamada se rechaza antes de entrar al sistema. Revisa la composición de privacidad mediante `native_plugins` con acción `privacy_manifest` y la configuración de los demás SDK. Comprueba el producto con `python3 tools/check_ios_privacy.py Juego.app --require-att` y sigue la [lista por red](PRIVACY.md).
3. Exporta y abre `workspaces/xcode/JasperEngine.xcodeproj`. Espera la resolución de paquetes y usa el esquema **JasperEngine iOS**. SPM gestiona los frameworks dinámicos. No hace falta CocoaPods. Comprueba `-ObjC` y `@executable_path/Frameworks` si usas una plantilla propia. Configura la firma en el proyecto del juego cuando uses un dispositivo.
4. La nightly genera un requisito SPM hasta la siguiente versión mayor. Conserva el `Package.resolved` de tu build validada y vuelve a ejecutar las pruebas tras actualizar las dependencias. Si otro SDK aporta `SKAdNetworkItems`, combina y deduplica las entradas en una única lista del proyecto de staging. No dejes dos claves del mismo nombre en el plist final.

## Primera carga y publicación

Con [el controlador](CONTROLLER.md), activa `canPrompt` en la primera pantalla segura, llama a `tick` y consume los eventos. El controlador ejecuta los pasos 1 a 3. Para la API de bajo nivel sigue la secuencia completa.

1. Registra el listener persistente, espera el callback de `initialize` y solicita el consentimiento con el juego visible en cada arranque.
2. Comprueba `finished` y `canRequestAds`. Si el juego usa ATT, espera a que vuelva a estar activo tras el CMP, llama a `requestTracking` y espera su resultado. Una denegación de ATT no impide continuar sin IDFA.
3. Carga solo después de completar la secuencia. Usa los [placements de prueba](https://docs.wortise.com/test-ad-units/) con `test=true`. No hagas clic en inventario real.
4. Antes de publicar comprueba las claves de cada plataforma, usa unidades propias con `test=false`, retira el mock explícito y cualquier nivel de log de depuración, verifica la audiencia, los permisos, privacidad y el comportamiento en dispositivos físicos. Conserva una opción de privacidad accesible mediante `requestConsent({force=true})`.

[Referencia de API](API.md) · [Pruebas](TESTS.md) · [Código de ejemplo](../examples/Controller.lua)
