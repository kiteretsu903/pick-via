# PickVia

<!-- Generated language navigation -->
[English](../../README.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · **Español** · [Français](README.fr.md) · [Deutsch](README.de.md) · [Português (Brasil)](README.pt-BR.md) · [Русский](README.ru.md) · [العربية](README.ar.md) · [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="Icono de la aplicación PickVia" width="128"></p>

PickVia te ayuda a elegir la aplicación adecuada para un enlace web, un enlace de correo o un archivo.

**La próxima versión, con un conjunto de funciones más centrado, está en desarrollo en esta rama.** La descarga pública sigue siendo [v1.5.1](https://github.com/kiteretsu903/pick-via/releases/tag/v1.5.1); todavía no incluye todos los cambios descritos a continuación. Las capturas muestran la interfaz en inglés.

En la próxima versión, Liquid Glass estará activado por omisión en macOS 26 o posterior. Desactívalo en General → Comportamiento para usar materiales clásicos y botones con borde. El cambio se aplica al instante; macOS 14–15 usan la apariencia clásica.

[Sitio web](https://kiteretsu903.github.io/pick-via/) · [Versiones públicas](https://github.com/kiteretsu903/pick-via/releases) · [Preparación del lanzamiento](../../docs/releases/refocus-readiness.md)

## Idiomas

Los recursos actuales de la aplicación y del sitio web cubren 80 idiomas, incluidos diseños de derecha a izquierda. Este README está disponible en 12 idiomas. Las pantallas nuevas y las que se conservan se están comprobando como parte de la próxima versión.

## Descarga

[Descarga la versión pública actual](https://github.com/kiteretsu903/pick-via/releases/latest).

PickVia está destinado a Mac con Apple Silicon y macOS 14 Sonoma o posterior.

## Instalación

1. Abre el DMG descargado y arrastra **PickVia** a **Aplicaciones**.
2. Abre PickVia y sigue la configuración inicial para establecerlo como gestor de enlaces HTTP/HTTPS.
3. La configuración del correo es opcional.

La próxima versión también permite seleccionar PickVia en el menú **Abrir con** del Finder para un archivo; esta función nueva no forma parte de la descarga pública actual.

La descarga actual de v1.5.1 está firmada con un certificado Apple Development y no está notarizada. Si macOS la bloquea, revisa la página de esa versión y usa **Privacidad y seguridad → Abrir igualmente** en el sistema solo si confías en el origen. La próxima versión todavía no es una versión pública notarizada.

## Enlaces web y reglas sencillas

Elige un navegador activado, un perfil detectado o un modo privado compatible. Activa, oculta, cambia el nombre y ordena los destinos en los ajustes de navegadores. Concede acceso a los perfiles solo cuando lo necesites; podrás retirarlo después.

Puedes preguntar cada vez o elegir un destino habitual y añadir excepciones ordenadas por dominio, ruta, aplicación de origen o teclas modificadoras. Se aplica la primera excepción que coincida. **Probar un enlace** explica el resultado localmente sin abrir una aplicación ni realizar solicitudes de red.

Usa el ratón, las flechas, los números o atajos asignados de una sola tecla, Retorno y Escape. El selector empieza sin un destino preseleccionado para el teclado. Puedes copiar el enlace web original.

`pickvia://open?url=…` aplica las reglas guardadas; `pickvia://choose?url=…` muestra el selector para esa solicitud. Codifica el destino con porcentajes como un único valor de consulta. La apertura desde el portapapeles acepta enlaces HTTP/HTTPS explícitos. Se mantiene la compatibilidad con Handoff para páginas web normales.

<p align="center"><img src="../../docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="Selector de navegador de PickVia con perfiles de navegador ficticios" width="900"></p>

## Compatibilidad con navegadores

Esta tabla describe las funciones que se conservan. La verificación nativa final se registra en la [preparación del lanzamiento](../../docs/releases/refocus-readiness.md); no significa que se hayan comprobado todas las versiones de navegador y todos los estados de inicio.

| Familia de navegadores | Apertura normal | Perfiles y modo privado |
| --- | --- | --- |
| Safari y Safari Technology Preview | Se conserva | Solo enlaces normales |
| DuckDuckGo | Se conserva | Entorno privado gestionado en compilaciones compatibles sin sandbox |
| Ediciones de Chrome/Chromium, Edge, Brave y Vivaldi | Se conserva | Perfiles detectados y combinaciones privadas compatibles |
| Ediciones de Firefox | Se conserva | Perfiles detectados y combinaciones privadas compatibles |
| Opera, Arc y Orion | Se conserva | Enlaces normales a nivel de aplicación |

El modo privado de DuckDuckGo usa un estado separado y desechable. PickVia lo mantiene separado de los datos normales y limpia el estado que le pertenece cuando termina el proceso del navegador, incluida la recuperación al reiniciar PickVia más tarde. Si falla un inicio privado, se conserva la solicitud actual; no se abre una ventana normal sin avisar.

La automatización de perfiles y modo privado de Safari, así como las aplicaciones web de Safari, se retirarán de la próxima versión. Los destinos de perfiles de Safari existentes quedarán no disponibles, en lugar de convertirse silenciosamente en destinos normales de Safari. Elige otro destino de forma explícita. Se mantiene la apertura normal de Safari.

## Correo y correo web

Elige entre las aplicaciones `mailto:` instaladas. El selector oculta de forma predeterminada los destinatarios, el asunto y el texto del mensaje. Los destinos de correo seleccionan una aplicación, no una cuenta o identidad dentro de ella.

La próxima versión conserva los destinos integrados de Gmail, Outlook para el trabajo o la escuela, Outlook.com y Fastmail en un navegador o perfil seleccionado. Solo se admiten los campos que cada proveedor puede rellenar correctamente en un borrador; los enlaces de Outlook con Cc/Bcc necesitan otro destino. Revisa el borrador antes de enviarlo. Las URL de los borradores pueden aparecer en el historial del navegador receptor.

<p align="center"><img src="../../docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="Selector de correo de PickVia con datos de correo ficticios" width="900"></p>

## Elige aplicaciones por formato de archivo

En **Archivos**, añade una extensión o un tipo de contenido habitual y elige las aplicaciones que se ofrecen para él. Establece su orden y los atajos de una sola tecla; después, elige entre preguntar cada vez o usar una aplicación de forma predeterminada. La coincidencia por extensión tiene prioridad sobre un tipo de contenido general.

En el Finder, usa **Abrir con → PickVia**. PickVia entrega el archivo original a la aplicación elegida. Cancelar no envía nada; si un archivo o una aplicación no está disponible, puedes intentar resolverlo o cancelar. Los ajustes de formato guardados siguen funcionando después de reiniciar.

Guardar estos ajustes no cambia las asociaciones predeterminadas del Finder. Puedes modificar una asociación explícitamente desde el Finder. Las carpetas, las acciones sobre la carpeta contenedora, la impresión, el tratamiento específico de ejecutables y las reglas complejas de archivos quedan fuera del alcance de la próxima versión.

## Privacidad

- El enrutamiento es local. PickVia no guarda un historial de los enlaces abiertos, el contenido del correo ni los archivos.
- Los ajustes y los permisos de acceso a perfiles permanecen en este Mac. La detección de perfiles lee los metadatos necesarios para identificarlos, no el historial de navegación, las cookies, las contraseñas guardadas ni el contenido de las páginas.
- Los enlaces y archivos seleccionados se entregan a la aplicación que elijas. El correo web lo gestionan el navegador receptor y el proveedor.
- La comprobación manual de actualizaciones contacta con GitHub. No se solicitan actualizaciones al iniciar, ni hay cuentas, publicidad o telemetría.

Retira los permisos de los perfiles en los ajustes de navegadores cuando ya no los necesites. Consulta la [Política de privacidad](https://kiteretsu903.github.io/pick-via/privacy.html), incluido el aviso sobre la próxima versión.

## Compilación local

Usa `PICKVIA_SIGNING_IDENTITY` o el archivo de huella `.signing-identity`, excluido del control de versiones, con `scripts/build-app.sh`. Una compilación local con Apple Development o firma ad-hoc es distinta de una descarga pública notarizada. Las comprobaciones de lanzamiento pendientes y los requisitos externos de firma se registran en la [preparación del lanzamiento](../../docs/releases/refocus-readiness.md).

## Licencia

MIT. Consulta [LICENSE](../../LICENSE).
