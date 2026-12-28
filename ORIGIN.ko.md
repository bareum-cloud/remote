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
| 커밋 | [`f35f2523b973c085f096e1505306072e11428e99`](https://github.com/LewisOrton/tailremote/commit/f35f2523b973c085f096e1505306072e11428e99), 2026년 12월 22일 01:55(한국 시각) |
| 버전 | 2.4.0. `v2.4.0` 태그보다 두 커밋 뒤입니다 |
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

[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)는 TailRemote의 파일을 그대로 이어받은 것입니다. Mbed TLS, `shared/TailOpus.c`에 든 Opus의 표,
WebRTC 시험 코드를 다룹니다. `macos/Sources/RTCAudioDeviceSupport/LICENSE`, `shared/TailOpus.c`, `linux/protocols/`의 파일에는
각자의 고지도 그대로 있습니다.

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

전체 목록은 [CHANGELOG.bareum.md](CHANGELOG.bareum.md)에 있습니다.

### 파일

`INSTALL.md`를 더한 커밋을 기준으로, TailRemote `f35f252`와 견주어 72개를 만들고 58개를 고치고 1개를 지웠습니다.

**새로 만든 것**

- `macos/Sources/TailRemote/Bareum/`: 31개. 그중 하나가 `Vendor/InputSourceSwitcher.swift`입니다
- `macos/Tests/Bareum/`: 2개, `macos/Tests/HostHTTPServerTests/Bareum/`: 20개
- `macos/bareum-install.sh`, `macos/bareum-package.sh`, `macos/bareum-uninstall.sh`
- `scripts/bareum-installation.py`, `scripts/bareum-package.py`, `scripts/test-bareum-host.py`, `scripts/upstream-check.sh`
- `docs/bareum/`: 5개
- `CHANGELOG.bareum.md`, `INSTALL.md`, `INSTALL.ko.md`, `NOTICE.bareum.md`, `ORIGIN.md`, `ORIGIN.ko.md`, `README.ko.md`

**고친 것**

- `macos/Sources/TailRemote/`: 28개, `macos/Sources/VirtualDisplay/`: 2개, `macos/Tests/HostHTTPServerTests/`: 12개. 이 파일들에
  저희가 더한 줄은 모두 `// Bareum`으로 끝납니다
- `README.md`, `SECURITY.md`, 이슈 양식 3개, PR 양식: 이 앱에 맞게 새로 썼습니다
- `SKILL.md`, `docs/DEVELOPMENT.md`, `docs/i18n/`의 8개: 첫머리에 안내만 더했습니다

**지운 것**

- `.github/FUNDING.yml`. TailRemote 개발자를 후원하는 단추입니다

직접 확인하는 명령은 다음과 같습니다.

```sh
git diff --no-renames --name-status f35f2523b973c085f096e1505306072e11428e99 HEAD
```

### 그대로 둔 것

`git diff`로 TailRemote `f35f252`와 같다는 것을 확인했습니다.

- `windows/`, `linux/`, `web/`, `tailrtc/`, `shared/`, `tests/` 폴더
- `LICENSE`, `THIRD_PARTY_LICENSES.md`, `CHANGELOG.md`
- `.github/workflows/`, `docs/assets/`, `macos/Packaging/`, `macos/Package.swift`, `macos/build.sh`, `macos/install.sh`, `macos/release.sh`

`web/`은 이 저장소에서는 그대로지만 빌드한 앱에 들어가는 사본은 다릅니다. `scripts/bareum-package.py`가 제품 이름과 tailremote.com의
URL을 바꾸고, App Store 띠를 빼고, 번역을 넣습니다.

## 이름과 아이콘

TailRemote, CokacRemote, cokactail, macism은 각 소유자의 이름입니다. Bareum Remote는 이들과 **제휴 관계가 없으며 보증, 후원, 지원을 받지
않습니다.** 코드의 출처를 밝히려고 이름을 적었습니다.

| 파일 | 누구의 것 | 빌드한 앱에 들어가나 |
|---|---|---|
| `web/icon.svg` | TailRemote의 아이콘 | **그대로 들어갑니다.** 웹 화면의 브라우저 탭 아이콘, 화면 위쪽, 웹 앱 매니페스트에 쓰입니다 |
| `web/icon-180.png` | TailRemote의 아이콘 | 들어가지 않습니다. 앱이 자기 아이콘으로 이 그림을 만듭니다 |
| `macos/Packaging/TailRemote.icns` | TailRemote의 아이콘 | 들어가지 않습니다. 꾸리는 스크립트가 저희 아이콘으로 덮어쓰고 파일 이름만 남습니다 |
| `docs/assets/`, `windows/Packaging/TailRemote.ico` | TailRemote의 그림 | 들어가지 않습니다. 저장소에만 있습니다 |

Swift 모듈과 일부 내부 이름은 아직 `TailRemote`입니다.

## 저작권 표시, 라이선스, 작성자 기록

- `LICENSE`와 `THIRD_PARTY_LICENSES.md`는 TailRemote의 것과 한 글자도 다르지 않습니다.
- 저희가 고친 TailRemote의 소스 파일은 TailRemote에서도 머리에 저작권 줄이 없습니다. 남기거나 잃을 줄이 없었습니다.
- 소스 파일에서 저작권이나 라이선스 고지를 지운 곳은 없습니다. 새로 쓴 `README.md`에도 라이선스, 만든 사람, 고지를 적었습니다.
- TailRemote의 커밋 571개가 작성자와 해시를 바꾸지 않은 채 이 저장소에 있습니다.

## 소스 안내

AGPL 3.0의 13조는 고친 버전을 네트워크로 쓰는 사람에게 소스를 제공하는 것에 관한 조항입니다.

- 소스는 https://github.com/bareum-cloud/remote 에 있습니다.
- **1.2.2에는 앱이 보내는 웹 화면에도, 앱 창에도 이 URL로 가는 링크가 없습니다.** 앱 안에 든 `NOTICE.bareum.md`에만 적혀 있습니다.

## 확인하지 못한 것

- cokactail이 고쳐 쓴 macism의 커밋이나 버전
- `shared/MiniQr.c`의 출처
- TailRemote 전체에 대해 만든 사람이 라이선스나 고지 파일에 적은 저작권 줄
- TailRemote가 밝힌 것 말고 다른 사람의 코드가 더 들어 있는지
