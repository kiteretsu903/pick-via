# PickVia

<!-- Generated language navigation -->
[English](../../README.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · **Português (Brasil)** · [Русский](README.ru.md) · [العربية](README.ar.md) · [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="Ícone do aplicativo PickVia" width="128"></p>

O PickVia ajuda você a escolher o aplicativo certo para um link da web, um link de e-mail ou um arquivo.

**A próxima versão, com foco nas funções essenciais, está em desenvolvimento neste branch.** O download público continua sendo a [v1.5.1](https://github.com/kiteretsu903/pick-via/releases/tag/v1.5.1), que não inclui todas as mudanças descritas abaixo. As capturas mostram a interface em inglês.

Na próxima versão, o Liquid Glass vem ativado por padrão no macOS 26 ou posterior. Desative-o em Geral → Comportamento para usar materiais clássicos e botões com bordas. A mudança é imediata; o macOS 14–15 usa a aparência clássica.

[Site](https://kiteretsu903.github.io/pick-via/) · [Versões públicas](https://github.com/kiteretsu903/pick-via/releases) · [Preparação do lançamento](../../docs/releases/refocus-readiness.md)

## Idiomas

Os recursos existentes do aplicativo e do site abrangem 80 idiomas, incluindo layouts da direita para a esquerda. Este README está disponível em 12 idiomas. As telas novas e mantidas estão sendo verificadas como parte da próxima versão.

## Download

[Baixe a versão pública atual](https://github.com/kiteretsu903/pick-via/releases/latest).

O PickVia destina-se ao macOS 14 Sonoma ou posterior em Macs com Apple Silicon.

## Instalação

1. Abra o DMG baixado e arraste o **PickVia** para **Aplicativos**.
2. Abra o PickVia e siga a configuração inicial para defini-lo como o aplicativo que processa links HTTP/HTTPS.
3. A configuração de e-mail é opcional.

A próxima versão também permite selecionar o PickVia no menu **Abrir Com** do Finder para um arquivo; essa novidade não faz parte do download público atual.

O download atual da v1.5.1 usa um certificado Apple Development e não é notarizado. Se o macOS o bloquear, confira a página da versão e use o controle **Privacidade e Segurança → Abrir Mesmo Assim** do sistema somente se confiar na origem. A próxima versão ainda não é uma versão pública notarizada.

## Links da web e regras simples

Escolha um navegador ativado, um perfil encontrado ou um modo privado compatível. Nos ajustes de navegadores, você pode ativar, ocultar, renomear e reordenar os destinos. Conceda acesso aos perfis apenas quando precisar; o acesso pode ser removido depois.

Pergunte a cada vez ou escolha um destino habitual e adicione exceções ordenadas para um domínio, caminho, aplicativo de origem ou teclas modificadoras. A primeira exceção correspondente é aplicada. **Testar um link** explica o resultado localmente, sem abrir um aplicativo nem fazer uma solicitação de rede.

Use o mouse, as teclas de seta, números ou atalhos de uma só tecla, Return e Escape. O seletor começa sem um destino previamente selecionado pelo teclado. Você pode copiar o link original da web.

`pickvia://open?url=…` aplica as regras salvas; `pickvia://choose?url=…` solicita uma escolha para aquele pedido. Codifique o destino com escapes de porcentagem como um único valor da consulta. A abertura pela área de transferência aceita links HTTP/HTTPS explícitos. O Handoff comum de páginas da web continua disponível.

<p align="center"><img src="../../docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="Seletor de navegador do PickVia com perfis de exemplo" width="900"></p>

## Navegadores compatíveis

Esta tabela descreve o escopo mantido. A verificação nativa final é acompanhada em [preparação do lançamento](../../docs/releases/refocus-readiness.md); isso não significa que todas as versões de navegador e todos os estados de inicialização tenham sido aprovados.

| Família de navegadores | Abertura normal | Perfis e modo privado |
| --- | --- | --- |
| Safari e Safari Technology Preview | Mantida | Apenas links comuns |
| DuckDuckGo | Mantida | Ambiente privado gerenciado em compilações compatíveis sem sandbox |
| Edições do Chrome/Chromium, Edge, Brave e Vivaldi | Mantida | Perfis encontrados e combinações de modo privado compatíveis |
| Edições do Firefox | Mantida | Perfis encontrados e combinações de modo privado compatíveis |
| Opera, Arc e Orion | Mantida | Links comuns no nível do aplicativo |

O modo privado do DuckDuckGo usa dados de estado separados e descartáveis. O PickVia os mantém separados dos dados comuns e limpa o estado que gerencia após o encerramento do processo do navegador, incluindo a recuperação em uma inicialização posterior do PickVia. Uma falha ao iniciar o modo privado mantém o pedido atual; ela não abre uma janela comum automaticamente.

A automação de perfis e do modo privado do Safari, assim como os Safari Web Apps, será removida na próxima versão. Os destinos existentes de perfis do Safari ficarão indisponíveis, em vez de se tornarem destinos comuns do Safari automaticamente. Selecione outro destino explicitamente. A abertura normal no Safari continua disponível.

## E-mail e Webmail

Escolha entre os aplicativos `mailto:` instalados. Por padrão, o seletor oculta destinatários, assuntos e texto da mensagem. Os destinos de e-mail selecionam um aplicativo, não uma conta ou identidade dentro dele.

A próxima versão mantém os destinos integrados do Gmail, Outlook para trabalho ou escola, Outlook.com e Fastmail em um navegador/perfil selecionado. O suporte se limita aos campos que cada provedor consegue incluir corretamente em um rascunho; links do Outlook com Cc/Bcc precisam de outro destino. Confira o rascunho antes de enviar. URLs de rascunhos podem aparecer no histórico do navegador que os recebe.

<p align="center"><img src="../../docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="Seletor de e-mail do PickVia com dados de exemplo" width="900"></p>

## Escolha aplicativos por formato de arquivo

Em **Arquivos**, adicione uma extensão ou um tipo de conteúdo comum e escolha os aplicativos oferecidos para ele. Defina a ordem e os atalhos de uma só tecla e escolha entre perguntar a cada vez ou usar um aplicativo por padrão. Uma correspondência por extensão tem prioridade sobre um tipo de conteúdo geral.

No Finder, use **Abrir Com → PickVia**. O PickVia passa o arquivo original ao aplicativo escolhido. Cancelar não envia nada; se o arquivo ou aplicativo estiver indisponível, você poderá corrigir o problema ou cancelar. Os ajustes de formato salvos continuam funcionando após uma reinicialização.

Salvar esses ajustes não muda as associações padrão do Finder. Você pode alterar uma associação explicitamente pelo Finder. Pastas, ações na pasta superior, impressão, tratamento específico de executáveis e regras complexas de arquivos estão fora do escopo da próxima versão.

## Privacidade

- O encaminhamento é local. O PickVia não mantém histórico dos links abertos, do conteúdo de e-mails ou de arquivos.
- Os ajustes e as permissões de acesso aos perfis ficam neste Mac. A descoberta de perfis lê os metadados necessários para identificá-los, não o histórico de navegação, cookies, senhas salvas ou o conteúdo de páginas.
- Os links e arquivos selecionados são entregues ao aplicativo escolhido. O Webmail é processado pelo navegador e pelo provedor que o recebem.
- A busca manual por atualizações acessa o GitHub. Não há solicitação de atualização na inicialização, conta, publicidade ou telemetria.

Remova as permissões de acesso aos perfis nos ajustes de navegadores quando não forem mais necessárias. Consulte a [Política de Privacidade](https://kiteretsu903.github.io/pick-via/privacy.html), incluindo o aviso sobre a próxima versão.

## Compilação local

Use `PICKVIA_SIGNING_IDENTITY` ou o arquivo de impressão digital `.signing-identity`, ignorado pelo Git, com `scripts/build-app.sh`. Uma compilação local com Apple Development ou assinatura ad hoc é diferente de um download público notarizado. As verificações restantes do lançamento e os requisitos externos de assinatura estão registrados em [preparação do lançamento](../../docs/releases/refocus-readiness.md).

## Licença

MIT. Consulte [LICENSE](../../LICENSE).
