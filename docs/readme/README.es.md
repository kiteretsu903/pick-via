# PickVia

<!-- Generated language navigation -->
[English](../../README.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · **Español** · [Français](README.fr.md) · [Deutsch](README.de.md) · [Português (Brasil)](README.pt-BR.md) · [Русский](README.ru.md) · [العربية](README.ar.md) · [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="Icono de la app PickVia" width="128"></p>

PickVia te ayuda a elegir la aplicación adecuada para cada enlace web, enlace de correo o archivo en macOS.

PickVia v2.0.0 está firmada con Apple Developer ID y notarizada, e incluye un DMG de icono único con autoinstalación al hacer doble clic, actualizaciones integradas firmadas con Sparkle 2, una interfaz nativa de macOS rediseñada, enrutamiento de archivos renovado, perfiles experimentales de Safari y 12 idiomas sincronizados. Las capturas de pantalla muestran la interfaz en inglés.

En macOS 26 o posterior, Liquid Glass está activado de forma predeterminada y puede desactivarse en General → Comportamiento para usar materiales clásicos y botones con borde. macOS 14–15 usan el aspecto clásico. Los Ajustes se ejecutan en un proceso auxiliar independiente `PickViaSettings` para mantener mínimos el uso de memoria residente y CPU en segundo plano.

[Sitio web](https://kiteretsu903.github.io/pick-via/) · [Versiones públicas](https://github.com/kiteretsu903/pick-via/releases) · [Notas de la versión v2.0.0](../../docs/releases/v2.0.0.md)

## Idiomas

PickVia está localizado en 12 idiomas en la app, el sitio web y el README, incluido el diseño de derecha a izquierda (RTL) para árabe.

## Descarga

[Descargar PickVia v2.0.0](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.0/PickVia-v2.0.0.dmg) · [Todas las versiones](https://github.com/kiteretsu903/pick-via/releases)

PickVia requiere macOS 14 Sonoma o posterior en Apple Silicon.

## Instalación

1. Abre `PickVia-v2.0.0.dmg` y haz doble clic en **PickVia** para instalarlo automáticamente en **Aplicaciones** y abrirlo.
2. Sigue la orientación en 3 pasos para establecer PickVia como gestor HTTP/HTTPS y detectar los navegadores instalados.
3. La configuración de correo, los perfiles experimentales de Safari y el enrutamiento de archivos son opcionales y pueden configurarse en cualquier momento en Ajustes.

PickVia v2.0.0 está firmada con Apple Developer ID y notarizada por Apple, por lo que se abre directamente sin rodeos de Gatekeeper.

## Enlaces web y reglas sencillas

Elige un navegador habilitado, un perfil detectado o un modo privado compatible. En Ajustes de navegadores, usa los interruptores generales por navegador, las secciones desactivadas plegables y la reordenación por arrastre o flechas para mantener tu lista ordenada. Concede acceso a perfiles solo cuando lo necesites mediante el HUD guiado de **Archivos y carpetas** (actualizado para macOS 27.3+); puedes revocar el acceso en cualquier momento.

Pregunta cada vez o elige un destino habitual y añade excepciones ordenadas por dominio, ruta, aplicación de origen o teclas modificadoras. Gana la primera excepción coincidente. **Probar un enlace** explica el resultado localmente sin abrir ninguna app ni hacer peticiones de red.

Usa el ratón, las flechas, los números o atajos de una sola tecla asignados, Intro y Escape. El selector se abre con una selección de teclado neutral y te permite copiar el enlace web original.

`pickvia://open?url=…` aplica las reglas guardadas y `pickvia://choose?url=…` pregunta para esa solicitud. Codifica el destino en porcentaje como un único valor de consulta. La apertura desde el portapapeles acepta enlaces HTTP/HTTPS explícitos. El Handoff habitual de páginas web sigue siendo compatible.

<p align="center"><img src="../../docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="Selector de navegadores de PickVia con perfiles ficticios" width="900"></p>

## Compatibilidad de navegadores

| Familia de navegador | Apertura normal | Perfiles y modo privado |
| --- | --- | --- |
| Safari y Safari Technology Preview | Compatible | Enlaces normales; perfiles experimentales de Safari (opcional) |
| DuckDuckGo | Compatible | Entorno privado gestionado en compilaciones compatibles sin sandbox |
| Ediciones de Chrome/Chromium, Edge, Brave y Vivaldi | Compatible | Perfiles detectados y combinaciones privadas compatibles |
| Ediciones de Firefox | Compatible | Perfiles detectados y combinaciones privadas compatibles |
| Opera, Arc y Orion | Compatible | Enlaces normales a nivel de app |

DuckDuckGo Privado utiliza un estado desechable separado. PickVia lo mantiene aislado de los datos normales y limpia su estado propio al cerrarse el proceso del navegador, incluida la recuperación tras un reinicio posterior de PickVia. Un inicio privado fallido permanece en la solicitud actual y nunca abre silenciosamente una ventana normal.

El enrutamiento experimental de perfiles de Safari es opcional desde Ajustes de navegadores. Como Safari no ofrece una API pública de perfiles, PickVia muestra un aviso de privacidad por adelantado y te guía para conceder permiso acotado en **Anulación de protección del sistema y apps** en macOS 27.3+ (o **Accesibilidad** en versiones anteriores de macOS). La automatización de navegación privada en Safari no es compatible.

## Correo y correo web

Elige entre las aplicaciones `mailto:` instaladas. El selector oculta destinatarios, asuntos y cuerpo del mensaje por defecto. Los destinos de correo eligen una aplicación, no una cuenta ni identidad dentro de ella.

PickVia también incluye destinos integrados para Gmail, Outlook para trabajo o escuela, Outlook.com y Fastmail en el navegador o perfil que elijas. La compatibilidad se limita a los campos que cada proveedor puede rellenar correctamente; los enlaces de Outlook con Cc/Cco requieren otro destino. Revisa el borrador antes de enviarlo; las URL de borrador pueden aparecer en el historial del navegador receptor.

<p align="center"><img src="../../docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="Selector de correo de PickVia usando datos ficticios" width="900"></p>

## Elegir apps por formato de archivo

En la renovada sección de **Archivos** en dos columnas, añade una extensión o un tipo de contenido común y elige entre los modos **Selección rápida** y **Personalizado**. Las apps predeterminadas se precargan automáticamente y la acción en lote **Definir todo** ayuda a alinear varios tipos de archivo con rapidez. Define el orden y los atajos de una sola tecla, y decide si preguntar cada vez o abrir siempre con una app predeterminada. Una coincidencia de extensión tiene prioridad sobre un tipo de contenido general.

Desde el Finder, usa **Abrir con → PickVia** o establece PickVia como gestor para los tipos configurados. PickVia entrega el archivo original sin cambios a la app elegida. Cancelar no envía nada; si falta el archivo o la app, puedes recuperarte o cancelar.

<p align="center"><img src="../../docs/screenshots/pickvia-files-settings@2x.png" alt="Ajustes de Archivos de PickVia mostrando los modos Selección rápida y Personalizado" width="780"></p>

## Actualizaciones

PickVia usa Sparkle 2 (`2.11.0`) con verificación de firma Ed25519 para consultar un feed estático `appcast.xml` alojado en GitHub Pages. Las comprobaciones automáticas no recopilan telemetría ni envían datos personales, enlaces, uso ni datos del dispositivo, y pueden desactivarse en cualquier momento desde **Acerca de**. También puedes comprobar manualmente con **Buscar actualizaciones**.

## Privacidad

- El enrutamiento es local. PickVia no guarda historial de enlaces abiertos, contenido de correo ni archivos.
- Los ajustes y permisos de acceso a perfiles permanecen en este Mac. La detección de perfiles lee solo los metadatos necesarios para identificarlos, nunca historial de navegación, cookies, contraseñas guardadas ni contenido de páginas.
- Los enlaces y archivos seleccionados se entregan directamente a la app que elijas. El correo web queda en manos del navegador receptor y el proveedor.
- Las comprobaciones automáticas opcionales o manuales descargan únicamente el archivo estático `appcast.xml` de GitHub Pages con notas de versión integradas. Sin cuentas, publicidad, rastreo ni telemetría.

Revoca los permisos de perfiles en Ajustes de navegadores cuando ya no los necesites. Consulta la [Política de privacidad](https://kiteretsu903.github.io/pick-via/privacy.html).

## Compilar en local

Usa `PICKVIA_SIGNING_IDENTITY` o el archivo de huella `.signing-identity` ignorado por Git junto con `scripts/build-app.sh`. Una compilación local con Apple Development o firma ad-hoc es distinta de la descarga pública firmada con Developer ID y notarizada.

## Licencia

MIT. Consulta [LICENSE](../../LICENSE).
