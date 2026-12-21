# Consentimiento, ATT y mediación

## Qué ocurre al abrir el juego

1. El [controlador](CONTROLLER.md) inicia Wortise con la audiencia y los parámetros del proceso. Llama al CMP de Wortise en cada arranque, desde un momento seguro. El proveedor decide si necesita mostrar un formulario según la configuración y las reglas aplicables. No infieras la región por idioma, país de la tienda, IP o zona horaria. Véanse las recomendaciones de Wortise para [Android](https://docs.wortise.com/android-sdk/best-practices/) e [iOS](https://docs.wortise.com/ios-sdk/best-practices/).
2. El puente consulta la instancia UMP utilizada por el SDK. Distingue la finalización de la consulta (`finished`), la presentación de una ventana (`shown`), la posibilidad de solicitar publicidad (`canRequestAds`) y la señal de personalización de Wortise (`canRequestPersonalizedAds`). El controlador vuelve a consultar UMP al fallar la llamada y al reanudar. Sigue las guías de Google para [Android](https://developers.google.com/ad-manager/mobile-ads-sdk/android/privacy) e [iOS](https://developers.google.com/ad-manager/mobile-ads-sdk/ios/privacy).
3. En iOS, si la app usa seguimiento, proporciona un texto específico y localizado para `NSUserTrackingUsageDescription`. El controlador activa ATT por defecto cuando no se ha tomado una decisión, el CMP permite personalizar y la audiencia es apta. Evita pedirlo otra vez si el propio flujo de Google ya lo resolvió. Una respuesta negativa deja disponible la publicidad elegible sin IDFA. La ruta de ATT se omite para menores, personalización denegada o `att=false`. [ATT de Apple](https://developer.apple.com/app-store/user-privacy-and-data-use/) y [mensaje de Google](https://developers.google.com/ad-manager/mobile-ads-sdk/ios/privacy/idfa).
4. Tras la comprobación, solo se precargan los formatos habilitados por el juego. La existencia de una decisión UMP no autoriza por sí misma seguimiento, permisos de ubicación, perfilado, envío de correo, personalización ni otras finalidades.
5. Cuando `privacyOptionsRequired` sea true, mantén un acceso visible a las opciones de privacidad. `privacy()` solicita la edición de UMP desde ajustes o actualiza el CMP si había fallado. Si el usuario abre privacidad voluntariamente y no se requieren opciones de UMP, se usa la llamada explícita de Wortise. El cambio retira anuncios y vistas preparados con la decisión anterior. Solo se puede conservar el delegado de un vídeo ya cerrado para resolver un premio pendiente.

## Ejemplo de pérdida de conexión en España

| Situación | Respuesta de la sesión |
|---|---|
| El formulario falla, pero UMP todavía acepta una decisión anterior | Continúa con el permiso efectivo de esa sesión. No guarda una copia propia del consentimiento. |
| Se rechaza la personalización y UMP permite solicitar anuncios | Mantiene la precarga. El SDK y las redes aplican las señales que correspondan a cada solicitud. |
| UMP exige una decisión y aún no autoriza solicitudes | Ofrece el recurso local indicado en `localAsset` si la ubicación lo admite. El juego permanece disponible y el CMP se reintenta en una pantalla segura. |
| La app o el proveedor están sin conexión | Una promoción ya empaquetada puede funcionar sin inventario remoto. Configura la creatividad propia en el juego. |
| Una red responde `NO_FILL` | Se aplica el plazo de la unidad o el reintento automático de banner. Este resultado no prueba un problema de privacidad. |

Los [anuncios no personalizados de Google](https://support.google.com/admob/answer/7676680?hl=en) pueden utilizar identificadores para limitar la frecuencia y agregar informes. Los [anuncios limitados](https://support.google.com/admanager/answer/9882911?hl=en) constituyen otra categoría con requisitos de elegibilidad, configuración y demanda propios. En territorios sin formulario obligatorio, el proveedor puede personalizar cuando se cumplan las demás condiciones. No hay un modo universal de garantizar ni inventario ni personalización en todos los países.

La API pública de parámetros de las versiones integradas de Wortise carece de un selector por solicitud para forzar anuncios limitados en todas las redes. El ajuste global de Google `gad_has_consent_for_cookies` existe en [Android](https://developers.google.com/ad-manager/mobile-ads-sdk/android/global-settings) e [iOS](https://developers.google.com/ad-manager/mobile-ads-sdk/ios/global-settings). Su alcance es Google Mobile Ads. Este plugin deja que el CMP y cada SDK administren sus señales, sin alterar el almacenamiento compartido del juego ni escribir cadenas de consentimiento.

## Verificar la aplicación iOS

Para la instalación incluye `--att-description` con el texto de tu aplicación o aporta la misma clave una vez en el plist final. Localiza la explicación en los idiomas de la aplicación. Por ejemplo, si describe la finalidad real del juego, «Usamos tu permiso para medir qué campañas funcionan y ofrecerte anuncios de juegos que puedan interesarte». No condicionar premios, compras ni el acceso al juego a aceptar ATT.

```sh
python3 tools/check_ios_privacy.py /ruta/al/Juego.app --require-att
```

La herramienta revisa el producto compilado. Comprueba que la descripción exista y no sea un marcador de compilación pendiente, localiza los manifiestos y señala declaraciones de seguimiento, dominios y tipos de datos. No imprime identificadores del juego, dominios, cadenas TCF ni decisiones del usuario. Mantén esta prueba en la compilación de distribución de cada juego.

En el runner sin firma del 21 de diciembre de 2026, Xcode 26.6 resolvió WortiseSDK 1.8.1, Google Mobile Ads 13.13.0 y Google UMP 3.1.0. El producto incluía once manifiestos de privacidad. FBAudienceNetwork declaraba seguimiento y dos dominios. PAGAdSDK, BidMachine, IASDKCore y GoogleMobileAds declaraban tipos de datos marcados para seguimiento. Son declaraciones estáticas del proveedor. Verifica los datos utilizados por la app y los SDK realmente habilitados antes de completar las fichas de tienda.

### Adaptadores verificados en el paquete de prueba

Las versiones siguientes son las resueltas por Swift Package Manager. El soporte de señales del adaptador no demuestra que un socio esté incluido en el formulario de una cuenta concreta.

| Adaptador | Versión SPM | Comprobación por aplicación |
|---|---|---|
| [Meta](https://developers.google.com/admob/ios/mediation/meta) | 6.22.101 | Revisar Additional Consent, lista de proveedores y decisiones de tratamiento limitado. |
| [Pangle](https://developers.google.com/admob/ios/mediation/pangle) | 8.1.10100 | Verificar UMP y Additional Consent. Revisar la opción PA para los territorios aplicables. |
| [Unity](https://developers.google.com/admob/ios/mediation/unity) | 4.22.0 | Verificar TCF y las opciones de privacidad de EE. UU. |
| [BidMachine](https://developers.google.com/admob/ios/mediation/bidmachine) | 3.8.200 | Comprobar TCF y las señales GPP de la plataforma de consentimiento. |
| [DT Exchange](https://developers.google.com/admob/ios/mediation/dt-exchange) | 8.5.400 | Comprobar TCF y las decisiones regionales aplicables a DT. |
| [InMobi](https://developers.google.com/admob/ios/mediation/inmobi) | 11.6.0 | Verificar TCF y la configuración regional de la red. |
| [Liftoff Monetize](https://developers.google.com/admob/ios/mediation/liftoff-monetize) | 7.8.100 | Verificar TCF y la configuración de privacidad de Vungle. |

El titular de la cuenta debe confirmar las redes activas en Wortise, su presencia en los mensajes del CMP y el tratamiento de las exclusiones regionales. Google no propaga automáticamente todas las opciones de tratamiento restringido de EE. UU. a cada red. Si una red necesita una señal específica adicional, configúrala con la decisión aplicable según su documentación antes de habilitarla. No traduzcas `canRequestAds`, ATT ni el país a un consentimiento genérico positivo. Repite la comprobación después de cambiar de adaptadores, panel o `Package.resolved`. Consulta también la [guía de privacidad de Wortise](https://docs.wortise.com/ios-sdk/privacy/).

## Pruebas que dependen de la cuenta

En un dispositivo de prueba y con unidades de prueba, comprueba primera instalación, usuario recurrente, región con mensaje y sin él, rechazo, revocación en ajustes, fallo de red antes del primer mensaje y con permiso previo. Repite en iOS con ATT ya autorizado, denegado y pendiente. Comprueba que el rechazo no impida jugar y que las llamadas de carga solo ocurran después de resolver el flujo. Revisa las señales de cada adaptador con las herramientas oficiales de validación. Evita guardar identificadores o cadenas de consentimiento, y no pulses anuncios para comprobarlos.
