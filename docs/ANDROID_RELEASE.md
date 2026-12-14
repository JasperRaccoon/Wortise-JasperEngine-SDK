# Android Release, Billing y mediación

## Compatibilidad con RevenueCat

El perfil general utiliza el [SDK oficial de Wortise](https://docs.wortise.com/android-sdk/sdk-integration/). Se verificó el siguiente grafo con el proyecto de prueba exportado por JasperEngine nightly-20261213.

| Dependencia | Versión | Resultado |
|---|---|---|
| com.wortise:android-sdk | 1.8.0 | API de anuncios y consentimiento |
| com.google.ads.mediation:pangle | 8.2.0.4.0 | Adaptador de Google Mobile Ads |
| com.pangle.global:pag-sdk | 8.2.0.4 | Pangle Ads se conserva |
| com.pangle.global:pag-sdk-ad | unfat-8204-20260721194003-release | Clases de anuncios y reglas de consumidor |
| com.pangle.global:tiktok-business-android-sdk-comp | 1.6.1 | Módulo de App Events excluido de la dependencia de Wortise |
| com.revenuecat.purchases:purchases | 11.10.0 | Solo el segundo plugin del proyecto de prueba |
| com.android.billingclient:billing | 9.1.0 | Selección transitiva de RevenueCat, sin forzar versiones |

El plugin de Wortise no añade compras. La declaración Gradle de [plugin.yaml](../plugins/native/Wortise/plugin.yaml) excluye el componente opcional de App Events en la rama de Wortise. TikTok [documenta la exclusión del módulo](https://business-api.tiktok.com/portal/docs/configuring-app-event-reporting-in-existing-pangle-sdk-integrations/v1.3). El SDK de monetización y su adaptador siguen presentes. Esta integración no ofrece seguimiento automático de compras de TikTok. Si otro plugin necesita ese producto, verifica la compatibilidad con Billing por separado. Una dependencia distinta puede volver a introducirlo.

El exportador acepta una línea de Gradle completa en `gradle_dependencies`. Conserva el bloque `exclude` al actualizar el SDK y evita declarar de nuevo la coordenada sin él. Los perfiles Families usan la coordenada simple de Families y no necesitan Pangle ni reglas para sus anotaciones.

## Procedencia de los ocho diagnósticos de R8

La comprobación se hizo sobre los AAR publicados y el código de bytes de `classes.jar` con `javap -p -c` y `javap -p -v`.

**Seis clases de Billing.** En App Events 1.6.1, `GPBillVersions` lee la versión del metadato de Google Play Billing o de `BuildConfig.VERSION_NAME`. Una versión no interpretable devuelve NONE. Para la versión mayor 9 se usa la rama V5_V8, que carece de límite superior. `TTBillingFactory.createBillingProxy` puede crear `V5_V8BillingProxy`. La denominación de la clase no garantiza que se descarte en Billing 9.

El seguimiento depende de flags de pago e historial, del estado del cliente y del tipo de producto. Las operaciones de inicio, consulta de historial y consulta de SKU capturan `Throwable` localmente. El proxy sigue enlazando con `QueryPurchaseHistoryParams` y su Builder, `SkuDetails`, `SkuDetailsParams` y su Builder, y `SkuDetailsResponseListener`. También llama a la antigua sobrecarga sin parámetros de `enablePendingPurchases()`. Capturar un error al ejecutar una ruta no restaura esas APIs ni demuestra que el tracker sea compatible. Google describe los cambios en la [migración a Billing 9](https://developer.android.com/google/play/billing/migrate-gpblv9). La corrección retira el origen de las referencias. No hay reglas de silencio para Billing.

**Dos anotaciones de Pangle.** En el AAR de anuncios, `NetExtParams$RenderType` solo aparece en `RuntimeInvisibleAnnotations` del campo entero `core.model.tru.jw`. `TTSdkSettings$FETCH_REQUEST_SOURCE` solo aparece en `RuntimeInvisibleParameterAnnotations` del primer parámetro de `core.settings.ea.ycx(int, boolean)`. Ninguna es una instrucción ejecutable. [Las dos reglas del plugin](../plugins/native/Wortise/android/proguard-rules.pro) nombran exactamente esas anotaciones. La opción `--pangle-aar` comprueba estas condiciones y falla si las referencias cambian.

**Otros avisos.** El propio `proguard.txt` de `pag-sdk-ad` trae `-ignorewarnings`. Gradle puede terminar con éxito aunque R8 informe de clases ausentes. El plugin conserva las reglas de las dependencias y verifica además la salida de R8. En `android-core:1.8.0` siguen visibles tres avisos Kotlin sobre Companion en `com.wortise.ads.N2`, `c3` y `d4`. Los metadatos conservan el nombre Companion y los campos de los binarios publicados ya están ofuscados. Se deben revisar al actualizar. El plugin no suprime esos diagnósticos.

## Mensajes «Adapter not found»

Se observaron avisos en una integración con unidades de prueba para nombres bajo `com.wortise.ads.mediation` de Appnext, Pangle, Tappx, Unity, Vungle e Yandex. Esas seis clases de adaptador directo están ausentes de los AAR originales de `android-sdk` y `android-core` 1.8.0, antes de R8. Una regla `-keep` no puede añadirlas.

El [POM oficial 1.8.0](https://maven.wortise.com/artifactory/public/com/wortise/android-sdk/1.8.0/android-sdk-1.8.0.pom) incluye siete adaptadores de **Google Mobile Ads** bajo `com.google.ads.mediation`. Se verificaron sus definiciones en DEX tras minificar. Son BidMachine, Facebook, Fyber, InMobi, Pangle, Unity y Vungle. Los nombres de los adaptadores directos de Wortise y los nombres del mecanismo de Google pertenecen a interfaces distintas. Appnext, Tappx e Yandex no figuran en este POM.

El cargador de Wortise 1.8.0 busca el nombre del adaptador recibido en `NetworkConfig` o las entradas del manifiesto cuyo valor sea `com.wortise.ads.mediation`. Intenta resolver la clase por reflexión. Si falla, escribe el aviso y no inicializa ese adaptador. El manifiesto fusionado del juego de prueba no contiene esas entradas. El aviso es compatible con una lista de redes recibida por el SDK. Por sí solo no permite identificar qué opción del panel, caché o configuración de prueba la originó.

La [guía de diagnóstico de Wortise](https://docs.wortise.com/android-sdk/troubleshooting/#error-codes) indica que ante ADAPTER_MISSING se sigue con la siguiente red. Un aviso en el log no implica que la carga completa haya fallado. Observa `loaded` y `failed` para cada slot. Si se espera demanda de una de las seis integraciones directas, contrasta con Wortise qué adaptador corresponde a la cuenta y versión. No sustituyas nombres de clases, no fuerces otras mediaciones ni añadas SDK de redes por el aviso. Sigue las [prácticas de integración de Android](https://docs.wortise.com/android-sdk/best-practices/).

## Reproducir

Con los requisitos de [pruebas](TESTS.md), crea una exportación nueva. El segundo plugin solo referencia el estado y la versión de RevenueCat. No inicia una tienda ni ejecuta compras.

```sh
python3 tests/engine.py "$EDITOR" "$SCRATCH" --revenuecat
export SOURCE="$SCRATCH/game/.jasperengine/builds/source"
export JASPERENGINE_ANDROID_ABIS=arm64-v8a
export JASPERENGINE_ANDROID_JOBS=4
(cd "$SOURCE/workspaces/androidstudio" && gradle --console=plain --max-workers=3 \
  :app:dependencies --configuration releaseRuntimeClasspath \
  :app:assembleRelease :app:processDebugMainManifest) >"$SCRATCH/release.log" 2>&1
python3 tests/check_export.py "$SOURCE"
python3 tests/check_release.py "$SOURCE" "$SCRATCH/release.log" \
  --apk "$SOURCE/workspaces/androidstudio/app/build/outputs/apk/release/app-release-unsigned.apk"
```

Para comprobar solo R8, sustituye `:app:assembleRelease` por `:app:minifyReleaseWithR8 --rerun` y omite `--apk`. Usa un log recién generado que incluya el árbol de dependencias y una ejecución de R8. La comprobación rechaza una tarea servida desde caché. Si vas a verificar también el binario de Pangle, pasa `--pangle-aar "$PAG_AD_AAR"` con el AAR de `com.pangle.global:pag-sdk-ad` ya resuelto en la caché de Gradle y `javap` en PATH.

El verificador analiza los DEX generados y, con `--apk`, los empaquetados en el APK. Exige las definiciones de los siete adaptadores, BillingClient, PAGSdk y el plugin. Comprueba la ausencia del proxy incompatible y sus seis referencias antiguas. Los números de versión son deliberadamente explícitos para revisar la compatibilidad al actualizarlos. No subas el log ni el mapping de una aplicación de producción.

Para un juego sin compras, usa otra carpeta de pruebas, omite `--revenuecat` al exportar y añade `--standalone` a `tests/check_release.py`. En este modo comprueba que el árbol de dependencias no incorpora RevenueCat ni Play Billing.
