# PickVia

<!-- Generated language navigation -->
[English](../../README.md) | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | [Español](README.es.md) | [Français](README.fr.md) | [Deutsch](README.de.md) | **Português (Brasil)** | [Русский](README.ru.md) | [العربية](README.ar.md) | [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center">
  <img src="../../Support/Icons/PickViaArtwork.png" width="96" alt="Ícone do app PickVia">
</p>

<p align="center"><strong>PickVia</strong> é um app gratuito e de código aberto para macOS que direciona links da web, links de e-mail e arquivos para o navegador, perfil, app de e-mail ou editor que você escolher.</p>

<p align="center">
  <a href="https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg"><strong>Baixar v2.0.3</strong></a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/">Site</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/features.html">Todos os recursos</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://github.com/kiteretsu903/pick-via/releases">Versões</a>
</p>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/pt-BR/browser-chooser-dark.webp"><img src="../../site/assets/screenshots/pt-BR/browser-chooser.webp" alt="Seletor de navegadores do PickVia exibindo perfis do Chrome, Firefox e Brave, modo privado e Safari com atalhos de tecla única" width="900"></picture>
</p>

Escolha um navegador, perfil ou janela privada com o mouse, as teclas de seta ou atalhos de tecla única.

## Recursos

<table>
  <tr>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/pt-BR/rules-settings-dark.webp"><img src="../../site/assets/screenshots/pt-BR/rules-settings.webp" alt="Janela Roteamento e teste do PickVia exibindo exceções de domínio e prévia de Testar um link"></picture>
      <br><strong>Regras e perfis</strong><br>
      Defina um navegador habitual e adicione exceções ordenadas por domínio, caminho, app de origem ou tecla modificadora. Teste regras localmente com <strong>Testar um link</strong> ou acione o roteamento com <code>pickvia://</code>.
    </td>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/pt-BR/mail-chooser-dark.webp"><img src="../../site/assets/screenshots/pt-BR/mail-chooser.webp" alt="Seletor de e-mail do PickVia exibindo Apple Mail, Microsoft Outlook e Thunderbird"></picture>
      <br><strong>E-mail e webmail</strong><br>
      Abra links <code>mailto:</code> em apps de e-mail instalados ou no Gmail, Outlook e Fastmail em qualquer perfil de navegador. Destinatários, assuntos e texto da mensagem ficam ocultos por padrão.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/pt-BR/files-settings-dark.webp"><img src="../../site/assets/screenshots/pt-BR/files-settings.webp" alt="Ajustes de Arquivos do PickVia exibindo padrões por extensão, apps do seletor, atalhos e ordenação"></picture>
      <br><strong>Arquivos</strong><br>
      Defina um app padrão ou pergunte a cada vez por extensão ou tipo de conteúdo, ou abra pelo Finder com <strong>Abrir Com</strong>. Os arquivos passam sem alterações.
    </td>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/pt-BR/settings-dark.webp"><img src="../../site/assets/screenshots/pt-BR/settings.webp" alt="Ajustes de Navegadores do PickVia exibindo chaves gerais, perfis, modo privado e Roteamento e teste"></picture>
      <br><strong>Ajustes de navegadores</strong><br>
      Ative ou desative navegadores, descubra perfis, reordene destinos e atribua atalhos de tecla única em uma única janela nativa de Ajustes.
    </td>
  </tr>
</table>

## Suporte a navegadores

| Família de navegador | Abertura normal | Perfis e modo privado |
| --- | --- | --- |
| Safari e Safari Technology Preview | Compatível | Links comuns; perfis experimentais do Safari (opcional) |
| DuckDuckGo | Compatível | Ambiente privado gerenciado em compilações compatíveis sem sandbox |
| Edições do Chrome/Chromium, Edge, Brave e Vivaldi | Compatível | Perfis descobertos e combinações privadas compatíveis |
| Edições do Firefox | Compatível | Perfis descobertos e combinações privadas compatíveis |
| Opera, Arc e Orion | Compatível | Links comuns em nível de app |

Os perfis experimentais do Safari são opcionais nos Ajustes de Navegadores (janelas privadas do Safari não são compatíveis). O DuckDuckGo Privado usa um estado descartável isolado que o PickVia limpa ao fechar.

## Instalação

Requer um Mac com Apple Silicon rodando macOS 14 Sonoma ou posterior. O Liquid Glass é usado no macOS 26 ou posterior, com opção de aparência clássica nos Ajustes.

Abra [PickVia-v2.0.3.dmg](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg) e dê um clique duplo em **PickVia** para instalá-lo em Aplicativos e iniciá-lo.

O roteamento permanece local sem telemetria, a descoberta de perfis lê apenas metadados locais de perfis (nunca histórico, cookies ou senhas) e as atualizações opcionais do Sparkle 2 usam verificação de assinatura Ed25519.

## Compilar localmente

```sh
PICKVIA_SIGNING_IDENTITY="<certificate-sha1>" zsh scripts/build-app.sh
```

Defina `PICKVIA_SIGNING_IDENTITY` ou coloque o SHA-1 do seu certificado no arquivo `.signing-identity` ignorado pelo Git. Uma compilação local com Apple Development ou assinatura ad-hoc é distinta do download público assinado com Developer ID e notarizado.

---

[Todos os recursos](https://kiteretsu903.github.io/pick-via/features.html) &nbsp;&nbsp; [Registro de alterações](https://kiteretsu903.github.io/pick-via/changelog.html) &nbsp;&nbsp; [Política de Privacidade](https://kiteretsu903.github.io/pick-via/privacy.html) &nbsp;&nbsp; [Licença MIT](../../LICENSE)
