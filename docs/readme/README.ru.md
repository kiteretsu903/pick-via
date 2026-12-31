# PickVia

<!-- Generated language navigation -->
[English](../../README.md) | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | [Español](README.es.md) | [Français](README.fr.md) | [Deutsch](README.de.md) | [Português (Brasil)](README.pt-BR.md) | **Русский** | [العربية](README.ar.md) | [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center">
  <img src="../../Support/Icons/PickViaArtwork.png" width="96" alt="Иконка приложения PickVia">
</p>

<p align="center"><strong>PickVia</strong>: бесплатное приложение с открытым исходным кодом для macOS, которое направляет веб-ссылки, почтовые ссылки и файлы в выбранный вами браузер, профиль, почтовый клиент или редактор.</p>

<p align="center">
  <a href="https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg"><strong>Скачать v2.0.3</strong></a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/">Сайт</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/features.html">Все возможности</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://github.com/kiteretsu903/pick-via/releases">Выпуски</a>
</p>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ru/browser-chooser-dark.webp"><img src="../../site/assets/screenshots/ru/browser-chooser.webp" alt="Окно выбора браузера PickVia с профилями Chrome, Firefox и Brave, приватным режимом и Safari с одноклавишными сочетаниями" width="900"></picture>
</p>

Выбирайте браузер, профиль или приватное окно мышью, клавишами со стрелками или одноклавишными сочетаниями.

## Возможности

<table>
  <tr>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ru/rules-settings-dark.webp"><img src="../../site/assets/screenshots/ru/rules-settings.webp" alt="Окно Правила и проверка в PickVia с исключениями доменов и предпросмотром Проверить ссылку"></picture>
      <br><strong>Правила и профили</strong><br>
      Задайте обычный браузер и добавьте упорядоченные исключения по домену, пути, исходному приложению или клавише-модификатору. Проверяйте правила локально через <strong>Проверить ссылку</strong> или запускайте маршрутизацию по схеме <code>pickvia://</code>.
    </td>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ru/mail-chooser-dark.webp"><img src="../../site/assets/screenshots/ru/mail-chooser.webp" alt="Окно выбора почты PickVia с Apple Mail, Microsoft Outlook и Thunderbird"></picture>
      <br><strong>Почта и веб-почта</strong><br>
      Открывайте ссылки <code>mailto:</code> в установленных почтовых клиентах или в Gmail, Outlook и Fastmail в любом профиле браузера. Получатели, темы и текст сообщения скрыты по умолчанию.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ru/files-settings-dark.webp"><img src="../../site/assets/screenshots/ru/files-settings.webp" alt="Настройки раздела Файлы в PickVia со значениями по умолчанию для расширений, приложениями выбора, клавишами и порядком"></picture>
      <br><strong>Файлы</strong><br>
      Назначьте приложение по умолчанию или запрашивайте выбор по расширению или типу содержимого, либо открывайте файлы из Finder через <strong>Открыть в программе</strong>. Файлы передаются без изменений.
    </td>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ru/settings-dark.webp"><img src="../../site/assets/screenshots/ru/settings.webp" alt="Настройки раздела Браузеры в PickVia с общими переключателями, профилями, приватным режимом и пунктом Правила и проверка"></picture>
      <br><strong>Настройки браузеров</strong><br>
      Включайте и отключайте браузеры, находите профили, меняйте порядок целей и назначайте одноклавишные сочетания в одном нативном окне Настроек.
    </td>
  </tr>
</table>

## Поддержка браузеров

| Семейство браузеров | Обычное открытие | Профили и приватный режим |
| --- | --- | --- |
| Safari и Safari Technology Preview | Поддерживается | Обычные ссылки; экспериментальные профили Safari (опционально) |
| DuckDuckGo | Поддерживается | Управляемая приватная среда в совместимых сборках без песочницы |
| Редакции Chrome/Chromium, Edge, Brave и Vivaldi | Поддерживается | Найденные профили и поддерживаемые приватные комбинации |
| Редакции Firefox | Поддерживается | Найденные профили и поддерживаемые приватные комбинации |
| Opera, Arc и Orion | Поддерживается | Обычные ссылки на уровне приложения |

Экспериментальные профили Safari включаются по желанию в настройках Браузеров (частные окна Safari не поддерживаются). DuckDuckGo Private использует изолированное одноразовое состояние, которое PickVia очищает после выхода.

## Установка

Требуется Mac на Apple Silicon с macOS 14 Sonoma или новее. В macOS 26 и новее используется Liquid Glass с переключателем классического вида в Настройках.

Откройте [PickVia-v2.0.3.dmg](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg) и дважды нажмите на **PickVia**, чтобы установить приложение в Программы и запустить его.

Маршрутизация выполняется локально без телеметрии, поиск профилей читает только локальные метаданные профилей (никогда историю, файлы cookie или пароли), а опциональные обновления Sparkle 2 проверяются подписью Ed25519.

## Локальная сборка

```sh
PICKVIA_SIGNING_IDENTITY="<certificate-sha1>" zsh scripts/build-app.sh
```

Задайте `PICKVIA_SIGNING_IDENTITY` или сохраните SHA-1 вашего сертификата в игнорируемом Git файле `.signing-identity`. Локальная сборка с подписью Apple Development или ad-hoc отличается от публичной загрузки, подписанной Developer ID и нотаризованной Apple.

---

[Все возможности](https://kiteretsu903.github.io/pick-via/features.html) &nbsp;&nbsp; [Журнал изменений](https://kiteretsu903.github.io/pick-via/changelog.html) &nbsp;&nbsp; [Политика конфиденциальности](https://kiteretsu903.github.io/pick-via/privacy.html) &nbsp;&nbsp; [Лицензия MIT](../../LICENSE)
