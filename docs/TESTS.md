# Pruebas y alcance

## Qué cubre cada prueba

| Prueba | Verifica | Límite |
|---|---|---|
| Python | Perfiles de instalación, rutas, no sobrescritura, inyección para CI, SKAdNetwork y ficheros de referencia | Sin red de anuncios |
| Lua 5.4 | API, callbacks diferidos, manejo de fallos, suscripciones, cinco formatos, anclaje HTML, escalado y ciclo de vida de los ejemplos | Mock explícito |
| JasperEngine nightly-20261213 | Crear un proyecto limpio, instalar, fusionar plugin.yaml, iniciar Play, probar la lista HTML y exportar Android e iOS | El motor mide y desplaza HTML real. El mock representa los anuncios. |
| Android API 34 x86_64 | Puente Java real del motor, entrada por reflexión, serialización, 35 listeners, construcción de los cinco formatos, eventos, privacidad, pausa, destrucción y renderizado Native | El APK de pruebas elimina INTERNET. Los callbacks se inyectan con fixtures locales. |
| Batería en Android API 24 y 36 x86_64 | Receiver publicado de DT Exchange 8.4.7 ante un aviso con una clave repetida enviado a través de Android, con y sin protección, también tras R8 | Emulador con acceso root y sin INTERNET. No solicita anuncios. |
| iOS Simulator 26.5 arm64 | Puente Objective-C real, clase y selector de entrada, 35 métodos delegados, cinco formatos, privacidad, pausa, destrucción y renderizado Native | El runner no pide anuncios, red, consentimiento ni ATT. Usa datos sintéticos. |
| Xcode 26.6 para iPhone | Enlace del producto WortiseSDK con sus adaptadores en arm64 de dispositivo | Compilación sin firma. No equivale a instalar en un iPhone. |
| Juego de ejemplo exportado | Detección del plugin, lectura de estado, respuesta del comando y entrega del evento nativo a Lua con `WortiseProbe` | La carga se comprueba antes del inicio para verificar la protección sin pedir inventario. |

Los runners móviles usan las dependencias oficiales. Solo se intercepta el extremo del motor que recibe las respuestas nativas. Las pruebas comprueban los 35 métodos por plataforma. Android invoca cada método de listener por reflexión con datos de control. iOS verifica los 35 selectores y llama a 29 métodos de delegado. Para los cinco avisos de ingresos y la finalización rewarded, iOS prueba la conversión de valores que usan los delegados porque `WARevenueData` y `WAReward` no tienen inicializador público. Las pruebas de clic inyectan una notificación en el listener sin interactuar con ningún anuncio.

Se distingue `completed` de `rewarded`, se prueba una finalización tardía y duplicada y se verifica el balance de pausa tras cierre o fallo. Las vistas se crean en la jerarquía real y se comprueba que reconocen cambios de márgenes sin cambiar su tamaño y vuelven a retirarse. En Play se puede elegir un [resultado simulado](API.md#casos-de-prueba-sin-red-en-el-editor) para probar fallos y recompensas tardías.

## Verificación de 1.2.1

El 30 de diciembre de 2026 se comprobó la [protección de batería de DT Exchange](DESIGN.md#receiver-de-batería-de-dt-exchange) con JasperEngine nightly-20261228, porque la nightly-20261213 ya no está publicada.

- [BatteryTest](../tests/android/app/src/test/java/io/jasper/wortise/BatteryTest.java) pasa sus ocho casos en Robolectric con API 24, 34 y 36, en los perfiles general y Families. Comprueba el mensaje de producción, los avisos válidos, los errores propios de la red, los extras ilegibles en ambos intentos, los demás receivers y `unregisterReceiver`. Un caso inicializa DT Exchange 8.4.7 hasta su primer token, confirma que su receiver queda protegido y que el mismo receiver falla sin protección.
- [battery.sh](../tests/android/battery.sh) envía el aviso como root a través de Android en los emuladores API 24 y 36. Sin la protección, el proceso termina en `com.fyber.inneractive.sdk.bidder.f.onReceive`, igual que en producción. Con ella, continúa. En API 36 se repitió con Families y con el runner minificado por R8.
- El puente y los formatos volvieron a pasar en API 24 y 36. Pasaron también las pruebas de Python y Lua.
- El editor exportó los perfiles general y children y un juego con su propia clase `Application`. En los tres, el manifiesto fusionado declara `WortiseApplication`. El Release ARM64 con RevenueCat conserva en DEX la protección y el receiver de DT Exchange con su nombre.

**Aviso pendiente, ajeno a esta corrección.** Con la nightly-20261228, `check_release.py` se detiene porque R8 no encuentra `okhttp3.internal.Util`. El motor declara ahora OkHttp 5.4.0, que ya no incluye esa clase, y Wortise 1.8.0 se compiló con OkHttp 4.12.0. La usa `com.wortise.ads.W0` para cerrar una respuesta de red. No se ha comprobado su efecto en ejecución. El resto de comprobaciones de Release, reglas y DEX, pasaron por separado.

No se ejecutó el juego exportado, ni un dispositivo físico, ni anuncios reales. iOS y C++ no cambian y no se volvieron a probar.

## Verificación de 1.2.0

El 21 de diciembre de 2026 se ejecutaron los casos siguientes con inventario simulado. Las pruebas del controlador comparten la misma política entre Lua y C++. No se usaron anuncios comerciales ni cuentas de tienda.

- [Lua](../tests/lua/controller.lua) comprueba UMP con y sin una decisión válida, rechazo de personalización, ATT, permisos al reanudar, fallo transitorio de ventana, inventario de los cinco formatos, reintentos de hasta 400 s comunicados por el proveedor, caducidad, rotación, reintento propio del banner, retirada de vistas y orden variable de callbacks. Incluye dos vídeos distintos cerrados a la espera del premio y una modificación de privacidad entre cierre y entrega. [La prueba de HTML](../tests/lua/html.lua) comprueba también que retirar el documento no cree un bucle de cargas.
- El [ejemplo de sesión en Lua](../examples/Controller.lua) se prueba con un cambio de derechos de compra simulado y con una primera sesión sin conexión. La segunda prueba comprueba que la promoción local aparece y se retira, sin llamadas de carga ni eventos de impresión o ingreso.
- [C++](../tests/cpp/controller.cpp) enlaza el controlador generado con JasperEngine y usa un proveedor sintético registrado en el `NativeBridge` real. El programa recorrió la cola del motor en Linux con las bibliotecas estáticas del proyecto de prueba y con la biblioteca del editor nightly-20261213. Se compiló también como objeto ARM64 para Android API 24, iPhone y simulador de iPhone. Esta última comprobación prueba cabeceras y compilador, sin ejecutar el programa C++ en móvil.
- [Play](../tests/engine.py) ejecutó el controlador mediante `Native.callAsync`, el mock y un documento HTML real. Se comprobó una tarjeta Native, una recompensa tras el cierre, la siguiente precarga y la retirada del listener. El exportador generó proyectos Android e iOS con la descripción de ATT de prueba.
- Android general 1.8.0 y Families 1.8.1 pasaron 11 casos de la JVM por variante. La prueba de UMP simula la elegibilidad y verifica que cambia entre carga y presentación. Compilaron los APK Debug y Release del runner y se ejecutaron ambos Debug sin permiso de Internet en un emulador aislado API 34 x86_64.
- El [export de prueba con RevenueCat](ANDROID_RELEASE.md) compiló para Android ARM64 Release. R8 conservó los siete adaptadores con RevenueCat 11.10.0 y Billing 9.1.0, sin clases ausentes. Se compararon byte a byte los tres módulos Lua incluidos en el APK con los archivos del SDK. Siguen presentes los tres avisos Kotlin sobre Companion y la regla de Pangle descritos en el informe.
- El simulador iOS 26.5 ejecutó el runner Swift y Xcode 26.6 enlazó el producto de dispositivo sin firma. Se verificaron los campos UMP antes del inicio, los cinco formatos, la espera de recompensa y el plazo de carga. El [auditor de privacidad](PRIVACY.md) encontró la descripción de ATT y 11 manifiestos. Los resultados de aceptar o denegar ATT se simulan en el controlador. El runner no pulsa un diálogo del sistema.
- Se contrastó la matriz contra los AAR Android 1.8.0 y 1.8.1 y la interfaz Swift 1.8.1. Diez pruebas de Python cubren instalación, generación de cabecera, auditoría de privacidad y comprobaciones de Release.

Para el controlador C++ en Linux, usa el directorio descomprimido que contiene `libjasperengine.so` y `engine/`. El script genera la cabecera en un directorio de compilación ignorado por Git.

```sh
JASPER_EDITOR_DIR=/ruta/al/editor bash tests/cpp/run.sh
```

Para bibliotecas estáticas, en lugar de `JASPER_EDITOR_DIR`, define `JASPER_ENGINE` y `JASPER_LIBDIR`. En builds precompiladas que dividen la biblioteca del motor, indica también `JASPER_PROJECT_LIB` con la ruta de la biblioteca de objetos del motor específicos del proyecto y `CXX` con el clang++ de la misma versión. Para reproducir las demás comprobaciones, usa las secciones de ejecución de esta guía.

## App Open en Android 1.1.2

Se investigó el regreso desde Inicio en vertical a un juego en horizontal. En Android 34, presentar de inmediato podía dejar parte de la creatividad fuera de la pantalla. Las siguientes pruebas distinguen las dimensiones de Android de la imagen que ofrece cada red.

- [AppOpenTest](../tests/android/app/src/test/java/io/jasper/wortise/AppOpenTest.java) ejecuta el puente en Robolectric con reloj controlado y sustituye el proveedor por un doble de prueba. Comprueba los límites de 499 y 500 ms, pérdida de foco, geometría transitoria, cambio de orientación durante o después de la carga, multiventana, pausa, recarga automática y disponibilidad variable en `tryToShow`. Comprueba que un rechazo deja libre la presentación y que avanzar el reloj no muestra nada.
- [El ejemplo Lua](../tests/lua/app_open.lua) prueba respuestas diferidas, reintento sin foco, expiración a los 1.200 ms y cancelación ante entrada, navegación o un nuevo regreso. El runner Android sin red verifica que los campos de estado solo se añaden al modo manual.
- En un emulador aislado API 34 x86_64 con Google Mobile Ads 25.4.0, Inicio medía 612 × 1326 y el juego 1326 × 612. Al solicitar el anuncio al reanudar, la ventana de `AdActivity` ya declaraba 1326 × 612 pero su pantalla y la de la aplicación aún medían 612 × 1326. Esperar solo el foco y dos fotogramas tampoco evitó el cambio en la aplicación. La discrepancia no siempre produjo un recorte visible en la muestra de AdMob.
- Con el [anuncio oficial de prueba de AdMob](https://developers.google.com/admob/android/test-ads) y el mismo archivo `WortiseAppOpen.java` del plugin, tras 38 s en Inicio se midieron 500 y 397 ms restantes. A los 552 ms la comprobación pasó. La ventana y la pantalla de la actividad publicitaria se mantuvieron en 1326 × 612 al crearla, al reanudarla y después de la impresión. Otra integración con el mismo formato de prueba de AdMob y el flujo de un juego completo comprobó la presentación a los 619 ms y el cierre en horizontal.
- Estas mediciones usan una fuente de prueba directa de Google. La muestra de Ad Manager devolvió `NO_FILL` en el laboratorio. El margen de 500 ms reduce el riesgo durante la transición y no garantiza la composición de una creatividad concreta en todos los dispositivos. Para validar la mediación, repite el procedimiento con la unidad de prueba de Wortise.

El 15 de diciembre de 2026 UTC pasaron ocho pruebas de App Open y dos de HTML por variante, con Android general 1.8.0 y Families 1.8.1. En ambas compilaron los APK de prueba Debug y Release sin permiso de Internet y el emulador ejecutó el runner Debug de los cinco formatos. Se verificaron las firmas de los dos AAR, Lua 5.4 y el instalador. Se compararon el código de iOS, el plist y las dependencias con 1.1.1 sin encontrar cambios. Esta comprobación de iOS no incluyó una nueva compilación de Xcode.

## Pruebas del anclaje HTML

- [Lua](../tests/lua/html.lua) simula una pantalla con bandas, otro Canvas Scaler, recorte, escala no uniforme y un contenedor desplazable. Prueba cambio de tamaño, desplazamiento fraccionario, refresco, ocultación con una respuesta en vuelo, obstrucción por otro anuncio, renovación del consentimiento, `NO_FILL`, error de render, reutilización de slot y desaparición del documento. Comprueba que 60 fotogramas estáticos no generan órdenes adicionales.
- [Play](../tests/engine.py) instala los tres módulos Lua, crea el documento desde [HtmlAds.html](../examples/HtmlAds.html) y adjunta [HtmlAds.lua](../examples/HtmlAds.lua). Ejecuta el ejemplo con MREC y Native. Verifica movimiento, recorte parcial, diálogos, menús de otra capa, visibilidad, reemplazo del elemento, restauración del tamaño y retirada del listener.
- [Robolectric, Android API 34](../tests/android/app/src/test/java/io/jasper/wortise/HtmlScrollTest.java) reproduce una superficie de 1326 × 612 píxeles en la JVM. Dibuja contenido local, comprueba los cuatro bordes y las coordenadas del layout, desplaza la vista 37 píxeles en ambos ejes y fuerza una pasada del padre entre la medición oculta y la colocación. La prueba usa un BannerAd sin solicitar anuncios y una vista sintética para el caso Native. Las pruebas con la GPU y las creatividades del proveedor se hacen por separado.
- Los runners de [Android](../tests/android/app/src/main/java/io/jasper/wortise/BridgeTests.java) y [iOS](../tests/ios/BridgeTests.swift) pasan al plugin cajas de pantalla sintéticas. Verifican las vistas nativas de ambos formatos, 30 movimientos sin otro `shown`, un hueco un píxel menor, geometría previa a una rotación, zona segura, solapamiento, identificadores ya retirados y liberación. La tarjeta de prueba solo tiene texto. Su altura se contrasta con la de la vista real que creó Wortise.

Los comandos de los apartados siguientes incluyen estas pruebas. Para validar una campaña concreta, completa además la lista manual con sus unidades de prueba.

## Corrección de Android en 1.1.1 del 15 de diciembre de 2026 UTC

- En 1.1.0, desplazar el hueco 37 píxeles podía dejar una franja sin dibujar en la parte superior del banner o en la inferior de Native al volver. El estado del slot y las medidas seguían siendo correctos. La nueva prueba detectó las coordenadas de layout desactualizadas de 1.1.0 y una pérdida de ancho durante la medición en una revisión intermedia.
- En 1.1.1 pasaron las pruebas de la JVM y compilaron los APK de prueba Debug y Release, tanto general como Families. Se verificaron también Lua, el instalador y la matriz de callbacks.
- Una integración externa probó el archivo Android corregido con unidades de prueba de Wortise en un emulador Android API 34 x86_64 con GPU del host. Se contrastaron doce capturas. El banner mantuvo 455 × 379 píxeles y la tarjeta Native 601 × 409. Ambos subieron de la fila 57 a la 20, se ocultaron al quedar parcialmente fuera, volvieron completos a la fila 57 y se ocultaron con el control manual. La integración registró `impression` y `revenue` de prueba en ambos formatos. El validador de Google aceptó Native.
- En la misma integración, iOS 26.2 ya había mostrado el MREC de 900 × 750 y la tarjeta de 1148 × 845 con desplazamiento y ocultación. Esta revisión conserva el código de iOS. Los resultados corresponden a unidades de prueba y no miden la disponibilidad de anuncios de producción.

## Verificación de la versión 1.1.0 del 15 de diciembre de 2026 UTC

- Los tests de instalación, Lua y Play con la nightly 20261213 pasaron. Los tres perfiles de Android conservaron las dependencias y permisos esperados. Se contrastaron los 35 callbacks de cada plataforma con los artefactos de Android general 1.8.0, Families 1.8.1 e iOS 1.8.1.
- El emulador Android API 34 x86_64 ejecutó el runner con ambos SDK. El simulador iOS 26.5 arm64 ejecutó el runner de UIKit. Xcode 26.6 enlazó para iPhone sin firma.
- En copias temporales del juego exportado se sustituyó la carga de red por callbacks locales para comprobar el recorrido desde el rectángulo HTML hasta las vistas móviles. En las dos pantallas de prueba (1080 × 2400 y 1206 × 2622), el centro del MREC y el de la tarjeta Native quedaron a menos de medio píxel por eje del centro de su hueco. Las vistas siguieron el desplazamiento, se ocultaron al quedar recortadas y reaparecieron al volver. En Android se comprobó también la ocultación al perder el foco por el aviso de pantalla completa.
- Tras retirar esas modificaciones se comprobaron los archivos empaquetados y se arrancó el juego con el plugin del repositorio. Pasaron `WortiseProbe PASS android` y `WortiseProbe PASS ios`. El juego también se enlazó para iPhone arm64 sin firma.
- R8 procesó los dos proyectos Android de prueba, uno solo con Wortise y otro con RevenueCat 11.10.0 y Play Billing 9.1.0. El verificador encontró los siete adaptadores en los DEX y cero avisos de clases ausentes. Se mantienen los tres avisos Kotlin de Companion de la dependencia, detallados en [Android Release](ANDROID_RELEASE.md).

### Observación de integración con unidades de prueba

En una prueba externa de `56d77b3` en Android API 34 arm64 Release, el banner adaptativo de posición fija volvió de inmediato tras ocultarlo y regresar al menú. En una vuelta tras un vídeo recompensado, `loaded=true` y `showing=true` coincidieron con un contenedor de 1325 × 115 píxeles sin contenido visible. El anuncio reapareció al siguiente `loaded` e `impression`, unos 21 segundos después. Es una observación aislada. La causa queda sin confirmar y ese tiempo no debe usarse como plazo de reintento.

La misma integración informó de que la tarjeta Native pasó la validación de Google en Android e iOS. Estas comprobaciones de vistas fijas no acreditan el recorrido HTML con inventario de prueba.

## Resultados de la verificación del 14 de diciembre de 2026 UTC

- JasperEngine nightly-20261213 creó el proyecto, ejecutó Play y exportó las dos plataformas. Se verificaron los manifiestos fusionados general, mixed con valores de CI y children sin AD_ID.
- Android API 34 x86_64 ejecutó el runner con ambos artefactos, general y Families. Gradle compiló el módulo Debug y Release. El APK Debug del juego exportado confirmó `WortiseProbe PASS android`.
- Se reprodujeron ocho avisos de clases ausentes en R8 combinando el SDK original con RevenueCat 11.10.0 y Play Billing 9.1.0. Los [APK Release corregidos](ANDROID_RELEASE.md) se generaron con cero clases ausentes. El de arm64 quedó sin firma y el de x86_64, firmado solo para el emulador con la clave de depuración, confirmó `WortiseProbe PASS android`. Se verificaron las siete definiciones de adaptadores de Google en los DEX y las dos anotaciones de Pangle. Los tres avisos Kotlin de Companion siguen visibles.
- En un segundo proyecto general sin compras, R8 conservó los siete adaptadores y no informó de clases ausentes. El árbol de dependencias de Release no incluía RevenueCat ni Billing.
- Xcode 26.6 compiló el runner y el juego. El simulador iOS 26.5 arm64 confirmó `WortiseProbe PASS ios`. Ambos productos enlazaron para iPhone arm64 sin firma.
- Pasaron los tests de Python y Lua 5.4 y la comparación de las 35 firmas con los AAR de Android 1.8.0 y 1.8.1 y la interfaz Swift 1.8.1.

Estas pruebas del repositorio no acreditan el funcionamiento de una red de mediación, el resultado de un diálogo real de privacidad, una impresión facturable ni una presentación en dispositivos físicos. Para validar una integración concreta aplica la [lista de QA](#lista-para-qa-con-unidades-de-prueba).

## Pruebas rápidas

Desde la raíz del SDK, con Python 3.9 o posterior y Lua 5.4

```sh
python3 -m unittest discover -s tests -v
python3 tools/coverage.py
lua tests/lua/test.lua
```

Para contrastar los callbacks con los SDK ya resueltos, ejecuta las variantes que correspondan a tu máquina. `--android` requiere `javap` en PATH. Los binarios no se guardan en este repositorio.

```sh
python3 tools/coverage.py --android "$ANDROID_CORE_AAR"
python3 tools/coverage.py --ios "$WORTISE_SWIFTINTERFACE"
```

El primer archivo es `android-core-1.8.0.aar` o `android-core-1.8.1.aar` para Families. Para iOS apunta al `arm64-apple-ios.swiftinterface` público de WortiseSDK.xcframework. Al cambiar una versión revisa las firmas, actualiza el mapa y regenera [COVERAGE.md](COVERAGE.md) con `--write`. El comando sin argumentos comprueba si el archivo coincide con el código.

## Android en Linux

Usa JDK 21, Gradle 9.6.0, Android SDK 36, platform-tools, build-tools y NDK 28.2.13676358. Usa la carpeta `engine` del tag nightly-20261213 que contenga `platform/android/java-bridge`. Las pruebas de desplazamiento y App Open funcionan sin dispositivo. La primera ejecución descarga Robolectric y Mockito, exclusivos del proyecto de pruebas.

```sh
export JASPER_ENGINE=/ruta/a/JasperEngine/engine
export ANDROID_HOME=/ruta/al/Android/Sdk
(cd tests/android && gradle :app:testDebugUnitTest)
(cd tests/android && gradle :app:testDebugUnitTest -Pfamilies)
```

Para ejecutar además el puente y los listeners, usa un emulador aislado x86_64 ya arrancado. Estos comandos reemplazan la aplicación de prueba `io.jasper.wortise.tests` del emulador elegido.

```sh
export ANDROID_SERIAL=emulator-5712
# Si usas un servidor adb aislado, define ANDROID_ADB_SERVER_PORT.
bash tests/android/run.sh
bash tests/android/run.sh -Pfamilies
```

Para reproducir el cierre de DT Exchange y comprobar la protección, usa una imagen `google_apis`, que permite `adb root`. El script instala primero una variante sin protección y exige que falle.

```sh
bash tests/android/battery.sh
bash tests/android/battery.sh -Pminified
```

La variante `-Pfamilies` sustituye el artefacto por Families para verificar compatibilidad binaria. El ajuste de la audiencia y los permisos del juego se prueba por separado mediante el exportador del motor. El runner compila `Capture.c` con el NDK y usa `JasperNative.callAsync`, el registro, la reflexión y el conversor reales. El script comprueba que el APK carece de INTERNET y solo lee mensajes dirigidos al proceso de prueba. Un resultado correcto contiene `PASS Android bridge`.

## iOS en macOS

Usa un Mac con Xcode y una copia de `engine/platform/apple` de la misma nightly. Selecciona un simulador dedicado y arrancado. El runner usa un proyecto temporal en `tests/ios/build` y el producto SPM oficial. La primera compilación descarga dependencias.

```sh
export JASPER_ENGINE=/ruta/a/JasperEngine/engine
export SIMULATOR_UDID="$(xcrun simctl create WortiseTest com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-26-5)"
xcrun simctl boot "$SIMULATOR_UDID"
xcrun simctl bootstatus "$SIMULATOR_UDID"
bash tests/ios/run.sh
xcrun simctl shutdown "$SIMULATOR_UDID"
xcrun simctl delete "$SIMULATOR_UDID"
```

El runner importa JasperNative.h y compila JasperNative.m. `Capture.m` registra las respuestas de prueba y revisa los selectores de protocolo. Deben aparecer `PASS iOS bridge` y `PASS unsigned iOS build`. En el SDK 1.8.1, Xcode puede advertir sobre las referencias al tipo obsoleto WAGoogleNativeAd de la cabecera del proveedor y símbolos de depuración ausentes. El plugin usa WANativeAdLoader.

## Exportación real de JasperEngine

En Linux con el editor nightly-20261213, usa una carpeta de prueba nueva por ejecución. El script arranca el editor con `--headless` y usa MCP por stdio con HOME aislado. Crea únicamente el proyecto de prueba y utiliza los identificadores públicos de muestra incluidos en los runners.

```sh
python3 tests/engine.py "$EDITOR" "$SCRATCH" --audience general
export SOURCE="$SCRATCH/game/.jasperengine/builds/source"
(cd "$SOURCE/workspaces/androidstudio" && gradle :np-Wortise:assembleDebug :np-Wortise:assembleRelease :app:processDebugMainManifest)
python3 tests/check_export.py "$SOURCE" --audience general
```

Usa `--own-application` en otra carpeta para exportar un juego que ya tiene su clase `Application`. Repite con `--audience children` en otra carpeta, tanto al crear como al comprobar. La comprobación de Android lee el manifiesto **fusionado** y busca la eliminación efectiva de AD_ID en el perfil infantil. En iOS comprueba el identificador de Google, la lista de SKAdNetwork y los ajustes de frameworks y Swift.

Para cubrir también la sustitución en un entorno de CI, ejecuta `tests/engine.py` con `--audience mixed --ci-samples` en otra carpeta de pruebas. Esta opción solo usa los identificadores públicos de muestra. Compila el módulo generado y ejecuta `tests/check_export.py` con `--audience mixed`.

Para compilar el juego completo en el emulador de Android

```sh
(cd "$SOURCE/workspaces/androidstudio" && JASPERENGINE_ANDROID_ABIS=x86_64 JASPERENGINE_ANDROID_JOBS=4 gradle :app:assembleDebug)
python3 tests/probe.py --android-apk "$SOURCE/workspaces/androidstudio/app/build/outputs/apk/debug/app-debug.apk"
```

En Mac usa el directorio fuente exportado completo y ejecuta

```sh
(cd "$SOURCE/workspaces/xcode" && xcodebuild -project JasperEngine.xcodeproj -scheme 'JasperEngine iOS' \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$PWD/build/data" CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build)
python3 tests/probe.py --ios-app "$SOURCE/workspaces/xcode/build/data/Build/Products/Debug-iphonesimulator/JasperEngine.app"
```

El destino `generic/platform=iOS` comprueba el enlace arm64 de dispositivo. Para ejecutar `tests/probe.py`, conserva `ANDROID_SERIAL` o `SIMULATOR_UDID` del apartado correspondiente con el dispositivo virtual arrancado. El script valida el paquete de prueba, el ID público de Google, los dos módulos Lua del SDK y el script de la sonda empaquetados antes de instalar. Sustituye la app de prueba `io.jasper.wortise.probe`, busca `WortiseProbe PASS android` o `WortiseProbe PASS ios` del proceso y detiene el juego. Un resultado en Play con el mock no representa esta prueba.

## Lista para QA con unidades de prueba

Para verificar demanda hace falta una app key configurada en Wortise. Inyéctala en tiempo de ejecución sin registrarla. Mantén `test=true`, los Google App ID de muestra y las [cinco unidades públicas](https://docs.wortise.com/test-ad-units/). Los runners anteriores nunca usan esa clave.

1. Verifica inicio único y un segundo intento con la misma configuración. Una clave distinta debe fallar sin reinicializar.
2. Completa el CMP tanto cuando se muestra como cuando no es necesario. Abre preferencias desde ajustes. En iOS comprueba la ausencia segura de descripción ATT y, si el juego la configura, autorización y denegación. Evita capturar formularios o información personal.
3. Comprueba el banner superior e inferior, rotación, recortes de pantalla, ocultación, cambio de unidad y refresco. Comprueba la vista Native con los recursos de prueba. No pulses creatividades reales.
4. Abre cada fullscreen solo tras `loaded` y en una transición apropiada. Comprueba que pausa, audio y entrada vuelven al cerrar o al fallar. En App Open manual prueba primer arranque, segundo plano y regreso, sin solapar otro fullscreen.
5. Contrasta el cierre de rewarded sin completar con un intento exitoso. Registra solo tipo, fase y resultado. Verifica que una misma transacción no recibe dos premios. Usa una cuenta y economía de prueba.
6. Comprueba NO_FILL, pérdida de conexión y espera por cooldown. Una respuesta NO_FILL comprueba la ruta de error. No demuestra una presentación correcta.
7. Verifica cambios de escena y destrucción. Los slots retirados no deben volver a emitir recompensas. No exijas ingresos positivos en modo test.
8. En el [ejemplo HTML](HTML.md), prueba una unidad de banner MREC y una de Native por separado. Desplaza desde un margen, gira el móvil y abre un diálogo. Comprueba que el contenido aparece entero, desaparece al recortarse y no tapa controles. Revisa la identificación publicitaria y los controles de privacidad de la tarjeta con medios. Distingue `shown` de `impression`. No pulses anuncios.
9. Con el mismo banner ya cargado, compara el regreso al menú tras ocultarlo con y sin un vídeo recompensado entre medias. Al volver, comprueba por separado la imagen en pantalla y los [estados de la vista](API.md#visibilidad-e-impresiones-de-banners-y-native). Si aparece un hueco vacío, anota tiempos relativos, medidas, `loading`, `paused` en Android y los eventos de carga, visibilidad e impresión. Omite identificadores y datos de usuario. Verifica que el juego continúa sin forzar otra carga ni conceder otra recompensa.
10. Para detectar franjas recortadas en una lista, comprueba los bordes superior e inferior del propio anuncio antes y después de un desplazamiento corto. Comprueba también el regreso al origen tras sacar el hueco de la pantalla. Repite con MREC y Native. Las medidas de `W.state` por sí solas no detectan una franja vacía.
11. En Android, carga `test-app-open` en modo manual con el juego horizontal, espera `loaded`, sal a Inicio en vertical durante 38 s y regresa. Prueba primero que un intento dentro de los 500 ms devuelve `busy` sin mostrar nada después. En otro regreso aplica el [ejemplo acotado](../examples/AppOpenOnResume.lua). Comprueba el encuadre completo, acceso al cierre, una sola impresión y la recuperación del menú. En otro intento toca el menú antes de que la ventana esté lista y comprueba la cancelación. Repite girando un juego de orientación libre entre la carga y la presentación. Espera `orientationMismatch` y recarga para el próximo regreso.
