# Remote Controller

iPhone에서 맥 화면을 보고 조작하는 앱입니다. 두 앱으로 이루어져 있습니다.

- **Remote Controller** (iPhone): 맥 화면을 표시하고 터치와 키보드 입력을 보냅니다.
- **Remote Controller Host** (맥, 메뉴 막대): 화면을 보내고 입력을 적용합니다.

## 처음 설정하기

### 1. 맥 앱

1. 이 저장소를 받고 `Scripts/install-mac-app.sh`를 실행합니다. 최신 릴리즈를 내려받아 `/Applications`에 설치하고 엽니다. Xcode는 필요하지 않습니다.
2. 창에 표시되는 두 권한을 허용합니다. 화면 녹음 권한을 허용한 뒤에는 앱을 다시 엽니다.
3. 맥을 다시 시작해도 접속하려면 **로그인할 때 자동으로 열기**를 켭니다.

### 2. iPhone 앱

1. Xcode의 **Settings → Accounts**에서 Apple ID로 로그인합니다.
2. iPhone을 케이블로 연결하고 잠금을 푼 뒤 **신뢰**를 누릅니다.
3. iPhone의 **설정 → 개인정보 보호 및 보안 → 개발자 모드**를 켭니다. iPhone이 다시 시작됩니다.
4. `Scripts/install-iphone-app.sh`를 실행합니다.
5. 앱이 열리지 않으면 iPhone의 **설정 → 일반 → VPN 및 기기 관리**에서 본인 Apple ID를 신뢰합니다.

무료 Apple ID로 설치한 앱은 7일 뒤 만료되므로 다시 설치해야 합니다.

### 3. 연결

1. iPhone과 맥에서 같은 계정으로 Tailscale을 켭니다.
2. iPhone 앱에서 **맥 추가**를 누르고 맥 앱의 QR 코드를 스캔합니다.
3. 맥의 방화벽이 켜져 있으면 처음 접속할 때 들어오는 연결을 허용할지 묻는 창이 맥에 나타납니다. **허용**을 눌러야 연결됩니다.

맥이 여러 대이면 맥마다 맥 앱을 설치하고 QR 코드를 하나씩 스캔합니다. 등록한 맥은 iPhone 앱의 첫 화면에 함께 표시됩니다.

Tailscale 없이 같은 Wi-Fi에서만 쓰려면 맥 앱에서 **같은 네트워크(LAN)에서도 접속 허용**을 켭니다.

## 업데이트

맥 앱은 6시간마다 [GitHub 릴리즈](https://github.com/hihiboss/remote-controller/releases)를 확인합니다. 새 버전이 있으면 iPhone이 연결되어 있지 않을 때 설치하고 다시 열립니다. 권한과 페어링은 그대로 남습니다. 새 버전이 열리지 않으면 이전 버전으로 되돌아갑니다. 맥 앱 창에서 **자동으로 업데이트**를 끄면 직접 확인하고 설치할 수 있습니다.

iPhone 앱은 스스로 업데이트할 수 없습니다. iOS는 App Store 밖에서 설치한 앱이 자신을 교체하는 것을 허용하지 않습니다. 새 버전이 나오면 첫 화면에 안내가 표시됩니다. Xcode가 있는 맥에서 `git pull`로 최신 코드를 받고 `Scripts/install-iphone-app.sh`를 다시 실행합니다. 등록한 맥은 그대로 남습니다.

버전의 첫 숫자가 같은 앱끼리 연결됩니다. 예를 들어 iPhone 앱 2.0.0은 맥 앱 2.3.1에 접속할 수 있습니다. 첫 숫자가 바뀌는 버전은 iPhone 앱도 함께 바꿔야 하므로 맥에 자동으로 설치되지 않습니다. iPhone 앱을 업데이트할 수 있을 때 맥 앱 창에서 **설치**를 누릅니다.

## 연결되지 않을 때

- **맥이 접속을 받지 않습니다**: 맥은 켜져 있지만 맥 앱이 꺼져 있거나 공유가 꺼져 있습니다. 맥에서 Remote Controller Host를 열고 공유를 켭니다. iPhone은 자동으로 다시 연결합니다.
- **연결하는 중**에서 멈춤: 맥이 꺼져 있거나 잠자는 중이거나, 두 기기 중 한쪽의 Tailscale이 꺼져 있습니다.
  맥의 방화벽이 켜져 있다면 **시스템 설정 → 네트워크 → 방화벽 → 옵션**에서 Remote Controller Host가 허용되어 있는지도 확인합니다.
- **맥에 화면 녹음 권한이 필요합니다**: 맥 앱을 새로 설치한 뒤에 나타납니다. 시스템 설정의 권한 목록에 앱이 이미 켜져 있다면 **−** 버튼으로 지우고 다시 허용합니다.

## 조작 방법

도구 막대의 **⋯ → 조작 방식**에서 두 방식 중 하나를 고릅니다.

| iPhone 동작 | 트랙패드 | 직접 터치 |
|---|---|---|
| 한 손가락으로 밀기 | 포인터 이동 | 스크롤 |
| 한 번 탭 / 두 번 탭 | 클릭 / 더블 클릭 | 그 자리를 클릭 / 더블 클릭 |
| 두 손가락으로 탭 | 오른쪽 클릭 | 그 자리를 오른쪽 클릭 |
| 길게 누른 채 밀기 | 드래그 | 드래그 |
| 두 손가락으로 밀기 | 스크롤 | 확대한 화면 이동 |
| 두 손가락 벌리기 | 확대 (화면이 포인터를 따라감) | 확대 |

⌘ ⇧ ⌥ ⌃는 한 번 누르면 다음 키나 클릭에 적용됩니다. 한글 자판에서도 ⌘ㅊ은 ⌘C로 동작합니다.

### ⋯ 메뉴

- **문장 작성**: 받아쓰기와 자동 수정을 쓸 수 있는 입력창입니다. 맥에는 붙여넣기로 전달되므로 줄바꿈이 Return으로 처리되지 않습니다. 맥 클립보드의 내용은 보낸 문장으로 바뀝니다.
- **맥에서 복사해 오기**: 맥에서 선택한 텍스트를 iPhone 클립보드로 가져옵니다. 선택한 내용이 없으면 맥 클립보드에 있던 텍스트를 가져옵니다.
- **iPhone에서 붙여넣기**: iPhone 클립보드의 텍스트를 맥에 붙여 넣습니다.
- **단축 동작**: Spotlight, Mission Control, 이전 앱으로 전환, 맥 화면 잠그기
- **맥 소리 듣기**: 맥의 소리를 iPhone에서도 재생합니다. 맥에서 나는 소리는 그대로입니다. 접속할 때마다 꺼진 상태로 시작합니다.

맥까지 신호가 다녀오는 데 200ms 넘게 걸리면 화면 위쪽에 느린 정도가 표시됩니다.

## 보안

- 통신은 TLS 1.2(ECDHE-PSK, ChaCha20-Poly1305)로 암호화합니다. QR 코드에 든 256비트 키가 없으면 연결되지 않습니다.
- 맥 앱은 기본적으로 Tailscale 인터페이스의 47800 포트에서만 접속을 받습니다.
- 키는 맥에서 `~/Library/Application Support/Remote Controller Host/pairing-key`(본인만 읽기 가능)에, iPhone에서는 키체인에 저장됩니다.
- iPhone을 잃어버리면 맥 앱에서 **페어링 초기화**를 누르세요. 기존 iPhone의 접속이 모두 차단됩니다.
- iPhone 앱은 접속할 때, 그리고 60초 넘게 다른 앱에 있다가 돌아올 때 Face ID를 확인합니다. 첫 화면에서 끌 수 있으며, 끌 때도 인증이 필요합니다.
- 클립보드는 자동으로 동기화하지 않습니다. 맥이 잠겨 있거나 암호 관리자가 비밀로 표시한 내용은 iPhone으로 보내지 않습니다.

## 알아둘 점

- 주 디스플레이 하나만 표시합니다. 클립보드는 텍스트만 1MB까지 옮길 수 있고, 파일은 전송하지 않습니다.
- iPhone은 한 번에 한 대만 연결됩니다. 다른 iPhone이 연결하면 이전 iPhone에는 안내가 표시되고 연결이 끝납니다.
- 공유가 켜져 있으면 맥이 자동으로 잠자지 않습니다. 직접 잠자기를 선택하거나 전원을 끄면 접속할 수 없습니다. 노트북은 덮개를 닫아도 보통 잠자기에 들어갑니다.
- 노트북을 배터리로 쓸 때도 공유가 켜져 있으면 자동으로 잠자지 않습니다. 배터리를 아끼려면 접속하지 않을 때 공유를 끕니다.
- 맥을 다시 시작하면 로그인한 뒤에야 맥 앱이 열립니다. 그 전에는 접속할 수 없습니다.

## 개발

`project.yml`을 바꾸거나 파일을 추가한 뒤에는 `xcodegen generate`를 실행합니다.

소스에서 빌드한 맥 앱은 릴리즈와 서명이 다릅니다. 자동으로 업데이트되지 않고, 빌드할 때마다 권한을 새로 허용해야 합니다.

| 폴더 | 내용 |
|---|---|
| `PhoneApp` | iPhone 앱 |
| `HostApp` | 맥 앱 |
| `Packages/RemoteKit` | 두 앱이 함께 쓰는 통신, 암호화, 영상 코드 |

### 테스트

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# 공용 코드
swift test --package-path "Packages/RemoteKit"

# 맥 입력과 클립보드 (이벤트를 시스템에 보내지 않고, 실제 클립보드를 건드리지 않음)
xcodebuild test -project RemoteController.xcodeproj -scheme RemoteControllerHost -destination "platform=macOS"

# iPhone 조작 (가짜 맥 사용, 시뮬레이터에 영어와 한국어 키보드 필요)
xcodebuild test -project RemoteController.xcodeproj -scheme RemoteController \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" -only-testing:RemoteControllerUITests/InputTests

# 맥 앱의 자동 업데이트 (시험용 앱을 잠깐 설치하고 지움)
Scripts/test-update.sh

# 실행 중인 맥 앱에 실제로 연결 (포인터가 움직임)
Scripts/run-connection-test.sh
```

### 릴리즈

1. `project.yml`의 `MARKETING_VERSION`을 올립니다. 첫 숫자는 `RemoteProtocol.version`과 같아야 합니다. 이전 iPhone 앱이 접속할 수 없게 통신 방식을 바꿀 때 둘을 함께 올립니다.
2. `xcodegen generate`를 실행하고 커밋해 `main`에 push합니다.
3. `Scripts/release.sh`를 실행합니다. 맥 앱을 빌드하고 서명해 GitHub 릴리즈로 게시합니다.

설치된 앱은 서명 키로 서명한 업데이트만 받습니다. 키는 `Scripts/create-release-key.sh`로 만들었고, 릴리즈를 게시하는 맥의 로그인 키체인에 **Remote Controller release key**라는 이름으로 있습니다. 키를 가진 사람은 설치된 모든 맥에서 실행될 앱을 만들 수 있으므로 GitHub에 올리지 않습니다. 키를 잃어버리면 새 키로 서명한 앱을 맥마다 한 번 직접 설치하고 권한을 다시 허용해야 합니다.
