# PickVia

<!-- Generated language navigation -->
[English](../../README.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md) · **한국어** · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Português (Brasil)](README.pt-BR.md) · [Русский](README.ru.md) · [العربية](README.ar.md) · [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="PickVia 앱 아이콘" width="128"></p>

PickVia는 웹 링크, 이메일 링크 또는 파일을 열 때 알맞은 앱을 선택하도록 도와줍니다.

**이 브랜치에서는 핵심 기능에 집중한 다음 버전을 개발하고 있습니다.** 공개 다운로드는 여전히 [v1.5.1](https://github.com/kiteretsu903/pick-via/releases/tag/v1.5.1)이며, 아래 설명한 변경 사항이 모두 포함되어 있지는 않습니다. 스크린샷은 영어 화면입니다.

다음 버전에서는 macOS 26 이상에서 Liquid Glass가 기본으로 켜집니다. 일반 → 동작에서 끄면 기존 재질과 테두리 버튼을 사용합니다. 변경은 즉시 적용되며 macOS 14–15에서는 기존 모양을 사용합니다.

[웹사이트](https://kiteretsu903.github.io/pick-via/) · [공개 릴리스](https://github.com/kiteretsu903/pick-via/releases) · [릴리스 준비](../../docs/releases/refocus-readiness.md)

## 언어

기존 앱과 웹사이트 리소스는 오른쪽에서 왼쪽으로 읽는 레이아웃을 포함해 80개 언어를 지원합니다. 이 README는 12개 언어로 제공됩니다. 새 화면과 유지되는 화면은 다음 버전의 일부로 검증하고 있습니다.

## 다운로드

[현재 공개 릴리스 다운로드](https://github.com/kiteretsu903/pick-via/releases/latest).

PickVia는 Apple Silicon Mac의 macOS 14 Sonoma 이상을 대상으로 합니다.

## 설치

1. 다운로드한 DMG를 열고 **PickVia**를 **응용 프로그램**으로 드래그합니다.
2. PickVia를 열고 시작 안내에 따라 HTTP/HTTPS 링크를 처리하는 앱으로 설정합니다.
3. 메일 설정은 선택 사항입니다.

다음 버전에서는 파일에 대해 Finder의 **다음으로 열기** 메뉴에서 PickVia를 선택할 수도 있습니다. 이 추가 기능은 현재 공개 다운로드에 포함되지 않습니다.

현재 다운로드할 수 있는 v1.5.1은 Apple Development 인증서로 서명되었으며 공증되지 않았습니다. macOS에서 차단하면 릴리스 페이지를 확인하고, 배포 출처를 신뢰하는 경우에만 시스템의 **개인정보 보호 및 보안 → 확인 없이 열기**를 사용하세요. 다음 버전도 아직 공증된 공개 릴리스가 아닙니다.

## 웹 링크와 간단한 규칙

활성화된 브라우저, 검색된 프로필 또는 지원되는 비공개 모드를 선택합니다. 브라우저 설정에서 대상을 활성화하거나 숨기고, 이름과 순서를 바꿀 수 있습니다. 프로필 접근은 필요할 때만 허용하고 나중에 해제할 수 있습니다.

매번 묻도록 하거나 기본 대상을 선택한 뒤 도메인, 경로, 요청을 보낸 앱 또는 보조 키에 대한 예외를 순서대로 추가하세요. 처음 일치하는 예외가 적용됩니다. **링크 시험**은 앱을 열거나 네트워크 요청을 보내지 않고 로컬에서 결과를 설명합니다.

마우스, 화살표 키, 숫자 또는 지정한 단일 키 단축키, Return, Escape를 사용할 수 있습니다. 선택기는 키보드 대상이 미리 선택되지 않은 상태로 시작합니다. 원본 웹 링크를 복사할 수도 있습니다.

`pickvia://open?url=…`은 저장된 규칙을 적용하고, `pickvia://choose?url=…`는 해당 요청에 대해 선택하도록 합니다. 대상 URL을 하나의 쿼리 값으로 퍼센트 인코딩하세요. 클립보드 열기는 명시적인 HTTP/HTTPS 링크를 받습니다. 일반 웹페이지 Handoff도 계속 지원합니다.

<p align="center"><img src="../../docs/screenshots/pickvia-browser-chooser-backdrop@2x.png" alt="예시 브라우저 프로필을 표시하는 PickVia 브라우저 선택기" width="900"></p>

## 브라우저 지원

이 표는 유지할 기능의 범위를 설명합니다. 최종 네이티브 검증은 [릴리스 준비](../../docs/releases/refocus-readiness.md)에 기록하며, 모든 브라우저 버전과 시작 상태가 검증을 통과했다는 의미는 아닙니다.

| 브라우저 계열 | 일반 열기 | 프로필 및 비공개 모드 |
| --- | --- | --- |
| Safari 및 Safari Technology Preview | 유지 | 일반 링크만 |
| DuckDuckGo | 유지 | 호환되는 비샌드박스 빌드의 관리형 비공개 환경 |
| Chrome/Chromium, Edge, Brave 및 Vivaldi 에디션 | 유지 | 검색된 프로필과 지원되는 비공개 모드 조합 |
| Firefox 에디션 | 유지 | 검색된 프로필과 지원되는 비공개 모드 조합 |
| Opera, Arc 및 Orion | 유지 | 일반 앱 수준의 링크 열기 |

DuckDuckGo 비공개 모드는 분리된 일회성 상태 데이터를 사용합니다. PickVia는 이를 일반 데이터와 분리하고 브라우저 프로세스가 종료된 뒤 자신이 관리하는 상태 데이터를 정리합니다. 이후 PickVia를 다시 시작했을 때의 복구도 포함됩니다. 비공개 모드 실행에 실패하면 현재 요청을 유지하며 일반 창을 자동으로 열지 않습니다.

Safari 프로필/비공개 모드 자동화와 Safari Web App은 다음 버전에서 제거됩니다. 기존 Safari 프로필 대상은 일반 Safari 대상으로 자동 변경되는 대신 사용할 수 없는 상태가 됩니다. 다른 대상을 직접 선택하세요. 일반 Safari로 여는 기능은 유지됩니다.

## 메일과 Webmail

설치된 `mailto:` 앱 중에서 선택할 수 있습니다. 선택기는 기본적으로 받는 사람, 제목, 메시지 본문을 숨깁니다. 메일 대상은 앱을 선택하며, 해당 앱 안의 계정이나 발신자 ID를 선택하지는 않습니다.

다음 버전은 선택한 브라우저/프로필에서 여는 기본 제공 Gmail, 직장 또는 학교용 Outlook, Outlook.com, Fastmail 대상을 유지합니다. 각 제공업체가 올바르게 작성할 수 있는 초안 필드만 지원합니다. Cc/Bcc가 있는 Outlook 링크에는 다른 대상이 필요합니다. 보내기 전에 초안을 확인하세요. 초안 URL은 받는 브라우저의 방문 기록에 남을 수 있습니다.

<p align="center"><img src="../../docs/screenshots/pickvia-mail-chooser-backdrop@2x.png" alt="예시 이메일 데이터를 사용하는 PickVia 메일 선택기" width="900"></p>

## 파일 형식별 앱 선택

**파일** 설정에서 확장자 또는 일반적인 콘텐츠 유형을 추가하고 해당 형식에 표시할 앱을 선택하세요. 순서와 단일 키 단축키를 설정한 뒤 매번 묻거나 기본 앱 하나를 사용하도록 선택합니다. 확장자 일치는 일반적인 콘텐츠 유형보다 우선합니다.

Finder에서 **다음으로 열기 → PickVia**를 사용하세요. PickVia는 선택한 앱에 원본 파일을 전달합니다. 취소하면 아무것도 전달하지 않습니다. 파일이나 앱을 사용할 수 없으면 복구하거나 취소할 수 있습니다. 저장한 형식 설정은 다시 시작한 뒤에도 유지됩니다.

이 설정을 저장해도 Finder의 기본 연결은 바뀌지 않습니다. 연결은 Finder에서 직접 변경할 수 있습니다. 폴더, 상위 폴더 동작, 인쇄, 실행 파일 전용 처리와 복잡한 파일 규칙은 다음 버전의 범위에 포함되지 않습니다.

## 개인정보 보호

- 라우팅은 로컬에서 처리됩니다. PickVia는 열린 링크, 메일 내용 또는 파일의 기록을 저장하지 않습니다.
- 설정과 프로필 접근 권한은 이 Mac에 보관됩니다. 프로필 검색은 프로필 식별에 필요한 메타데이터만 읽으며 방문 기록, 쿠키, 저장된 암호 또는 페이지 내용은 읽지 않습니다.
- 선택한 링크와 파일은 지정한 앱에 전달됩니다. Webmail은 받는 브라우저와 제공업체가 처리합니다.
- 수동으로 업데이트를 확인하면 GitHub에 연결합니다. 시작 시 업데이트 요청, 계정, 광고 또는 원격 측정은 없습니다.

프로필 접근 권한이 더 이상 필요하지 않으면 브라우저 설정에서 해제하세요. 다음 버전 안내가 포함된 [개인정보 처리방침](https://kiteretsu903.github.io/pick-via/privacy.html)을 참고하세요.

## 로컬 빌드

`PICKVIA_SIGNING_IDENTITY` 또는 Git 추적에서 제외된 `.signing-identity` 지문 파일을 `scripts/build-app.sh`와 함께 사용하세요. 로컬 Apple Development 또는 임시 서명 빌드는 공증된 공개 다운로드와 구분됩니다. 남은 릴리스 검증과 외부 서명 요건은 [릴리스 준비](../../docs/releases/refocus-readiness.md)에 기록되어 있습니다.

## 라이선스

MIT. [LICENSE](../../LICENSE)를 참고하세요.
