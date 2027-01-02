# Windows 시험판

[English](#in-english)

TailRemote 2.5.1의 Windows 보안 화면(잠금, 로그인, 관리자 허용 화면) 캡처를 고친 **비공식 시험판**입니다. TailRemote와 그 개발자와는 관계가
없습니다. 이 시험판의 문제는 TailRemote가 아니라 [이 저장소](https://github.com/bareum-cloud/remote/issues)에 알려 주십시오.

## 받기 전에

- 프로그램 안의 이름, 아이콘, 서비스, 포트(7443, 7444), 설정은 TailRemote 2.5.1의 것 그대로입니다. **설치된 TailRemote가 있으면 덮어씁니다.**
  돌아가려면 TailRemote의 원본 설치 파일이 필요합니다.
- **Tailscale로 접속하면 접속 코드를 묻지 않습니다.** 같은 Tailscale 네트워크의 기기가 이 PC를 조작할 수 있습니다. 접속 코드를 묻는 것은
  LAN / VPN뿐이며, 그 로그인은 암호화되지 않습니다. Mac 앱에서 바꾼 접속 정책은 들어 있지 않습니다.
- 코드 서명이 없습니다. SmartScreen이 「Windows의 PC 보호」를 표시하면 **추가 정보 → 실행**을 골라야 설치됩니다. 회사 정책이나
  스마트 앱 컨트롤이 막으면 이 파일은 쓸 수 없습니다. 보안 기능을 끄지 마십시오.
- GitHub Actions에서 x64 빌드와 자동 시험을 거칩니다. 저희가 실제 PC에서 확인한 기록은 아직 없습니다.

내려받을 파일은 [Releases](https://github.com/bareum-cloud/remote/releases/latest)에 있습니다. PowerShell에서 받은 파일이 있는 폴더로 이동해 해당 명령의 결과를 `SHA256SUMS.txt`와 비교합니다.

```powershell
Get-FileHash .\Bareum-Remote-1.3.2-windows-x64-experimental-setup.exe -Algorithm SHA256
Get-FileHash .\Bareum-Remote-1.3.2-windows-x64-experimental.zip -Algorithm SHA256
```

## 밖으로 연결하는 곳

바름클라우드는 이 앱의 사용 정보를 받지 않습니다. 앱 자동 확인과 수동 업데이트, 설치 도우미는 껐습니다. 웹 화면의 번역 파일과 가상 디스플레이
드라이버 목록은 TailRemote의 서버(`dl.tailremote.com`, `updates.tailremote.com`)에서 받으므로 그 서버에 접속 기록이 남을 수 있습니다.
드라이버는 기존 목록과 허용 주소, 고정 해시를 사용합니다.

## 멈춤과 복구

복제 그림과 화면의 크기가 다르면 캡처 객체가 교체되면서 첫 그림을 기다리던 시간도 사라졌습니다.
복제 접근을 잃은 뒤 같은 객체에서 시간 초과만 되풀이하는 경로도 있습니다.
270도 화면은 복제를 시도하기 전에 GDI로 넘어갑니다. 이때 진단의 `frame`은 GDI가 확인한 화면 크기입니다.
복제 그림 크기와 당시 멈춘 원인은 이 기록만으로 확인할 수 없습니다. 회전 0도와 비교하면 원인 후보를 좁힐 수 있습니다.

- 출력이 90도, 180도, 270도 회전했으면 복제를 시도하지 않습니다. 보안 화면에서는 해당 화면에 연결된 스레드가 GDI를 엽니다.
- 영상 작업은 보안 화면에 들어가거나 복제를 잃은 뒤 2초 동안 유효한 그림을 확보하지 못하면 GDI로 다시 엽니다.
  확보한 그림을 인코더가 처음 받아들이면 기한을 지웁니다. 보관한 그림을 재전송할 때 처음 성공해도 기한을 지웁니다.
  복제의 첫 전체 그림은 표시 시각이 0이어도 유효합니다. 커서만 바뀐 결과는 새 그림으로 세지 않습니다. 창 캡처에는 이 기한을 적용하지 않습니다.
  HDR 출력 중 보안 GDI로 전환하면 기존 캡처와 인코더를 닫고 SDR 표면과 변환 셰이더, 인코더를 다시 만듭니다.
- 보안 GDI는 HDR 변경에도 유지하며 복사 전 화면 범위를 확인합니다. 화면을 잃거나 범위가 달라지면 다시 엽니다.
  GDI에서도 2초간 그림을 얻지 못하면 오류를 표시하고 기존 150ms 대기와 연속 오류 한도를 적용합니다.
- 입력 화면이 `Default`로 확인되면 기한과 GDI 선택을 지우고 원래의 브리지, WGC 순서로 돌아갑니다.

## 시험과 진단

Mac에서 Windows 헤더 없이 캡처 정책과 작업 루프의 결정을 시험할 수 있습니다. 저장소 루트에서 실행합니다.

```zsh
test_dir="$(mktemp -d -t bareum-capture)" &&
TMPDIR="${test_dir}" clang++ -std=c++20 windows/tests/test_bareum_capture.cpp -o "${test_dir}/capture" &&
"${test_dir}/capture"
```

GitHub Actions의 Bareum Windows 워크플로는 수동으로 실행하거나 릴리스를 만들 때 실행됩니다. 선택한 커밋에서 x64 빌드, CTest, HTTP 계약과 설치 꾸러미를 검사합니다.
서명 없는 설치 파일과 ZIP을 담은 산출물 이름에 커밋이 들어가며 7일간 보관합니다. 파일 버전은 2.5.1의 네 번째 숫자가 1이고 제품 버전은
`2.5.1-bareum.<커밋 앞 12자리>`입니다. Git 이력이 없는 소스 꾸러미의 제품 버전은 `2.5.1-bareum.source`입니다.
상태 표시의 버전은 2.5.1입니다.

서비스를 실행하고 한 번 접속하면 `%ProgramData%\TailRemoteCaptureDiagnostics` 폴더를 SYSTEM과 관리자 전용으로 만듭니다.
진단이 필요할 때 관리자 권한으로 그 폴더에 `capture-diag.on`이라는 빈 파일을 둡니다. 같은 폴더에 `capture-diag.log`와
`capture-diag.1.log`를 각각 최대 256 KiB까지 씁니다. 표시 파일을 치우면 기록을 멈춥니다.
이미 있는 폴더의 소유자나 접근 권한이 다르면 기록을 건너뜁니다. Windows 기본 설정에서는 보통 사용자도 `%ProgramData%` 아래
같은 이름의 폴더를 먼저 만들 수 있으므로, 폴더를 미리 준비하려면 보통 사용자에게 기기를 내주기 전에 서비스로 한 번 접속합니다.
서비스 없이 보통 사용자 권한으로 실행하면 기록을 건너뜁니다.
화면 종류와 회전 각도, 화면과 그림 크기, 복제 및 획득 HRESULT, 캡처 방식의 변화와 초당 결과 합계를 한국 시각으로 기록합니다.
`raw`는 원래 결과이고 `action`은 정책을 적용한 결과입니다. 기존 합계는 원래 결과를, `action`으로 시작하는 합계는 정책 적용 결과를 셉니다.
획득 HRESULT는 기록 시점의 값이며 이 값만 달라지면 변화 기록을 추가하지 않습니다.
화면 내용, 누른 키, 접속 코드는 기록하지 않습니다. 재생성, 접근 소실, HDR 변경과 인코더 오류를 구분해 봅니다.

## 기기 앞에서 확인할 절차

1. 원본 2.5.1 설치 파일을 미리 확보하고 `SHA256SUMS.txt`와 대조합니다. 설정 파일은 내용을 출력하지 않고 안전하게 복사합니다.
   서비스 관리자에서 TailRemote의 등록 여부, 실행 상태, 시작 유형과 지연 시작, 실행 파일 경로를 기록합니다. 자동 실행과 기존 접속 경로도 확인합니다.
2. 시험판을 덮어 설치합니다. 조용한 설치에서는 기존 서비스가 있으면 `--remote-unlock`, 없으면 `--no-remote-unlock`을 지정합니다.
   설치 뒤 제품 버전과 서비스 상태를 확인하고 시작 유형과 실행 상태를 원래대로 맞춥니다.
3. 기존 접속에서 잠그고 PIN 화면이 표시되며 영상이 계속 갱신되는지 봅니다. 잠금 해제 뒤 보통 화면을 확인합니다.
   잠긴 상태에서 새 접속, 회전과 해상도 변경, 관리자 허용 화면, 재시동 뒤 로그인 전 접속도 확인합니다.
   서비스가 없는 경우와 등록만 된 경우도 설치 전후 상태를 대조합니다.
4. 설치나 접속 복구에 실패하면 적용을 중단합니다. 전체 제거 없이 검증한 원본을 덮어 설치합니다.
   같은 서비스 선택을 지정하고 원래 시작 유형과 실행 상태를 복원합니다. 설정과 기존 접속 경로를 다시 확인합니다.

## In English

This is an **unofficial, experimental build** of TailRemote 2.5.1 that changes how the Windows secure desktop (lock, sign-in and
administrator prompts) is captured. It is not affiliated with TailRemote or its developer. Report problems
[here](https://github.com/bareum-cloud/remote/issues), not to TailRemote.

- The name, icon, service, ports (7443 and 7444) and settings inside are those of TailRemote 2.5.1. **It replaces an installed TailRemote.**
  To go back you need TailRemote's own installer.
- **It does not ask for an access code over Tailscale.** Devices in the same Tailscale network can control this PC. Only LAN / VPN asks
  for a code, and that sign-in is not encrypted. The access policy of our Mac app is not included.
- It has no code signature. When SmartScreen shows "Windows protected your PC", you have to choose **More info → Run anyway**. If your
  organization's policy or Smart App Control blocks it, you cannot use this file. Do not turn security features off.
- GitHub Actions builds it for x64 and runs the automated tests. We have no record yet of a check on a real PC.
- Bareum Cloud receives no usage data from it. App update checks and the update helper are off. Translations of the web page and the
  virtual display driver list come from TailRemote's servers (`dl.tailremote.com`, `updates.tailremote.com`), which may log those requests.
- To remove it, use **Settings → Apps → Installed apps → TailRemote (unofficial Bareum build)**.
