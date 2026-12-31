# PickVia

<!-- Generated language navigation -->
[English](../../README.md) | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md) | **한국어** | [Español](README.es.md) | [Français](README.fr.md) | [Deutsch](README.de.md) | [Português (Brasil)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md) | [हिन्दी](README.hi.md)
<!-- End language navigation -->

<p align="center">
  <img src="../../Support/Icons/PickViaArtwork.png" width="96" alt="PickVia 앱 아이콘">
</p>

<p align="center"><strong>PickVia</strong>는 웹 링크, 이메일 링크, 파일을 원하는 브라우저, 프로필, 메일 앱 또는 편집기로 연결하는 무료 오픈소스 macOS 앱입니다.</p>

<p align="center">
  <a href="https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg"><strong>v2.0.3 다운로드</strong></a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/">웹사이트</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://kiteretsu903.github.io/pick-via/features.html">모든 기능</a>
  &nbsp;&nbsp;&nbsp;
  <a href="https://github.com/kiteretsu903/pick-via/releases">릴리스</a>
</p>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ko/browser-chooser-dark.webp"><img src="../../site/assets/screenshots/ko/browser-chooser.webp" alt="Chrome, Firefox, Brave 프로필, 비공개 모드, Safari와 단일 키 단축키가 표시된 PickVia 브라우저 선택기" width="900"></picture>
</p>

마우스, 화살표 키 또는 단일 키 단축키로 브라우저, 프로필 또는 비공개 창을 선택하세요.

## 주요 기능

<table>
  <tr>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ko/rules-settings-dark.webp"><img src="../../site/assets/screenshots/ko/rules-settings.webp" alt="도메인 예외 규칙과 링크 시험하기 미리보기가 표시된 PickVia 연결 규칙 및 테스트 창"></picture>
      <br><strong>규칙 및 프로필</strong><br>
      기본 브라우저를 정하고 도메인, 경로, 원본 앱 또는 보조 키 기준의 우선순위 예외 규칙을 추가하세요. <strong>링크 시험하기</strong>로 로컬에서 규칙을 확인하거나 <code>pickvia://</code>로 라우팅을 호출할 수 있습니다.
    </td>
    <td width="50%" valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ko/mail-chooser-dark.webp"><img src="../../site/assets/screenshots/ko/mail-chooser.webp" alt="Apple Mail, Microsoft Outlook, Thunderbird가 표시된 PickVia 메일 선택기"></picture>
      <br><strong>메일 및 웹메일</strong><br>
      <code>mailto:</code> 링크를 설치된 메일 앱이나 원하는 브라우저 프로필의 Gmail, Outlook, Fastmail에서 열 수 있습니다. 받는 사람, 제목 및 메시지 본문은 기본적으로 숨겨집니다.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ko/files-settings-dark.webp"><img src="../../site/assets/screenshots/ko/files-settings.webp" alt="확장자별 기본값, 선택기 앱, 단축키 및 정렬 순서를 보여주는 PickVia 파일 설정"></picture>
      <br><strong>파일</strong><br>
      확장자나 콘텐츠 유형별로 기본 앱을 지정하거나 매번 묻도록 설정하고, Finder의 <strong>다음으로 열기</strong>로도 열 수 있습니다. 파일은 변경 없이 전달됩니다.
    </td>
    <td valign="top">
      <picture><source media="(prefers-color-scheme: dark)" srcset="../../site/assets/screenshots/ko/settings-dark.webp"><img src="../../site/assets/screenshots/ko/settings.webp" alt="전체 토글, 프로필, 비공개 모드 및 연결 규칙 및 테스트를 보여주는 PickVia 브라우저 설정"></picture>
      <br><strong>브라우저 설정</strong><br>
      하나의 네이티브 설정 창에서 브라우저 켜고 끄기, 프로필 탐색, 대상 순서 변경, 단일 키 단축키 지정을 모두 처리할 수 있습니다.
    </td>
  </tr>
</table>

## 브라우저 지원

| 브라우저 제품군 | 일반 열기 | 프로필 및 비공개 모드 |
| --- | --- | --- |
| Safari 및 Safari Technology Preview | 지원 | 일반 링크; 실험적 Safari 프로필(선택 활성화) |
| DuckDuckGo | 지원 | 호환되는 비샌드박스 빌드의 관리형 비공개 환경 |
| Chrome/Chromium, Edge, Brave, Vivaldi 에디션 | 지원 | 발견된 프로필 및 지원되는 비공개 조합 |
| Firefox 에디션 | 지원 | 발견된 프로필 및 지원되는 비공개 조합 |
| Opera, Arc, Orion | 지원 | 일반 앱 단위 링크 |

실험적 Safari 프로필은 브라우저 설정에서 선택 활성화할 수 있습니다(Safari 비공개 창은 미지원). DuckDuckGo 비공개 모드는 격리된 일회용 상태를 사용하며 종료 후 PickVia가 정리합니다.

## 설치

macOS 14 Sonoma 이상이 설치된 Apple Silicon Mac이 필요합니다. macOS 26 이상에서는 Liquid Glass가 적용되며 설정에서 클래식 모양으로 전환할 수 있습니다.

[PickVia-v2.0.3.dmg](https://github.com/kiteretsu903/pick-via/releases/download/v2.0.3/PickVia-v2.0.3.dmg)를 열고 **PickVia**를 더블 클릭하면 응용 프로그램 폴더에 설치되고 실행됩니다.

라우팅은 텔레메트리 없이 로컬에서 처리되며, 프로필 탐색은 로컬 프로필 메타데이터만 읽고(방문 기록, 쿠키, 암호는 읽지 않음) 선택형 Sparkle 2 업데이트는 Ed25519 서명 검증을 사용합니다.

## 로컬 빌드

```sh
PICKVIA_SIGNING_IDENTITY="<certificate-sha1>" zsh scripts/build-app.sh
```

`PICKVIA_SIGNING_IDENTITY`를 설정하거나 Git에서 제외된 `.signing-identity` 파일에 인증서 SHA-1을 입력하세요. 로컬 Apple Development 또는 임시 서명 빌드는 Developer ID로 서명되고 공증된 공개 다운로드 버전과 구분됩니다.

---

[모든 기능](https://kiteretsu903.github.io/pick-via/features.html) &nbsp;&nbsp; [변경 로그](https://kiteretsu903.github.io/pick-via/changelog.html) &nbsp;&nbsp; [개인정보 처리방침](https://kiteretsu903.github.io/pick-via/privacy.html) &nbsp;&nbsp; [MIT 라이선스](../../LICENSE)
