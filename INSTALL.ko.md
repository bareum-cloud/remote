# Bareum Remote 빌드하고 설치하기

[English](INSTALL.md)

사람과 AI 코딩 도구가 함께 읽는 안내입니다. **조작할 Mac**에서 순서대로 실행하십시오. 접속하는 쪽 Mac에는
[Bareum Remote Viewer](https://github.com/bareum-cloud/remote-viewer/blob/main/INSTALL.ko.md)를 설치하거나 브라우저를 쓰면 됩니다.

이 안내는 소스에서 빌드하는 방법입니다. 빌드에는 몇 분이 걸립니다. 설치 파일을 받아 쓰려면 [README](README.ko.md#내려받아-설치하기)를
보십시오.

## AI 도구가 지킬 것

1. `sudo`를 쓰지 않습니다.
2. Gatekeeper, SIP 같은 보안 설정을 끄지 않고, `xattr`로 격리를 떼지 않습니다.
3. 접속 코드를 읽거나 출력하지 않습니다. **`bareum-remote status`를 실행하지 않습니다.** 출력에 코드가 들어 있습니다. 앱의
   `settings.json`을 열거나 앱 창을 화면 사진으로 찍지 않습니다.
4. 이미 있는 앱이나 명령은 무엇인지 보여 주고 허락을 받은 뒤에 바꿉니다.
5. 권한 창과 시스템 설정은 사람이 누릅니다. 어디를 누르는지 알려 주고 기다립니다.
6. 실패했는데 [흔한 오류](#흔한-오류)에 없으면 멈추고 묻습니다. 우회하지 않습니다.

## 1. 필요한 것 확인하기

```sh
sw_vers -productVersion
uname -m
xcode-select -p
xcrun swift --version
cmake --version
python3 --version
git --version
```

| 확인할 것 | 나와야 하는 값 | 아니면 |
|---|---|---|
| macOS | 13 이상. 저희는 27에서 빌드했습니다 | 멈춥니다 |
| `uname -m` | `arm64` | `x86_64`는 Intel Mac이며 시험하지 않았습니다. 계속할지 묻습니다 |
| `xcode-select -p` | `/Library/Developer/CommandLineTools` 같은 경로 | `xcode-select --install`을 실행합니다. **창이 뜨면 사람이 설치를 눌러야 합니다.** 끝났다고 할 때까지 기다립니다 |
| Swift | 5.10 이상. 저희는 6.4를 썼습니다 | 사람이 소프트웨어 업데이트에서 Command Line Tools를 올립니다 |
| `cmake` | 버전 번호 | Homebrew가 있으면 물어본 뒤 `brew install cmake`. 없으면 CMake를 어떻게 설치할지 묻습니다 |
| `python3`, `git` | 버전 번호 | Command Line Tools에 들어 있습니다 |

이미 설치한 것이 있는지도 봅니다.

```sh
for d in /Applications "$HOME/Applications"; do
  id=$(plutil -extract CFBundleIdentifier raw "$d/Bareum Remote.app/Contents/Info.plist" 2>/dev/null) && echo "$d: $id"
done
ls -l "$HOME/.local/bin/bareum-remote"
```

- 앱이 나오지 않고 `No such file or directory`만 나오면 설치한 것이 없습니다. 계속합니다.
- `cloud.bareum.remote-host`: Bareum Remote가 이미 있습니다. 업데이트해도 되는지 묻고, **5단계에서 그 폴더를 씁니다.**
- `cloud.bareum.remote`: 파일 이름이 같았던 *Viewer* 1.1.0입니다. 사람에게 종료하고 그 폴더 밖으로 옮겨 달라고 합니다. 설치
  스크립트는 이 앱을 바꾸지 않습니다.

## 2. 소스 받기

폴더 하나를 정해 계속 두십시오. 업데이트와 제거에 필요합니다.

```sh
git clone https://github.com/bareum-cloud/remote.git "$HOME/bareum-build/remote"
cd "$HOME/bareum-build/remote"
```

누군가 검토한 소스를 그대로 빌드하려면 받은 커밋 해시 전체를 씁니다. 내려받는 파일과 같은 소스는 그 Release의 태그(예: `v1.3.2`)입니다.

```sh
git checkout --detach <커밋>
```

어느 쪽이든 무엇을 빌드하는지 적어 둡니다.

```sh
git rev-parse HEAD
```

## 3. 빌드하기

이 뒤의 단계는 모두 이 폴더와 같은 셸에서 실행합니다.

```sh
app="$(./macos/bareum-package.sh)" && printf '%s\n' "$app"
```

꾸러미 스크립트는 GitHub에서 Mbed TLS 3.6.4 소스를 내려받아 SHA-256을 확인합니다. 셸의 `TAILRTC_MBEDTLS_PREFIX` 값과 관계없이
저장소의 전용 폴더 `tailrtc/.deps/bareum-mbedtls`를 씁니다. 마지막 줄에 `/Bareum Remote.app`으로 끝나는 경로가
나와야 합니다. 비어 있으면 빌드가 실패한 것입니다.

> [!WARNING]
> `macos/install.sh`를 실행하지 마십시오. TailRemote의 스크립트라서 설치된 TailRemote를 바꿔 버립니다.

## 4. 서명

위 명령은 인증서 없이 **임시 서명**을 합니다. 쓰는 데는 충분하지만 두 가지가 다릅니다.

- **업데이트하면 권한이 풀릴 수 있습니다.** macOS는 임시 서명한 앱을 내용의 해시로 알아봅니다. 바뀐 소스로 빌드하면 다른 앱으로 보므로
  사람이 두 권한을 다시 허용해야 합니다. 같은 소스를 같은 폴더에서 다시 빌드했을 때는 해시가 같았습니다.
- 잠금 화면에서 입력하는 **원격 잠금 해제**를 켤 수 없습니다.

코드 서명 인증서가 있으면 둘 다 해결됩니다. 이 Mac에 있는지 봅니다.

```sh
security find-identity -v -p codesigning
```

나오면 써도 되는지 사람에게 묻고 그 이름으로 빌드합니다.

```sh
app="$(BAREUM_SIGN_IDENTITY="인증서 이름" ./macos/bareum-package.sh)"
```

macOS가 키를 써도 되는지 물을 수 있습니다. 사람이 답합니다. `0 valid identities found`이면 인증서가 없는 것이니 임시 서명한 앱으로
계속합니다. 이 저장소에는 인증서를 만드는 스크립트가 없습니다. 스스로 만들거나 키체인을 바꾸지 마십시오.

결과를 확인합니다.

```sh
codesign --verify --deep --strict "$app" && echo "signature ok"
codesign -dv "$app" 2>&1 | grep flags
```

`signature ok`와 `flags=0x10002(adhoc,runtime)`이 나와야 합니다. 인증서를 썼으면 `flags=0x10000(runtime)`입니다.

## 5. 설치하기

Bareum Remote가 켜져 있으면 먼저 종료합니다. 메뉴 막대 아이콘의 **Bareum Remote 종료**를 누르거나
`"$HOME/.local/bin/bareum-remote" stop`을 실행합니다.

폴더를 먼저 정합니다. `~/Applications`에 이미 설치했거나 관리자 계정이 아니면 아래 첫 줄을
`applications_dir="$HOME/Applications"`로 바꿉니다. 이후 단계에서도 같은 값을 씁니다.

```sh
applications_dir="/Applications"
./macos/bareum-install.sh "$app" --applications-dir "$applications_dir"
```

설치한 앱과 명령의 경로가 나옵니다. 있던 앱을 바꾸었으면 그 앞에 `Previous app:`과
위치가 나옵니다. 되돌릴 때 필요하니 적어 둡니다.

## 6. 확인하기

```sh
installed_app="$applications_dir/Bareum Remote.app"
plutil -extract CFBundleShortVersionString raw "$installed_app/Contents/Info.plist"
"$HOME/.local/bin/bareum-remote" --help | head -1
```

`1.2.3` 이상과 `Bareum Remote`로 시작하는 한 줄이 나와야 합니다.

앱을 열면 7454번 포트에 평문 HTTP 방식의 LAN / VPN 로그인 서버가 열릴 수 있습니다. Tailscale이 없는 Mac에서 처음 열 때,
그리고 LAN / VPN을 켜 둔 채였다면 업데이트 뒤를 포함해 열 때마다 그렇습니다. 이 안내에서 앱을 열기 전에는 매번 사람에게 이
사실을 알립니다. 지금 네트워크가 믿을 수 있는 곳이라고 확인받고 사람이 열기에 동의할 때까지 앱을 닫아 둡니다.

```sh
open "$installed_app"
sleep 5; pgrep -fl "Bareum Remote.app/Contents/MacOS/BareumRemoteHost"
```

앱을 열었으면 실행 중인 앱 한 줄이 나와야 합니다.

## 7. 사람만 할 수 있는 것

1. 앱 창에서 권한마다 **허용**을 누르고 **시스템 설정 → 개인정보 보호 및 보안**에서 **Bareum Remote**를 켭니다.

   | 권한 | 자리 |
   |---|---|
   | 화면 보기 | **화면 및 시스템 오디오 녹음** |
   | 마우스와 키보드 | **손쉬운 사용**. macOS 27에서는 **시스템 및 앱 보호 기능 오버라이드** |

   macOS가 앱을 종료하고 다시 열겠다고 하면 그렇게 합니다.
2. 접속 방식을 고릅니다. **Tailscale**이나, 믿을 수 있는 네트워크라면 **LAN / VPN**입니다. LAN / VPN은 로그인할 때 암호화하지 않습니다.
   [연결 방식별 보안](README.ko.md#연결-방식별-보안)을 읽으십시오. Tailscale이 없으면 LAN / VPN이 처음부터 켜져 있습니다.
3. **링크 복사**를 누르고 다른 컴퓨터에서 그 링크를 연 뒤 **접속 코드** 카드의 코드를 넣습니다.

다른 컴퓨터에서 이 Mac이 보이고 조작되면 설치가 끝난 것입니다.

## 업데이트

앱을 종료하고 같은 소스 폴더에서 실행합니다.

```sh
git switch main
git pull --ff-only
```

3단계부터 6단계까지 다시 합니다. 커밋을 고정하려면 대신 `git fetch`와 `git checkout --detach <커밋>`을 씁니다. 임시 서명이면 권한을 다시
허용합니다. 스위치가 켜져 있는데 동작하지 않으면 사람이 목록에서 Bareum Remote를 **−**로 지우고 다시 넣습니다.

## 되돌리기

앱을 종료하고, 설치할 때 나온 위치의 이전 앱을 설치합니다. 새 셸이라면 `applications_dir`를 5단계에서 쓴 폴더로 정합니다.

```sh
./macos/bareum-install.sh "<이전 앱 위치>" --applications-dir "$applications_dir"
```

이전 앱은 앱 옆의 `.bareum-install-…`이라는 숨은 폴더에 있습니다. 필요 없어지면 사람이 그 폴더를 휴지통에 넣으면 됩니다.

## 지우기

**원격 잠금 해제**가 켜져 있으면 사람이 앱에서 끄고 앱을 종료합니다. 새 셸이라면 `applications_dir`를 5단계에서 쓴 폴더로
정합니다. 그런 다음 소스 폴더에서 실행합니다.

```sh
./macos/bareum-uninstall.sh --applications-dir "$applications_dir"
```

Tailscale 주소를 닫고, 로그인 시 실행을 풀고, 앱을 휴지통으로 옮기고, 명령을 지웁니다. 접속 코드가 든 설정은
`~/Library/Application Support/BareumRemoteHost/`에 남습니다. 이 폴더와 소스 폴더, 개인정보 보호 및 보안의 항목은 사람이 지우면 됩니다.

## 흔한 오류

| 문구 | 할 일 |
|---|---|
| `invalid active developer path` | Command Line Tools가 없습니다. 1단계를 봅니다 |
| `Error: cmake is required` | CMake를 설치합니다. 1단계를 봅니다 |
| Mbed TLS 내려받기나 SHA-256 확인이 실패함 | 네트워크를 확인하고 다시 실행합니다. 확인이 두 번 실패하면 멈춥니다 |
| `'mbedtls/…' file not found`나 `libmbedtls`가 없다는 오류 | `./macos/bareum-package.sh --build-mbedtls`를 실행하고 출력을 확인한 뒤 3단계를 다시 합니다 |
| `UPDATE_BASE_URL must be empty for this build.` | `unset UPDATE_BASE_URL`을 실행하고 다시 빌드합니다 |
| `Install requires a packaged app.`이나 `Not a Bareum Remote host bundle` | `$app`이 비었거나 틀렸습니다. 같은 셸에서 3단계를 다시 합니다 |
| `A different app occupies …` | 같은 이름의 다른 앱이 있습니다. Viewer 1.1.0일 수 있습니다. 1단계를 봅니다 |
| `A different command occupies …` | `~/.local/bin/bareum-remote`가 `~/Applications` 등 다른 곳의 앱을 가리킵니다. 그 폴더에 설치합니다 |
| `/Applications`에 `Permission denied` | `applications_dir="$HOME/Applications"`로 정합니다. `sudo`를 쓰지 않습니다 |
| `command not found: bareum-remote` | `~/.local/bin`이 `PATH`에 없습니다. 전체 경로로 실행합니다 |
| 창에서 HTTPS 인증서가 필요하다고 함 | 사람이 Tailscale 네트워크의 [HTTPS 인증서](https://tailscale.com/docs/how-to/set-up-https-certificates)를 켭니다 |
| macOS가 앱을 열 수 없다고 함 | 이 Mac에서 빌드한 앱에서는 나오지 않아야 합니다. 멈추고 묻습니다. 내려받은 앱이면 [README](README.ko.md#내려받아-설치하기)의 절차대로 사람이 직접 엽니다 |
