# PickVia

<!-- Generated language navigation -->
[English](../../README.md) | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md) | **한국어** | [Español](README.es.md) | [Français](README.fr.md) | [Deutsch](README.de.md) | [Português (Brasil)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md) | [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center"><img src="../../Support/Icons/PickViaArtwork.png" alt="PickVia 앱 아이콘" width="128"></p>

PickVia는 macOS에서 모든 웹 링크, 이메일, 파일을 원하는 브라우저, 프로필, 메일 앱 또는 편집기로 바로 연결합니다.

macOS 26 이상에서는 기본적으로 Liquid Glass를 사용하며, 일반 → 동작에서 언제든지 클래식 macOS 모양으로 전환할 수 있습니다. macOS 14–15는 클래식 모양을 사용합니다.

[웹사이트](https://kiteretsu903.github.io/pick-via/) | [공개 릴리스](https://github.com/kiteretsu903/pick-via/releases) | [v2.0.1 릴리스 노트](../../docs/releases/v2.0.1.md)

## 언어

PickVia는 아랍어 오른쪽에서 왼쪽(RTL) 레이아웃 지원을 포함해 앱, 웹사이트, README 전반에 걸쳐 12개 언어로 현지화되어 있습니다.

## 다운로드

[PickVia v2.0.1 다운로드](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.1/PickVia-v2.0.1.dmg) | [모든 릴리스](https://github.com/kiteretsu903/pick-via/releases)

PickVia는 Apple Silicon Mac의 macOS 14 Sonoma 이상이 필요합니다.

## 설치

1. `PickVia-v2.0.1.dmg`를 열고 **PickVia**를 더블 클릭하면 **응용 프로그램** 폴더에 자동으로 설치되고 실행됩니다.
2. 화면에 따라 브라우저를 선택하세요. 나중에 PickVia를 기본 브라우저로 지정해도 됩니다.
3. 메일 설정, 실험적 Safari 프로필, 파일 라우팅은 선택 사항이며 설정에서 언제든 구성할 수 있습니다.

## 웹 링크와 간단한 규칙

활성화된 브라우저, 발견된 프로필 또는 지원되는 비공개 모드를 선택할 수 있습니다. 브라우저 설정에서 브라우저별 전체 토글, 비활성화된 섹션 접기, 드래그 또는 화살표 재정렬을 사용해 목록을 깔끔하게 관리하세요. 브라우저 프로필을 사용하려면 **프로필 찾기**를 선택하세요. PickVia는 브라우저 설정에서 프로필 이름과 ID를 찾습니다. 방문 기록, 암호, 쿠키는 읽지 않습니다.

매번 묻도록 두거나 기본 대상을 정한 뒤 도메인, 경로, 원본 앱 또는 보조 키 기준의 우선순위 예외 규칙을 추가할 수 있습니다. 먼저 일치하는 예외가 적용됩니다. **링크 시험하기**는 앱을 열거나 네트워크 요청을 보내지 않고 로컬에서 결과를 설명합니다.

마우스, 화살표 키, 숫자 또는 지정한 단일 키 단축키, Return, Escape를 사용할 수 있습니다. 선택기는 중립 키보드 선택 상태로 시작하며 원본 웹 링크를 복사할 수도 있습니다.

`pickvia://open?url=…`은 저장된 규칙을 적용하고 `pickvia://choose?url=…`은 해당 요청에 대해 선택기를 엽니다. 대상 URL은 하나의 쿼리 값으로 퍼센트 인코딩하세요. 클립보드 열기는 명시적인 HTTP/HTTPS 링크를 지원하며 일반 웹 페이지 Handoff도 그대로 작동합니다.

<p align="center"><img src="../../site/assets/screenshots/ko/browser-chooser.webp" alt="가상 브라우저 프로필이 표시된 PickVia 브라우저 선택기" width="900"></p>

## 브라우저 지원

| 브라우저 제품군 | 일반 열기 | 프로필 및 비공개 모드 |
| --- | --- | --- |
| Safari 및 Safari Technology Preview | 지원 | 일반 링크; 실험적 Safari 프로필(선택 활성화) |
| DuckDuckGo | 지원 | 호환되는 비샌드박스 빌드의 관리형 비공개 환경 |
| Chrome/Chromium, Edge, Brave, Vivaldi 에디션 | 지원 | 발견된 프로필 및 지원되는 비공개 조합 |
| Firefox 에디션 | 지원 | 발견된 프로필 및 지원되는 비공개 조합 |
| Opera, Arc, Orion | 지원 | 일반 앱 단위 링크 |

DuckDuckGo 비공개 모드는 별도의 일회용 상태를 사용합니다. PickVia는 이를 일반 데이터와 분리해 유지하며 브라우저 프로세스가 종료된 뒤 소유한 상태를 정리하고, PickVia를 나중에 재시작한 경우에도 복구 정리를 수행합니다. 비공개 실행이 실패하면 현재 요청에 머무르며 몰래 일반 창을 열지 않습니다.

실험적 Safari 프로필 라우팅은 브라우저 설정에서 선택적으로 켤 수 있습니다. Safari에는 공개 프로필 API가 없으므로 PickVia가 사전에 개인정보 안내를 표시하고 macOS 27.3+의 **시스템 및 앱 보호 재정의**(이전 macOS에서는 **손쉬운 사용**)에서 범위 제한 권한을 허용하도록 안내합니다. Safari 비공개 자동화는 지원되지 않습니다.

## 메일과 웹메일

설치된 `mailto:` 앱 중에서 선택할 수 있습니다. 선택기는 기본적으로 받는 사람, 제목 및 메시지 본문을 숨깁니다. 메일 대상은 앱 안의 특정 계정이나 신원이 아니라 앱 자체를 선택합니다.

PickVia에는 선택한 브라우저나 프로필에서 열리는 기본 내장 Gmail, 직장 또는 학교용 Outlook, Outlook.com, Fastmail 대상도 포함되어 있습니다. 지원 범위는 각 제공업체가 올바르게 작성할 수 있는 필드로 제한되며, 참조/숨은 참조가 포함된 Outlook 링크는 다른 대상이 필요합니다. 보내기 전에 초안을 확인하세요. 초안 URL은 수신 브라우저의 방문 기록에 남을 수 있습니다.

<p align="center"><img src="../../site/assets/screenshots/ko/mail-chooser.webp" alt="가상 이메일 데이터를 사용한 PickVia 메일 선택기" width="900"></p>

## 파일 형식별 앱 선택

새롭게 디자인된 2열 **파일** 설정에서 파일 확장자나 일반 콘텐츠 유형을 추가하고 **빠른 선택** 또는 **사용자 지정** 라우팅 모드를 선택하세요. 기본 앱이 자동으로 채워지며 일괄 **모두 설정**으로 여러 파일 형식을 빠르게 맞출 수 있습니다. 앱 순서와 단일 키 단축키를 지정하고 매번 물을지 하나의 기본 앱으로 열지 결정하세요. 확장자 일치가 일반 콘텐츠 유형보다 우선합니다.

Finder에서 **다음으로 열기 → PickVia**를 사용하거나 구성된 형식의 기본 처리 앱으로 PickVia를 지정하세요. PickVia는 원본 파일을 변경하지 않고 선택한 앱으로 전달합니다. 취소하면 아무것도 전송되지 않으며, 파일이나 앱을 사용할 수 없는 경우 복구하거나 취소할 수 있습니다.

<p align="center"><img src="../../site/assets/screenshots/ko/files-settings.webp" alt="빠른 선택 및 사용자 지정 라우팅 모드를 보여주는 PickVia 파일 설정" width="780"></p>

## 업데이트

PickVia는 텔레메트리 없이 개인, 링크, 사용 또는 기기 데이터를 전혀 전송하지 않는 자동 및 수동 앱 내 업데이트를 지원합니다. **정보** 설정에서 언제든 자동 확인을 끄거나 **업데이트 확인**으로 직접 확인할 수 있습니다.

## 개인정보 보호

- 라우팅은 로컬에서 이루어집니다. PickVia는 열린 링크, 메일 내용 또는 파일의 기록을 보관하지 않습니다.
- 설정과 프로필 접근 권한은 이 Mac에만 저장됩니다. 프로필 탐색은 프로필 식별에 필요한 메타데이터만 읽으며 방문 기록, 쿠키, 저장된 암호 또는 페이지 콘텐츠는 읽지 않습니다.
- 선택한 링크와 파일은 지정한 앱으로 직접 전달됩니다. 웹메일은 수신 브라우저와 제공업체가 처리합니다.
- 선택형 자동 또는 수동 업데이트 확인은 Ed25519 서명 검증이 적용된 Sparkle 2를 사용해 GitHub Pages의 정적 `appcast.xml`만 가져오며 인라인 릴리스 노트만 표시합니다. 계정, 광고, 추적 또는 텔레메트리가 없습니다.

더 이상 필요하지 않은 프로필 권한은 브라우저 설정에서 제거하세요. 자세한 내용은 [개인정보 처리방침](https://kiteretsu903.github.io/pick-via/privacy.html)을 참고하세요.

## 로컬 빌드

`scripts/build-app.sh`와 함께 `PICKVIA_SIGNING_IDENTITY` 또는 Git에서 제외된 `.signing-identity` 지문 파일을 사용하세요. 로컬 Apple Development 또는 임시 서명 빌드는 Developer ID로 서명되고 공증된 공개 다운로드 버전과 구분됩니다.

## 라이선스

MIT. [LICENSE](../../LICENSE)를 참고하세요.
