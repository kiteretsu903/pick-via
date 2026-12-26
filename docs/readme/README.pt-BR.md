# PickVia

<!-- Generated language navigation -->
[English](../../README.md) | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | [Español](README.es.md) | [Français](README.fr.md) | [Deutsch](README.de.md) | **Português (Brasil)** | [Русский](README.ru.md) | [العربية](README.ar.md) | [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="Ícone do app PickVia" width="128"></p>

O PickVia direciona cada link da web, e-mail e arquivo para o navegador, perfil, app de e-mail ou editor que você escolher no macOS.

No macOS 26 ou posterior, o PickVia usa Liquid Glass por padrão e pode voltar à aparência clássica do macOS a qualquer momento em Geral → Comportamento. O macOS 14–15 usa a aparência clássica.

[Site](https://kiteretsu903.github.io/pick-via/) | [Versões públicas](https://github.com/kiteretsu903/pick-via/releases) | [Notas da versão v2.0.1](../../docs/releases/v2.0.1.md)

## Idiomas

O PickVia está localizado em 12 idiomas no app, no site e no README, incluindo suporte a layout da direita para a esquerda (RTL) para árabe.

## Download

[Baixar PickVia v2.0.1](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.1/PickVia-v2.0.1.dmg) | [Todas as versões](https://github.com/kiteretsu903/pick-via/releases)

O PickVia requer macOS 14 Sonoma ou posterior em Apple Silicon.

## Instalação

1. Abra `PickVia-v2.0.1.dmg` e dê um clique duplo em **PickVia** para instalá-lo automaticamente em **Aplicativos** e iniciá-lo.
2. Siga as instruções para escolher os navegadores. Você pode definir o PickVia como navegador padrão depois.
3. A configuração de e-mail, os perfis experimentais do Safari e o roteamento de arquivos são opcionais e podem ser ajustados a qualquer momento nos Ajustes.

## Links da web e regras simples

Escolha um navegador habilitado, um perfil descoberto ou um modo privado compatível. Nos Ajustes de Navegadores, use seletores gerais por navegador, seções desativadas recolhíveis e reordenação por arraste ou setas para manter a lista organizada. Para usar os perfis de um navegador, clique em **Buscar perfis**. O PickVia busca nomes e IDs de perfis nos ajustes do navegador. Ele não lê seu histórico, senhas nem cookies.

Pergunte a cada vez ou escolha um destino habitual e adicione exceções ordenadas por domínio, caminho, app de origem ou teclas modificadoras. A primeira exceção correspondente vence. **Testar um link** explica o resultado localmente sem abrir nenhum app nem fazer requisição de rede.

Use o mouse, setas, números ou atalhos de tecla única atribuídos, Return e Escape. O seletor abre com seleção neutra de teclado e permite copiar o link original.

`pickvia://open?url=…` aplica as regras salvas; `pickvia://choose?url=…` pergunta para aquela solicitação. Codifique o destino em porcentagem como um único valor de consulta. A abertura pela área de transferência aceita links HTTP/HTTPS explícitos. O Handoff comum de páginas da web continua compatível.

<p align="center"><img src="../../site/assets/screenshots/pt-BR/browser-chooser.webp" alt="Seletor de navegadores do PickVia com perfis fictícios" width="900"></p>

## Suporte a navegadores

| Família de navegador | Abertura normal | Perfis e modo privado |
| --- | --- | --- |
| Safari e Safari Technology Preview | Compatível | Links comuns; perfis experimentais do Safari (opcional) |
| DuckDuckGo | Compatível | Ambiente privado gerenciado em compilações compatíveis sem sandbox |
| Edições do Chrome/Chromium, Edge, Brave e Vivaldi | Compatível | Perfis descobertos e combinações privadas compatíveis |
| Edições do Firefox | Compatível | Perfis descobertos e combinações privadas compatíveis |
| Opera, Arc e Orion | Compatível | Links comuns em nível de app |

O DuckDuckGo Privado usa estado descartável separado. O PickVia mantém esse estado isolado dos dados comuns e limpa o estado próprio quando o processo do navegador termina, incluindo recuperação após reiniciar o PickVia depois. Uma falha no modo privado permanece na solicitação atual e não abre silenciosamente uma janela normal.

O roteamento experimental de perfis do Safari é opcional nos Ajustes de Navegadores. Como o Safari não oferece uma API pública de perfis, o PickVia exibe um aviso prévio de privacidade e orienta a concessão de permissão restrita em **Substituição de Proteção do Sistema e de Apps** no macOS 27.3+ (ou **Acessibilidade** em versões anteriores do macOS). A automação de navegação privada do Safari não é suportada.

## E-mail e Webmail

Escolha entre os aplicativos `mailto:` instalados. O seletor oculta destinatários, assuntos e texto da mensagem por padrão. Os destinos de e-mail selecionam um aplicativo, não uma conta ou identidade dentro dele.

O PickVia também inclui destinos integrados para Gmail, Outlook para trabalho ou escola, Outlook.com e Fastmail no navegador ou perfil escolhido. O suporte limita-se aos campos que cada provedor consegue preencher corretamente; links do Outlook com Cc/Cco precisam de outro destino. Confira o rascunho antes de enviar; URLs de rascunho podem aparecer no histórico do navegador receptor.

<p align="center"><img src="../../site/assets/screenshots/pt-BR/mail-chooser.webp" alt="Seletor de e-mail do PickVia usando dados fictícios" width="900"></p>

## Escolher apps por formato de arquivo

Nos novos ajustes de **Arquivos** em duas colunas, adicione uma extensão ou tipo de conteúdo comum e escolha entre os modos **Escolha Rápida** e **Personalizado**. Os apps padrão são preenchidos automaticamente e a ação em lote **Definir Tudo** alinha vários formatos rapidamente. Defina a ordem e os atalhos de tecla única, e decida se quer perguntar sempre ou abrir com um app padrão. Uma correspondência por extensão tem prioridade sobre um tipo de conteúdo geral.

No Finder, use **Abrir Com → PickVia** ou defina o PickVia como manipulador dos tipos configurados. O PickVia envia o arquivo original sem alterações ao app escolhido. Cancelar não envia nada; se o arquivo ou app estiver indisponível, você pode recuperar ou cancelar.

<p align="center"><img src="../../site/assets/screenshots/pt-BR/files-settings.webp" alt="Ajustes de Arquivos do PickVia exibindo os modos Escolha Rápida e Personalizado" width="780"></p>

## Atualizações

O PickVia oferece atualizações automáticas e manuais no app sem telemetria e sem enviar dados pessoais, links, uso ou dados do dispositivo. Você pode desativar as verificações automáticas quando quiser nos ajustes de **Sobre** ou verificar manualmente em **Verificar atualizações**.

## Privacidade

- O roteamento é local. O PickVia não mantém histórico de links abertos, conteúdo de e-mail ou arquivos.
- Ajustes e permissões de acesso a perfis ficam neste Mac. A descoberta de perfis lê apenas os metadados necessários para identificá-los, nunca histórico de navegação, cookies, senhas salvas ou conteúdo das páginas.
- Links e arquivos selecionados são entregues diretamente ao app que você escolher. O webmail é tratado pelo navegador receptor e pelo provedor.
- As verificações opcionais automáticas ou manuais de atualização usam o Sparkle 2 com verificação de assinatura Ed25519 em um arquivo estático `appcast.xml` no GitHub Pages apenas com notas de versão embutidas. Não há conta, anúncios, rastreamento nem telemetria.

Remova permissões de perfis nos Ajustes de Navegadores quando não precisar mais delas. Veja a [Política de Privacidade](https://kiteretsu903.github.io/pick-via/privacy.html).

## Compilar localmente

Use `PICKVIA_SIGNING_IDENTITY` ou o arquivo de impressão digital `.signing-identity` ignorado pelo Git com `scripts/build-app.sh`. Uma compilação local com Apple Development ou assinatura ad-hoc é distinta do download público assinado com Developer ID e notarizado.

## Licença

MIT. Consulte [LICENSE](../../LICENSE).
