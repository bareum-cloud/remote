# Bareum Remote

[![checks](https://github.com/bareum-cloud/remote/actions/workflows/ci-checks.yml/badge.svg)](https://github.com/bareum-cloud/remote/actions/workflows/ci-checks.yml)

[English](README.md)

Bareum Remote는 이 Mac의 화면을 다른 컴퓨터에서 보고 조작할 수 있게 하는 Mac 앱입니다. Tailscale이나 같은 네트워크로 접속합니다.

**[TailRemote](https://github.com/LewisOrton/tailremote)를 고친 비공식 수정본**이며 라이선스도 같습니다(AGPL-3.0).
**TailRemote와 그 개발자와는 관계가 없고, 보증이나 지원을 받지 않습니다.** 이 앱의 문제를 그쪽에 문의하지 말아 주십시오.

- **조작할 Mac**에 Bareum Remote를 설치합니다.
- 다른 Mac의 [Bareum Remote Viewer](https://github.com/bareum-cloud/remote-viewer)나 웹 브라우저로 접속합니다.

**[설치 파일 내려받기](https://github.com/bareum-cloud/remote/releases/latest)** · [설치 방법과 서명 안내](#내려받아-설치하기) · [직접 빌드](#빌드하고-설치하기)

## 만든 이유

원격으로 접속해 한글을 입력할 때도 Mac의 기본 한/영 전환 키인 Caps Lock을 그대로 쓰고 싶어서 TailRemote를 고쳐 만들었습니다. Mac에서 Caps Lock으로 입력 소스를 전환하도록 켜 두었다면, 원격에서 누른 Caps Lock도 한/영을 바꿉니다.

보안도 강화했습니다.

- Tailscale로 접속할 때도 기본으로 접속 코드를 묻습니다.
- 1분 안에 코드를 다섯 번 틀리면 다음 시도를 잠시 막습니다.
- 기기가 접속하면 Mac에 알림을 띄웁니다. 접속한 기기를 보고 한 기기씩 끊을 수 있습니다.
- 접속 코드를 새로 만들면 연결된 기기가 모두 끊기고 이전 코드는 쓸 수 없습니다.

## TailRemote와 다른 점

Bareum Remote 1.3.2는 TailRemote 2.5.1(커밋 [`28e6ea6`](https://github.com/LewisOrton/tailremote/commit/28e6ea6))을 바탕으로 Mac 앱과 웹 접속 화면을 고쳤습니다.

| | TailRemote 2.5.1 | Bareum Remote 1.3.2 |
|---|---|---|
| Tailscale 접속의 접속 코드 | 묻지 않음 | 기본으로 물음. 끌 수 있음 |
| 포트 | Tailscale 7443, LAN / VPN 7444 | Tailscale 7453, LAN / VPN 7454 |
| 터미널 명령 | `tailremote` | `bareum-remote`는 2.4.0의 명령과 출력 형식을 유지합니다. `--version`은 없습니다 |
| 로그인 시 실행 | 첫 실행 시 자동 등록 시도 | 창에서 직접 켭니다 |
| 원격에서 누른 Caps Lock | 일반 Caps Lock | Mac에서 Caps Lock 전환을 켜 둔 경우 입력 소스를 바꿈 |
| 업데이트 | TailRemote 업데이트 서버를 확인 | 확인하지 않음. 새 버전은 직접 내려받거나 빌드 |

더한 기능은 다음과 같습니다.

- 접속한 기기를 보고 한 기기씩 끊을 수 있습니다. 기기가 접속하면 Mac 알림이 옵니다.
- 창에 「Tailscale」, 「LAN / VPN」, 「다른 기기」 탭과 접속 코드 카드, 상태바가 있습니다.
- Tailscale 접속만 따로 끌 수 있습니다.
- 같은 접속 경로와 IP에서 1분 안에 코드를 다섯 번 틀리면 다음 시도부터 잠시 막고 웹 화면에 대기 안내를 표시합니다.
- 다른 기기를 Bareum Remote Viewer나 브라우저로 엽니다.

두 앱 모두 웹에서 코드 여섯 칸을 채우면 자동으로 제출합니다. 원격 조작 중 Mac에서 글자 입력 칸을 확인할 수 있으면 받는 앱이 접속한 기기에 암호 칸 여부와 확인 가능한 위치를 알립니다.

이름, 설정, 포트를 나누어 TailRemote와 함께 쓸 수 있습니다. 함께 켜 두면 TailRemote의 Tailscale 주소는 코드를 묻지 않으니 주의하십시오.

전체 목록은 [CHANGELOG.bareum.md](CHANGELOG.bareum.md)에 있습니다. [CHANGELOG.md](CHANGELOG.md)는 TailRemote의 변경 기록입니다.

## 요구 사항

**실행할 때**

- macOS 13 이상
- Apple Silicon Mac. Intel Mac에서는 빌드하거나 시험하지 않았습니다.
- Tailscale로 접속하려면 두 컴퓨터에 [Tailscale](https://tailscale.com/download)이 있고 같은 Tailscale 네트워크에 연결되어 있어야 합니다.
  그 네트워크의 [HTTPS 인증서](https://tailscale.com/docs/how-to/set-up-https-certificates)도 켜야 합니다.

**빌드할 때**

- Xcode 또는 Xcode Command Line Tools(Swift 5.10 이상). 저희는 macOS 27의 Swift 6.4로 빌드합니다.
- [CMake](https://cmake.org/). 예: `brew install cmake`
- 인터넷 연결. 첫 단계에서 Mbed TLS 소스를 내려받아 SHA-256을 확인합니다.

## 내려받아 설치하기

[Releases](https://github.com/bareum-cloud/remote/releases/latest)에서 `Bareum-Remote-<버전>-macos-arm64.dmg`를 받습니다. Apple Silicon Mac과
macOS 13 이상에서 씁니다.

> [!IMPORTANT]
> 저희는 아직 Apple 개발자로 등록하지 않았습니다. 앱은 임시 서명만 되어 있고 Apple의 공증을 받지 않았습니다. 그래서 처음 열 때
> 확인되지 않은 개발자 경고가 나옵니다. 이 경고를 직접 해제하고 쓸 분만 쓰십시오. 파일은 이 저장소에 공개된 태그의 코드를 GitHub Actions에서
> 그대로 빌드한 것입니다. 불안하면 [직접 빌드](INSTALL.ko.md)해서 쓰십시오.

1. 받은 파일이 Release의 `SHA256SUMS.txt`와 같은지 확인합니다. 1.3.2 파일의 예입니다.

   ```sh
   shasum -a 256 ~/Downloads/Bareum-Remote-1.3.2-macos-arm64.dmg
   ```
2. DMG를 열고 **Bareum Remote**를 **Applications**로 끌어다 놓습니다.
3. 앱을 한 번 엽니다. 경고가 나오면 **완료**를 누릅니다. **휴지통으로 이동**을 누르지 마십시오. 단추 이름은 macOS 버전에 따라 다를 수 있습니다.
4. **시스템 설정 → 개인정보 보호 및 보안**을 열고 아래로 내려 **그래도 열기**를 누릅니다. 이 단추는 앱을 열어 본 뒤 약 1시간 동안 보입니다. macOS가 로그인 암호를 물으면 입력합니다.
5. 경고가 다시 나오면 **열기**를 누릅니다. 그 뒤에는 평소처럼 열립니다.

Apple의 안내는 [알 수 없는 개발자의 Mac 앱 열기](https://support.apple.com/ko-kr/guide/mac-help/mh40616/mac)에 있습니다. Gatekeeper를 통째로 끄지 마십시오.

**업데이트.** 앱을 종료하고 새 DMG의 앱으로 바꿉니다. 임시 서명이라 macOS가 새 버전을 다른 앱으로 봅니다. 위 경고를 다시 해제하고 화면 기록과
손쉬운 사용 권한도 다시 허용해야 합니다. 스위치가 켜져 있는데 동작하지 않으면 목록에서 앱을 **−**로 지우고 다시 넣습니다. 잠금 화면에서 입력하는
「원격 잠금 해제」는 임시 서명한 앱에서 켤 수 없습니다.

**터미널 명령.** 내려받은 앱은 `bareum-remote` 명령을 연결하지 않습니다. 쓰려면 직접 연결합니다.

```sh
mkdir -p ~/.local/bin
ln -s "/Applications/Bareum Remote.app/Contents/MacOS/BareumRemoteHost" ~/.local/bin/bareum-remote
```

**제거.** 앱에서 「로그인 시 실행」을 끄고 앱을 종료한 뒤 휴지통에 넣습니다. 설정은 `~/Library/Application Support/BareumRemoteHost/`에 남습니다.

**Windows 시험판.** `Bareum-Remote-<버전>-windows-x64-experimental-setup.exe`는 TailRemote 2.5.1을 고친 **비공식 시험판**입니다. 안의
이름은 TailRemote이고, 설치된 TailRemote가 있으면 덮어씁니다. 받기 전에 [Windows 안내](docs/bareum/windows.md)를 읽으십시오.

## 빌드하고 설치하기

**AI 코딩 도구를 쓴다면** 조작할 Mac에서 아래 문장을 붙여 넣으십시오.

```text
https://github.com/bareum-cloud/remote/blob/main/INSTALL.ko.md 를 읽고 이 Mac에 Bareum Remote를 빌드해서 설치해 줘.
```

Bareum Remote는 조작할 Mac에, [Bareum Remote Viewer](https://github.com/bareum-cloud/remote-viewer)는 접속하는 쪽 Mac에 설치합니다.

**직접 한다면** [INSTALL.ko.md](INSTALL.ko.md)를 따르십시오. 확인 방법, 서명, 되돌리기, 흔한 오류가 있습니다. 줄이면 다음과 같습니다.

```sh
git clone https://github.com/bareum-cloud/remote.git bareum-remote
cd bareum-remote
./tailrtc/scripts/build_mbedtls_min.sh
app="$(./macos/bareum-package.sh)"
./macos/bareum-install.sh "$app" --applications-dir /Applications
open "/Applications/Bareum Remote.app"
```

`bareum-package.sh`는 앱을 빌드하고 만든 위치를 출력합니다. `bareum-install.sh`는 앱을 정한 폴더(적지 않으면 `~/Applications`)에 넣고
명령을 `~/.local/bin/bareum-remote`에 연결합니다. 명령을 찾지 못하면 `~/.local/bin`을 `PATH`에 넣으십시오.

> [!WARNING]
> `macos/install.sh`를 실행하지 마십시오. TailRemote의 스크립트라서 이 소스를 TailRemote라는 이름으로 빌드하고, `~/Applications`에 있는
> `TailRemote.app`과 `tailremote` 명령을 바꿔 버립니다. `macos/build.sh`와 `macos/release.sh`도 TailRemote의 것입니다.

**서명.** 인증서가 없으면 임시 서명을 합니다. 앱은 동작하지만 두 가지가 다릅니다. 잠금 화면에서 입력하는 「원격 잠금 해제」를 켤 수 없고,
업데이트하면 macOS가 다른 앱으로 보아 권한을 다시 허용해야 합니다. 가지고 있는 코드 서명 인증서를 쓰면 둘 다 해결됩니다.

```sh
app="$(BAREUM_SIGN_IDENTITY="인증서 이름" ./macos/bareum-package.sh)"
```

**업데이트.** 앱을 종료하고 `git pull`을 실행한 뒤 빌드와 설치를 다시 합니다. 이전 앱을 보관한 위치가 출력됩니다.

**제거.** 앱에서 「원격 잠금 해제」를 끄고 앱을 종료한 뒤 실행합니다.

```sh
./macos/bareum-uninstall.sh --applications-dir /Applications
```

Tailscale 주소를 닫고, 로그인 시 실행을 풀고, 앱을 휴지통으로 옮깁니다. 설정은 `~/Library/Application Support/BareumRemoteHost/`에 남습니다.

## 처음 켜고 접속하기

1. 앱을 엽니다. 두 가지 권한이 필요합니다. 둘 다 **시스템 설정 → 개인정보 보호 및 보안**에 있습니다.

   | 권한 | 필요한 이유 |
   |---|---|
   | **화면 기록**(화면 및 시스템 오디오 녹음) | 이 Mac의 화면을 보냅니다 |
   | **손쉬운 사용** | 마우스를 움직이고 키를 입력합니다. macOS 27에서는 화면 이름이 **시스템 및 앱 보호 기능 오버라이드**입니다 |

2. 「Tailscale」이나 「LAN / VPN」 탭에서 **링크 복사**를 누르거나 휴대폰으로 QR 코드를 스캔합니다.
3. 다른 컴퓨터의 Bareum Remote Viewer나 브라우저에서 그 주소를 엽니다.
4. **접속 코드** 카드에 있는 여섯 자리 코드를 넣습니다. 눈 모양 단추를 누르면 코드가 보입니다. 브라우저의 로그인은 최대 30일 동안
   유지되고, 코드를 새로 만들면 풀립니다.

창을 닫아도 앱은 메뉴 막대에 남아 있습니다. 「로그인 시 실행」을 켜지 않으면 로그인할 때 저절로 켜지지 않습니다.

### 주소

| 탭 | 주소 | 접속할 수 있는 기기 |
|---|---|---|
| Tailscale | `https://<Mac 이름>.<테일넷 이름>.ts.net:7453` | 같은 Tailscale 네트워크의 기기 |
| LAN / VPN | `http://192.0.2.10:7454` | 같은 네트워크나 VPN의 기기 |

LAN / VPN 포트는 그 탭에서 바꿀 수 있습니다. LAN / VPN 탭의 링크와 QR 코드에는 **접속 코드가 들어 있으니** 암호처럼 다루십시오.
Tailscale 링크에는 코드가 없습니다.

## 연결 방식별 보안

| | Tailscale(7453) | LAN / VPN(7454) |
|---|---|---|
| 로그인과 연결 신호 | 암호화(HTTPS) | **암호화하지 않음**(평문 HTTP) |
| 화면, 소리, 입력 | 암호화(WebRTC) | 암호화(WebRTC). 다만 평문 신호를 바꿀 수 있는 사람은 중간에 끼어들 수 있습니다 |
| 접속 코드 | 기본으로 물음 | 항상 물음 |

- **LAN / VPN은 믿을 수 있는 네트워크나 VPN 안에서만 쓰십시오.** 같은 네트워크의 다른 사람이 코드나 로그인 쿠키를 읽을 수 있습니다.
- **인터넷에 이 포트를 열지 마십시오.** 공유기의 포트 포워딩이나 Tailscale Funnel로 열면 안 됩니다.
- **「Tailscale 접속에 코드 요구」를 끄면 Tailscale 네트워크에서 이 Mac에 닿는 모든 기기가 이 Mac을 조작할 수 있습니다.**
- 앱을 처음 켤 때 Tailscale이 없으면 LAN / VPN이 켜진 채로 시작합니다. 쓰지 않으려면 그 탭에서 끄십시오.
- 로그인한 사람은 이 Mac 앞에 앉은 것과 같습니다. 클립보드를 읽고 파일을 옮길 수 있습니다.
- 코드가 새었을 수 있으면 「새로 만들기…」를 누르십시오. 모든 기기의 연결이 끊기고 이전 코드는 쓸 수 없습니다.

보안 문제는 [SECURITY.md](SECURITY.md)에 적은 대로 비공개로 알려 주십시오.

## 터미널 명령

| 명령 | 하는 일 |
|---|---|
| `bareum-remote` | 창을 엽니다 |
| `bareum-remote start` | 앱을 뒤에서 켜고 준비될 때까지 기다립니다 |
| `bareum-remote stop` | 앱을 종료합니다 |
| `bareum-remote status` | 상태, 주소, 화면, 연결, 다른 기기를 보여 줍니다 |
| `bareum-remote url` | Tailscale 주소를 출력합니다 |
| `bareum-remote direct on [--port N]` | LAN / VPN을 켭니다 |
| `bareum-remote direct off` | LAN / VPN을 끕니다 |
| `bareum-remote direct rotate-token` | 접속 코드를 새로 만듭니다 |
| `bareum-remote display add --width W --height H [--hidpi]` | 가상 화면을 만듭니다 |
| `bareum-remote display remove` | 가상 화면을 없앱니다 |
| `bareum-remote wake <기기\|MAC 주소>` | Wake-on-LAN 신호를 보냅니다 |
| `bareum-remote --help` | 도움말을 봅니다 |

> [!WARNING]
> `bareum-remote status`의 출력에는 **접속 코드가 들어 있습니다.** 게시하거나 남에게 보내지 마십시오.

## 지원 범위

- **지원하는 것:** `macos/`의 Mac 앱과 그 앱이 보내는 웹 화면입니다.
- **Windows 시험판**은 TailRemote 2.5.1의 이름과 설정, 포트, 서비스를 유지합니다. 회전 화면의 PIN 캡처를 고쳤고
  앱 업데이트는 껐습니다. 웹 화면의 번역 파일과 가상 디스플레이 드라이버 목록은 TailRemote 서버에서 받습니다. [시험과 원복 안내](docs/bareum/windows.md)를 확인하십시오.
- `linux/`는 원본 그대로이며 지원하지 않습니다. Linux에서는
  [TailRemote](https://github.com/LewisOrton/tailremote)를 쓰십시오.
- `SKILL.md`, `docs/DEVELOPMENT.md`, `docs/i18n/`은 TailRemote의 문서입니다. 첫머리에 안내 한 줄만 더하고 그대로 두었습니다. 이 앱이
  아니라 TailRemote를 설명하고 설치하는 글입니다.
- `docs/bareum/`은 저희의 개발과 시험 기록입니다.

## 한계

- 저희가 운영하는 중계 서버가 없습니다. 같은 네트워크 밖에서는 Tailscale이나 다른 VPN이 필요합니다.
- Mac과 앱이 켜져 있어야 접속할 수 있습니다.
- 잠금 화면을 원격으로 풀려면 인증서로 서명한 앱이어야 합니다.
- 저희가 더한 문구는 한국어와 영어만 있습니다. 다른 언어에서는 영어가 섞여 보입니다.
- 앱이 비정상으로 끝나거나 강제 종료되면 다시 켤 때까지 Tailscale 주소가 등록된 채 남을 수 있습니다. 다시 켜지 않으려면
  `bareum-remote unpublish`를 실행하십시오.

## TailRemote와 라이선스

- [TailRemote](https://github.com/LewisOrton/tailremote)는 Lewis Orton이 만들었습니다. 그 커밋 이력을 이 저장소에 그대로 두었습니다.
- 바름클라우드(Bareum Cloud)가 2026년 12월 24일부터 고치고 있습니다.
- 라이선스는 TailRemote와 같은 [GNU Affero General Public License v3.0](LICENSE)이며 보증은 없습니다.
- 가져온 곳과 정확한 커밋, 고친 파일, 그대로 둔 폴더는 [ORIGIN.ko.md](ORIGIN.ko.md)에 적었습니다.
- 고지는 [NOTICE.bareum.md](NOTICE.bareum.md)와 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)에 있습니다.

이 앱을 고쳐 다른 사람이 네트워크로 쓰게 하면, 라이선스 13조에 따라 그 사람에게 고친 소스를 제공해야 합니다.

TailRemote와 Tailscale은 각 소유자의 이름입니다. 이 앱의 출처와 함께 쓸 수 있는 것을 설명하려고만 적었습니다. macOS와 Mac은 Apple Inc.의
상표입니다.

## 관련 저장소

- [Bareum Remote Viewer](https://github.com/bareum-cloud/remote-viewer): 이 앱에 접속하는 Mac 앱입니다. `⌘Tab`과 `⌘Space`를 포함해
  모든 키를 보냅니다.
