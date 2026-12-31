# PickVia

<!-- Generated language navigation -->
[English](../../README.md) | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | **Español** | [Français](README.fr.md) | [Deutsch](README.de.md) | [Português (Brasil)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md) | [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center">
  <img src="../../Support/Icons/PickViaArtwork.png" width="96" alt="Icono de la app PickVia">
</p>

<p align="center"><strong>PickVia</strong> es una app gratuita y de código abierto para macOS que dirige enlaces web, enlaces de correo y archivos al navegador, perfil, app de correo o editor que elijas.</p>

<p align="center">
  <a href="https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg"><strong>Descargar v2.0.3</strong></a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/">Sitio web</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/features.html">Todas las funciones</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://github.com/kiteretsu903/pick-via/releases">Versiones</a>
</p>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/es/browser-chooser-dark.webp"><img src="../../site/assets/screenshots/es/browser-chooser.webp" alt="Selector de navegadores de PickVia mostrando perfiles de Chrome, Firefox y Brave, modo privado y Safari con atajos de una sola tecla" width="900"></picture>
</p>

Elige un navegador, un perfil o una ventana privada con el ratón, las teclas de flecha o atajos de una sola tecla.

## Funciones

<table>
  <tr>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/es/rules-settings-dark.webp"><img src="../../site/assets/screenshots/es/rules-settings.webp" alt="Ventana Enrutamiento y prueba de PickVia mostrando excepciones de dominio y vista previa de Probar un enlace"></picture>
      <br><strong>Reglas y perfiles</strong><br>
      Define un navegador habitual y añade excepciones ordenadas por dominio, ruta, app de origen o tecla modificadora. Prueba tus reglas localmente con <strong>Probar un enlace</strong> o activa el enrutamiento con <code>pickvia://</code>.
    </td>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/es/mail-chooser-dark.webp"><img src="../../site/assets/screenshots/es/mail-chooser.webp" alt="Selector de correo de PickVia mostrando Apple Mail, Microsoft Outlook y Thunderbird"></picture>
      <br><strong>Correo y correo web</strong><br>
      Abre enlaces <code>mailto:</code> en tus apps de correo instaladas o en Gmail, Outlook y Fastmail desde cualquier perfil de navegador. Los destinatarios, asuntos y texto del mensaje permanecen ocultos por defecto.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/es/files-settings-dark.webp"><img src="../../site/assets/screenshots/es/files-settings.webp" alt="Ajustes de Archivos de PickVia mostrando valores predeterminados por extensión, apps del selector, atajos y orden"></picture>
      <br><strong>Archivos</strong><br>
      Define una app predeterminada o pregunta cada vez según extensión o tipo de contenido, o abre desde el Finder con <strong>Abrir con</strong>. Los archivos se entregan sin cambios.
    </td>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/es/settings-dark.webp"><img src="../../site/assets/screenshots/es/settings.webp" alt="Ajustes de Navegadores de PickVia mostrando interruptores generales, perfiles, modo privado y Enrutamiento y prueba"></picture>
      <br><strong>Ajustes de navegadores</strong><br>
      Activa o desactiva navegadores, detecta perfiles, reordena destinos y asigna atajos de una sola tecla en una sola ventana nativa de Ajustes.
    </td>
  </tr>
</table>

## Compatibilidad de navegadores

| Familia de navegador | Apertura normal | Perfiles y modo privado |
| --- | --- | --- |
| Safari y Safari Technology Preview | Compatible | Enlaces normales; perfiles experimentales de Safari (opcional) |
| DuckDuckGo | Compatible | Entorno privado gestionado en compilaciones compatibles sin sandbox |
| Ediciones de Chrome/Chromium, Edge, Brave y Vivaldi | Compatible | Perfiles detectados y combinaciones privadas compatibles |
| Ediciones de Firefox | Compatible | Perfiles detectados y combinaciones privadas compatibles |
| Opera, Arc y Orion | Compatible | Enlaces normales a nivel de app |

Los perfiles experimentales de Safari son opcionales en Ajustes de navegadores (no se admiten ventanas privadas de Safari). DuckDuckGo Privado utiliza un estado desechable aislado que PickVia limpia al cerrarse.

## Instalación

Requiere un Mac con Apple Silicon y macOS 14 Sonoma o posterior. En macOS 26 o posterior se usa Liquid Glass, con un ajuste para la apariencia clásica en Ajustes.

Abre [PickVia-v2.0.3.dmg](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg) y haz doble clic en **PickVia** para instalarlo en Aplicaciones y abrirlo.

El enrutamiento es local y sin telemetría, la detección de perfiles lee solo metadatos locales de perfiles (nunca historial, cookies ni contraseñas), y las actualizaciones opcionales con Sparkle 2 usan verificación de firma Ed25519.

## Compilar en local

```sh
PICKVIA_SIGNING_IDENTITY="<certificate-sha1>" zsh scripts/build-app.sh
```

Define `PICKVIA_SIGNING_IDENTITY` o guarda el SHA-1 de tu certificado en el archivo `.signing-identity` ignorado por Git. Una compilación local con Apple Development o firma ad-hoc es distinta de la descarga pública firmada con Developer ID y notarizada.

---

[Todas las funciones](https://kiteretsu903.github.io/pick-via/features.html) &nbsp;&nbsp; [Historial de cambios](https://kiteretsu903.github.io/pick-via/changelog.html) &nbsp;&nbsp; [Política de privacidad](https://kiteretsu903.github.io/pick-via/privacy.html) &nbsp;&nbsp; [Licencia MIT](../../LICENSE)
