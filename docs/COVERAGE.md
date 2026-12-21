# Matriz de cobertura

Generada con `python3 tools/coverage.py --write`. Cada fila representa un callback de anuncios de los SDK nativos.
La comprobación estática compara los métodos implementados con esta lista. Con `--android` y `--ios`
también contrasta las interfaces públicas del AAR y el XCFramework. Ver [pruebas](TESTS.md)
para distinguir cobertura de firmas, ejecución con datos sintéticos y pruebas de anuncios.

| Formato | Listener Android | Delegate iOS (primer argumento) | Evento Lua y fase |
|---|---|---|---|
| AppOpen | `onAppOpenLoaded` | `didLoad(appOpenAd:…)` | loaded |
| AppOpen | `onAppOpenFailedToLoad` | `didFailToLoad(appOpenAd:…)` | failed / load |
| AppOpen | `onAppOpenShown` | `didShow(appOpenAd:…)` | shown |
| AppOpen | `onAppOpenFailedToShow` | `didFailToShow(appOpenAd:…)` | failed / show |
| AppOpen | `onAppOpenDismissed` | `didDismiss(appOpenAd:…)` | dismissed |
| AppOpen | `onAppOpenImpression` | `didImpress(appOpenAd:…)` | impression |
| AppOpen | `onAppOpenClicked` | `didClick(appOpenAd:…)` | clicked |
| AppOpen | `onAppOpenRevenuePaid` | `didPayRevenue(appOpenAd:…)` | revenue |
| Interstitial | `onInterstitialLoaded` | `didLoad(interstitialAd:…)` | loaded |
| Interstitial | `onInterstitialFailedToLoad` | `didFailToLoad(interstitialAd:…)` | failed / load |
| Interstitial | `onInterstitialShown` | `didShow(interstitialAd:…)` | shown |
| Interstitial | `onInterstitialFailedToShow` | `didFailToShow(interstitialAd:…)` | failed / show |
| Interstitial | `onInterstitialDismissed` | `didDismiss(interstitialAd:…)` | dismissed |
| Interstitial | `onInterstitialImpression` | `didImpress(interstitialAd:…)` | impression |
| Interstitial | `onInterstitialClicked` | `didClick(interstitialAd:…)` | clicked |
| Interstitial | `onInterstitialRevenuePaid` | `didPayRevenue(interstitialAd:…)` | revenue |
| Rewarded | `onRewardedLoaded` | `didLoad(rewardedAd:…)` | loaded |
| Rewarded | `onRewardedFailedToLoad` | `didFailToLoad(rewardedAd:…)` | failed / load |
| Rewarded | `onRewardedShown` | `didShow(rewardedAd:…)` | shown |
| Rewarded | `onRewardedFailedToShow` | `didFailToShow(rewardedAd:…)` | failed / show |
| Rewarded | `onRewardedDismissed` | `didDismiss(rewardedAd:…)` | dismissed |
| Rewarded | `onRewardedImpression` | `didImpress(rewardedAd:…)` | impression |
| Rewarded | `onRewardedClicked` | `didClick(rewardedAd:…)` | clicked |
| Rewarded | `onRewardedRevenuePaid` | `didPayRevenue(rewardedAd:…)` | revenue |
| Rewarded | `onRewardedCompleted` | `didComplete(rewardedAd:…)` | completed → rewarded si hay éxito |
| Banner | `onBannerLoaded` | `didLoad(bannerAd:…)` | loaded |
| Banner | `onBannerFailedToLoad` | `didFailToLoad(bannerAd:…)` | failed / load |
| Banner | `onBannerImpression` | `didImpress(bannerAd:…)` | impression |
| Banner | `onBannerClicked` | `didClick(bannerAd:…)` | clicked |
| Banner | `onBannerRevenuePaid` | `didPayRevenue(bannerAd:…)` | revenue |
| Native | `onNativeLoaded` | `didLoad(nativeAd:…)` | loaded |
| Native | `onNativeFailedToLoad` | `didFailToLoad(nativeAd:…)` | failed / load |
| Native | `onNativeImpression` | `didImpress(nativeAd:…)` | impression |
| Native | `onNativeClicked` | `didClick(nativeAd:…)` | clicked |
| Native | `onNativeRevenuePaid` | `didPayRevenue(nativeAd:…)` | revenue |

## Operaciones y límites

Se comprueban las 29 funciones públicas de Lua, las 25 operaciones de puente y las firmas
de inicio y consentimiento. Algunas operaciones son específicas de una plataforma. El resto
de la API Lua administra la disponibilidad del plugin y las suscripciones.

| Área | Android | iOS | Superficie Lua |
|---|---|---|---|
| Integración con JasperEngine | JasperNative | JasperNative | available, on, off |
| Inicio y espera | WortiseSdk | WortiseAds.shared | initialize, wait, status, initialized |
| Ajustes antes de iniciar | AdSettings, WortiseLog | WAAdSettings, WortiseLog | appKey, test, childDirected, maxAdContentRating, logLevel |
| CMP | requestIfRequired, request, edit | request(ifRequired:), request, presentPrivacyOptionsForm | requestConsent, getConsent, consent |
| Elegibilidad UMP | ConsentInformation.canRequestAds() | ConsentInformation.shared.canRequestAds | canRequestAds, consentStatus, privacyOptionsRequired |
| [Controlador compartido](CONTROLLER.md) | Lua y C++ | Lua y C++ | controller, tick, ready, status, enable, visible, place, bindHtml, unbindHtml, show, poll, privacy, stop |
| Cambio de consentimiento | ConsentManager.addListener | WAConsentDelegate.didConsentChange | consentChanged |
| ATT | unsupported | ATTrackingManager | requestTracking, tracking |
| Ubicación | Activity.requestPermissions | unsupported | requestLocation, location |
| Datos opcionales | AdSettings, DataManager | unsupported | setUserData, getUserData, clearUserData, addEmail |
| App Open manual o automático | AppOpenAd, AppOpenManager | WAAppOpenAd, WAAppOpenManager | load, show, tryToShow, managed, autoReload |
| Intersticial y recompensa | InterstitialAd, RewardedAd | WAInterstitialAd, WARewardedAd | load, show, completed, rewarded |
| Banner | BannerAd, AdSize | WABannerAd, WAAdSize | load, show, hide, setRefresh, layout, hidden, pause/resume solo en Android |
| Native | NativeAdLoader, NativeAdView | WANativeAdLoader, WANativeAdView | load, assets, show, hide, layout, hidden |
| Anclaje HTML | WortiseHtml, FrameLayout | WOverlay, UIView | bindHtml, setVisible, sync, destroy. El puente usa place internamente. |
| Solicitudes | RequestParameters | WARequestParameters | agent, collapsible |
| Consulta y liberación | isAvailable, cooldownRemainingMs, destroy | isAvailable, cooldownRemaining, destroy | isLoaded, state, isDestroyed, destroy, destroyAll, destroyed |
| Fallos | AdError y validaciones | WAAdError y validaciones | failed, error, callback de cada comando |

Los eventos de visibilidad de banner y Native los genera el puente. Los callbacks de impresión, clic y
revenue proceden del SDK. El plugin usa los loaders Native actuales y excluye GoogleNativeAd y
WAGoogleNativeAd, obsoletos. Los métodos internos de mediación, la lectura del identificador publicitario
y la generación programática de clics quedan fuera de la API de juego.

[Referencia Lua](API.md) · [Android](https://docs.wortise.com/android-sdk/sdk-integration/) ·
[iOS](https://docs.wortise.com/ios-sdk/sdk-integration/) · [Unity](https://docs.wortise.com/unity-sdk/sdk-integration/)
