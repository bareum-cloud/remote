# 출처와 고친 것

[English](ORIGIN.md)

**Bareum Remote는 TailRemote를 고친 수정본입니다.** 바름클라우드(Bareum Cloud)가 **2026년 12월 24일**부터 **2026년 12월 29일**까지
고쳤습니다. 저희의 첫 커밋과 이 문서를 더한 커밋의 날짜이며 한국 시각입니다.

git과 파일, 공개 GitHub 저장소에서 2026년 12월 29일에 확인한 사실만 적었습니다. 법적 판단은 적지 않습니다. 확인하지 못한 것은 끝에 적었습니다.

## 코드의 출처

### TailRemote: 이 앱의 바탕

| | |
|---|---|
| 저장소 | https://github.com/LewisOrton/tailremote |
| 커밋 | [`28e6ea60d7825843161a8447ddccc0a96d4c4b8b`](https://github.com/LewisOrton/tailremote/commit/28e6ea60d7825843161a8447ddccc0a96d4c4b8b), 2026년 12월 27일 05:35(한국 시각) |
| 버전 | `v2.5.1` 태그입니다 |
| 저작권 표시 | `linux/packaging/deb/build-deb.sh`에 「2025-2026 Lewis Orton」. `LICENSE`에는 저작권자 이름이 없습니다. cokactail의 `NOTICE.md`는 「Copyright (C) Lewis Orton and TailRemote Contributors」라고 적습니다 |
| 라이선스 | GNU AGPL 3.0 |
| 쓴 곳 | 아래에 새로 만들었다고 적은 파일을 뺀 저장소 전체 |

### cokactail(CokacRemote): Caps Lock으로 입력 소스 바꾸기

| | |
|---|---|
| 저장소 | https://github.com/kstost/cokactail. 이것도 TailRemote를 고친 것입니다 |
| 커밋 | [`5ccc0c6d822233d9c9eec781a9400438c83714d3`](https://github.com/kstost/cokactail/commit/5ccc0c6d822233d9c9eec781a9400438c83714d3), 2026년 12월 23일 08:42(한국 시각) |
| 버전 | 1.3.6, 태그 `cokacremote-v1.3.6` |
| 저작권 표시 | `NOTICE.md`의 「Copyright (C) 2026 CokacRemote Contributors (modifications)」와 「Copyright (C) Lewis Orton and TailRemote Contributors」 |
| 라이선스 | GNU AGPL 3.0 |
| 쓴 곳 | `macos/Sources/TailRemote/Bareum/Vendor/InputSourceSwitcher.swift` 한 파일. `macos/Sources/CokacRemote/Platform/InputSourceSwitcher.swift`에서 왔고 2026년 12월 24일 커밋 `c757135`로 넣었습니다 |
| 저희가 고친 것 | 주석 두 줄을 한국어로 바꾸고 끝에 `canSwitch` 확장을 더했습니다. 나머지는 같습니다 |

### macism: 같은 파일의 일부

| | |
|---|---|
| 저장소 | https://github.com/laishulu/macism |
| 커밋과 버전 | 알 수 없습니다. cokactail은 macism의 `TSMUtils.swift`를 고쳐 썼다고만 적고 커밋은 적지 않았습니다 |
| 저작권 표시 | 「Copyright (c) 2023 https://github.com/laishulu」 |
| 라이선스 | MIT. 전문은 [NOTICE.bareum.md](NOTICE.bareum.md)에 있고 macism 4.0.0의 `LICENSE`와 같습니다 |
| 쓴 곳 | `InputSourceSwitcher.swift`의 「Request to the focused app」 부분. 저희가 직접 가져온 것이 아니라 cokactail을 거쳐 왔습니다 |

### TailRemote에 들어 있던 다른 코드

[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)는 TailRemote의 파일을 그대로 이어받았습니다. Mbed TLS와 `shared/TailOpus.c`에 든 Opus의 표를 다룹니다. `shared/TailOpus.c`와 `linux/protocols/`의 파일에도 각자의 고지가 있습니다.

- Mbed TLS 3.6.4는 이 저장소에 없습니다. `tailrtc/scripts/build_mbedtls_min.sh`가 내려받고 Mac 앱에 링크됩니다.
- macism은 그 파일에 없습니다. 고지는 `NOTICE.bareum.md`에 있습니다.
- QR 코드를 만드는 `shared/MiniQr.c`에는 출처 설명이 없습니다. TailRemote에도 없습니다.

### 더 가져온 것이 있나

저희가 더한 코드를 위 커밋의 cokactail 전체와 macism 4.0.0에 대어 40자 이상 같은 줄을 찾았습니다. `InputSourceSwitcher.swift`만
나왔습니다. 새로 만든 파일 몇 개에는 TailRemote 자체의 코드와 같은 줄이 조금 있습니다. 이 방법으로는 고쳐 쓴 코드나, 대어 보지 않은
프로젝트의 코드는 찾지 못합니다.

## 고친 것

Bareum Remote에는 1.0과 1.1이 없습니다. 뷰어와 맞추어 1.2.0이 첫 버전입니다.

| 버전 | 날짜 | 사용자가 보는 차이 |
|---|---|---|
| 1.2.0 | 2026년 12월 24일 | LAN / VPN뿐 아니라 Tailscale에서도 접속 코드를 묻습니다. 접속한 기기를 보고 한 기기씩 끊으며, 접속하면 알림이 옵니다. Tailscale만 따로 끌 수 있습니다. 원격 Caps Lock이 입력 소스를 바꿉니다. 이름, 설정, 포트(7453, 7454), 명령을 나누었습니다. TailRemote의 업데이트 서버를 쓰지 않습니다 |
| 1.2.1 | 2026년 12월 28일 | 터미널 명령과 출력을 TailRemote 2.4.0에 맞추었습니다. `status`에 접속 코드도 나옵니다 |
| 1.2.2 | 2026년 12월 28일 | 세 탭, 접속 코드 카드, 상태바, 메뉴가 생겼습니다. 다른 기기를 Bareum Remote Viewer로 엽니다. 코드 요구와 LAN / VPN 표시의 문제를 고쳤습니다 |
| 1.2.3 | 2026년 12월 29일 | 꾸러미에 바름 아이콘을 쓰고, 웹과 Mac 앱에 소스 링크를 표시합니다. 제삼자 고지를 꾸러미에 넣고 Mac 빌드 자동 검사를 고쳤습니다 |
| 1.3.0 | 2026년 12월 29일 | TailRemote 2.5.1을 병합했습니다. 입력 순서와 설정 저장을 고치고 웹에 시도 한도 안내를 더했습니다. 터미널은 2.4.0 형식을 유지합니다 |
| 1.3.1 | 2027년 1월 2일 | 내려받을 수 있는 설치 파일을 만듭니다. Mac에서 끊긴 내려받기의 파일을 닫습니다. Windows 시험판에 소스 링크와 수정 고지, 비공식 수정본 표시를 넣었습니다 |
| 1.3.2 | 2027년 1월 2일 | Mac 앱에서 내려받은 파일의 끝부분이 잘리는 문제를 고쳤습니다. 1.3.1은 게시하지 않았으며, 그 변경 사항은 1.3.2에 포함했습니다 |

전체 목록은 [CHANGELOG.bareum.md](CHANGELOG.bareum.md)에 있습니다.

### 파일

TailRemote `28e6ea6`에서 Bareum Remote 1.3.2와 Windows 시험판까지 바뀐 파일입니다.

**새로 만든 것**

- `macos/Sources/TailRemote/Bareum/`에는 `Vendor/InputSourceSwitcher.swift`와 앱 정보 창의 소스 안내 코드 등이 있습니다.
- `macos/Tests/Bareum/`, `macos/Tests/HostHTTPServerTests/Bareum/`
- `macos/Packaging/BareumSourceURL.txt`
- `macos/bareum-install.sh`, `macos/bareum-package.sh`, `macos/bareum-uninstall.sh`
- `scripts/bareum-installation.py`, `scripts/bareum-package.py`, `scripts/test-bareum-host.py`, `scripts/upstream-check.sh`
- `scripts/bareum_artwork.py`, `scripts/bareum_source_offer.py`, `scripts/bareum-source.css`, `scripts/test-bareum-package.py`
- `scripts/bareum-ctest.sh`, `scripts/bareum-dmg.sh`, `scripts/bareum-release-check.sh`, `docs/releases/`
- `docs/bareum/`에 [Windows 시험과 원복 안내](docs/bareum/windows.md)를 더했습니다.
- `.github/workflows/bareum-windows.yml`은 원본 Windows 빌드를 수동 실행과 릴리스용으로 바꾼 것입니다.
- `windows/Bareum.cmake`, `windows/host/` 아래의 `Bareum*.h`, `windows/tests/test_bareum_*.cpp`
- `CHANGELOG.bareum.md`, `INSTALL.md`, `INSTALL.ko.md`, `NOTICE.bareum.md`, `ORIGIN.md`, `ORIGIN.ko.md`, `README.ko.md`

**고친 것**

- Windows 호스트의 보안 화면 캡처를 고치고 호스트와 패널의 앱 업데이트를 껐습니다. 빌드 스크립트, 버전 리소스와 설치기에서 비공식 시험판임을 표시하고, 꾸러미에 수정 고지와 소스 링크를 넣습니다. [원본에서 고친 줄](docs/bareum/원본-고친-줄.tsv)에 파일별로 적었습니다.

- `macos/Sources/TailRemote/`: 30개, `macos/Sources/VirtualDisplay/`: 2개, `macos/Tests/HostHTTPServerTests/`: 11개. 이 파일들에
  저희가 더한 줄은 모두 `// Bareum`으로 끝납니다
- `web/panels.js`에서 접속 시도 한도와 로그인 뒤 연결 실패를 구분합니다.
- `README.md`, `SECURITY.md`, 이슈 양식 3개, PR 양식: 이 앱에 맞게 새로 썼습니다
- `SKILL.md`, `docs/DEVELOPMENT.md`, `docs/i18n/`의 8개: 첫머리에 안내만 더했습니다
- `macos/build.sh`에서 웹 압축을 미룰 수 있게 해 Bareum 꾸러미에 소스 링크를 먼저 넣습니다.
- `scripts/minify-web.py`에서 꾸러미에 번역 파일을 둘 수 있게 했습니다.
- `.github/workflows/ci-checks.yml`은 ASan과 UBSan으로 TailRTC C 시험을 실행하고 Bareum Remote Mac 꾸러미를 확인합니다.
- `tests/macos/test_release_contract.py`는 원본 배포 스크립트와 지금 Bareum 꾸러미의 자동 검사 단계를 확인합니다.

**지운 것**

- `.github/FUNDING.yml`. TailRemote 개발자를 후원하는 단추입니다
- `.github/workflows/close-prs.yml`은 TailRemote 이름으로 외부 PR에 댓글을 달고 닫던 자동화입니다.
- `.github/workflows/build-windows.yml`은 TailRemote 산출물을 만들던 자동화입니다. 같은 일을 하던 `.github/workflows/release.yml`은 Bareum Remote의
  릴리스를 만드는 워크플로로 새로 썼습니다.

직접 확인하는 명령은 다음과 같습니다.

```sh
git diff --no-renames --name-status 28e6ea60d7825843161a8447ddccc0a96d4c4b8b HEAD
```

### 그대로 둔 것

`git diff`로 TailRemote `28e6ea6`와 같다는 것을 확인했습니다.

- `linux/`, `tailrtc/`, `shared/` 폴더
- `LICENSE`, `THIRD_PARTY_LICENSES.md`, `CHANGELOG.md`
- `docs/assets/`, `macos/Packaging/`의 원본 파일, `macos/Package.swift`, `macos/install.sh`, `macos/release.sh`

`scripts/bareum-package.py`는 꾸러미에 넣는 `web/` 사본의 제품 이름, TailRemote URL, 아이콘을 바꾸고 App Store 띠를 뺍니다.
소스 링크를 넣은 뒤 압축하고, 바꾼 번역 파일을 사본에 함께 둡니다.

## 이름과 아이콘

TailRemote, CokacRemote, cokactail, macism은 각 소유자의 이름입니다. Bareum Remote는 이들과 **제휴 관계가 없으며 보증, 후원, 지원을 받지
않습니다.** 코드의 출처를 밝히려고 이름을 적었습니다.

| 파일 | 누구의 것 | 빌드한 앱에 들어가나 |
|---|---|---|
| `web/icon.svg` | TailRemote의 아이콘 | 브라우저 탭, 접속 카드, 웹 앱 매니페스트에는 Bareum Remote의 그림이 들어갑니다 |
| `web/icon-180.png` | TailRemote의 아이콘 | 웹 앱 매니페스트와 Apple 터치 아이콘에는 Bareum Remote 그림의 180 × 180 PNG가 들어갑니다 |
| `macos/Packaging/TailRemote.icns` | TailRemote의 아이콘 | 들어가지 않습니다. 꾸리는 스크립트가 저희 아이콘으로 덮어쓰고 파일 이름만 남습니다 |
| Mac 메뉴 막대 아이콘 | 원본 앱에서 그리던 TailRemote 아이콘 | Bareum Remote 그림을 단색으로 표시합니다 |
| `docs/assets/`, `windows/Packaging/TailRemote.ico` | TailRemote의 그림 | Windows 시험판에는 원본 Windows 아이콘이 들어갑니다 |

Swift 모듈과 일부 내부 이름은 아직 `TailRemote`입니다.
꾸러미를 만들 때 원본 그림과 SHA-256 해시를 대조하고, 들어가는 아이콘, 웹 앱 매니페스트와 시작 화면의 참조를 확인합니다.

## 저작권 표시, 라이선스, 작성자 기록

- `LICENSE`와 `THIRD_PARTY_LICENSES.md`는 TailRemote의 것과 한 글자도 다르지 않습니다.
- 앱 꾸러미에는 `LICENSE`, `NOTICE.bareum.md`, `THIRD_PARTY_LICENSES.md`가 들어갑니다. 고지에는 정적으로 링크한 Mbed TLS의
  Apache License 2.0 전문도 들어 있습니다.
- 저희가 고친 TailRemote의 소스 파일은 TailRemote에서도 머리에 저작권 줄이 없습니다. 남기거나 잃을 줄이 없었습니다.
- 소스 파일에서 저작권이나 라이선스 고지를 지운 곳은 없습니다. 새로 쓴 `README.md`에도 라이선스, 만든 사람, 고지를 적었습니다.
- TailRemote 2.5.1까지의 커밋 705개가 작성자와 해시를 바꾸지 않은 채 이 저장소에 있습니다.

## 소스 안내

AGPL 3.0의 13조는 고친 버전을 네트워크로 쓰는 사람에게 소스를 제공하는 것에 관한 조항입니다.

- 소스는 https://github.com/bareum-cloud/remote 에 있습니다.
- 1.2.3부터 웹 로그인 화면, 접속 후 스트리밍 설정, Mac 앱의 「Bareum Remote 정보」에 한국어와 영어로 **소스 코드 · AGPL-3.0** 링크를 표시합니다. 웹 링크는 Referer를 보내지 않고 원격 접속과 별도로 열립니다.
- 수정본을 꾸릴 때는 `macos/Packaging/BareumSourceURL.txt`에 그 수정본의 소스를 받을 HTTPS 주소를 적으십시오. URL이 비었거나 올바르지 않으면 꾸리기가 실패합니다.

## 확인하지 못한 것

- cokactail이 고쳐 쓴 macism의 커밋이나 버전
- `shared/MiniQr.c`의 출처
- TailRemote 전체에 대해 만든 사람이 라이선스나 고지 파일에 적은 저작권 줄
- TailRemote가 밝힌 것 말고 다른 사람의 코드가 더 들어 있는지
