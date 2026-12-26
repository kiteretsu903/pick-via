# PickVia

<!-- Generated language navigation -->
[English](../../README.md) | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | **Español** | [Français](README.fr.md) | [Deutsch](README.de.md) | [Português (Brasil)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md) | [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="Icono de la app PickVia" width="128"></p>

PickVia dirige cada enlace web, correo y archivo al navegador, perfil, app de correo o editor que elijas en macOS.

En macOS 26 o posterior, PickVia usa Liquid Glass de forma predeterminada y puede volver a la apariencia clásica de macOS en cualquier momento en General → Comportamiento. macOS 14–15 usan la apariencia clásica.

[Sitio web](https://kiteretsu903.github.io/pick-via/) | [Versiones públicas](https://github.com/kiteretsu903/pick-via/releases) | [Notas de la versión v2.0.1](../../docs/releases/v2.0.1.md)

## Idiomas

PickVia está localizado en 12 idiomas en la app, el sitio web y el README, incluido el diseño de derecha a izquierda (RTL) para árabe.

## Descarga

[Descargar PickVia v2.0.1](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.1/PickVia-v2.0.1.dmg) | [Todas las versiones](https://github.com/kiteretsu903/pick-via/releases)

PickVia requiere macOS 14 Sonoma o posterior en Apple Silicon.

## Instalación

1. Abre `PickVia-v2.0.1.dmg` y haz doble clic en **PickVia** para instalarlo automáticamente en **Aplicaciones** y abrirlo.
2. Elige tus navegadores siguiendo las indicaciones. Puedes configurar PickVia como navegador predeterminado más tarde.
3. La configuración de correo, los perfiles experimentales de Safari y el enrutamiento de archivos son opcionales y pueden configurarse en cualquier momento en Ajustes.

## Enlaces web y reglas sencillas

Elige un navegador habilitado, un perfil detectado o un modo privado compatible. En Ajustes de navegadores, usa los interruptores generales por navegador, las secciones desactivadas plegables y la reordenación por arrastre o flechas para mantener tu lista ordenada. Selecciona **Buscar perfiles** cuando quieras usar los perfiles de un navegador. PickVia busca los nombres e identificadores de los perfiles en los ajustes del navegador. No lee el historial, las contraseñas ni las cookies.

Pregunta cada vez o elige un destino habitual y añade excepciones ordenadas por dominio, ruta, aplicación de origen o teclas modificadoras. Gana la primera excepción coincidente. **Probar un enlace** explica el resultado localmente sin abrir ninguna app ni hacer peticiones de red.

Usa el ratón, las flechas, los números o atajos de una sola tecla asignados, Intro y Escape. El selector se abre con una selección de teclado neutral y te permite copiar el enlace web original.

`pickvia://open?url=…` aplica las reglas guardadas y `pickvia://choose?url=…` pregunta para esa solicitud. Codifica el destino en porcentaje como un único valor de consulta. La apertura desde el portapapeles acepta enlaces HTTP/HTTPS explícitos. El Handoff habitual de páginas web sigue siendo compatible.

<p align="center"><img src="../../site/assets/screenshots/es/browser-chooser.webp" alt="Selector de navegadores de PickVia con perfiles ficticios" width="900"></p>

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

<p align="center"><img src="../../site/assets/screenshots/es/mail-chooser.webp" alt="Selector de correo de PickVia usando datos ficticios" width="900"></p>

## Elegir apps por formato de archivo

En la renovada sección de **Archivos** en dos columnas, añade una extensión o un tipo de contenido común y elige entre los modos **Selección rápida** y **Personalizado**. Las apps predeterminadas se precargan automáticamente y la acción en lote **Definir todo** ayuda a alinear varios tipos de archivo con rapidez. Define el orden y los atajos de una sola tecla, y decide si preguntar cada vez o abrir siempre con una app predeterminada. Una coincidencia de extensión tiene prioridad sobre un tipo de contenido general.

Desde el Finder, usa **Abrir con → PickVia** o establece PickVia como gestor para los tipos configurados. PickVia entrega el archivo original sin cambios a la app elegida. Cancelar no envía nada; si falta el archivo o la app, puedes recuperarte o cancelar.

<p align="center"><img src="../../site/assets/screenshots/es/files-settings.webp" alt="Ajustes de Archivos de PickVia mostrando los modos Selección rápida y Personalizado" width="780"></p>

## Actualizaciones

PickVia admite actualizaciones automáticas y manuales dentro de la app sin telemetría y sin enviar datos personales, enlaces, uso ni información del dispositivo. Puedes desactivar las comprobaciones automáticas en cualquier momento en los ajustes de **Acerca de** o comprobar manualmente con **Buscar actualizaciones**.

## Privacidad

- El enrutamiento es local. PickVia no guarda historial de enlaces abiertos, contenido de correo ni archivos.
- Los ajustes y permisos de acceso a perfiles permanecen en este Mac. La detección de perfiles lee solo los metadatos necesarios para identificarlos, nunca historial de navegación, cookies, contraseñas guardadas ni contenido de páginas.
- Los enlaces y archivos seleccionados se entregan directamente a la app que elijas. El correo web queda en manos del navegador receptor y el proveedor.
- Las comprobaciones opcionales automáticas o manuales de actualizaciones usan Sparkle 2 con verificación de firma Ed25519 sobre un archivo estático `appcast.xml` en GitHub Pages con notas de versión integradas únicamente. No hay cuentas, publicidad, seguimiento ni telemetría.

Revoca los permisos de perfiles en Ajustes de navegadores cuando ya no los necesites. Consulta la [Política de privacidad](https://kiteretsu903.github.io/pick-via/privacy.html).

## Compilar en local

Usa `PICKVIA_SIGNING_IDENTITY` o el archivo de huella `.signing-identity` ignorado por Git junto con `scripts/build-app.sh`. Una compilación local con Apple Development o firma ad-hoc es distinta de la descarga pública firmada con Developer ID y notarizada.

## Licencia

MIT. Consulta [LICENSE](../../LICENSE).
