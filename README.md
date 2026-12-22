# StickerBridge

텔레그램 스티커 팩을 iPhone, iPad, Mac에 저장해 두고 어느 채팅 앱에나 붙여넣는 앱입니다.
움직이는 스티커는 기기에서 GIF로 변환하고, 받은 팩은 인터넷 없이도 쓸 수 있습니다.

## iPhone과 iPad에서 쓰기

**팩 추가.** 갤러리에서 카드의 **받기**를 누르거나, **내 스티커 → +**에 텔레그램 팩 링크를 붙여넣습니다.
링크는 `https://t.me/addstickers/<팩이름>` 형식이고, 여러 개를 한 번에 붙여넣어도 됩니다.
텔레그램에서 스티커 팩을 열고 **공유 → 링크 복사**를 누르면 링크를 얻을 수 있습니다.
일부 스티커를 받지 못했다면 팩 화면의 **다시 받기**로 나머지만 받습니다.

**복사.** 팩을 열고 스티커를 누르면 바로 복사됩니다. 채팅 입력칸을 길게 눌러 붙여넣으세요.
길게 누르면 공유하거나, 움직이는 스티커를 PNG로 복사할 수 있습니다.

**키보드.** 앱을 오가지 않고 채팅 중에 스티커를 꺼내려면 키보드를 켭니다.

1. 설정 앱의 **일반 → 키보드 → 키보드 → 새로운 키보드 추가**에서 StickerBridge를 선택합니다.
2. 설정 앱의 **앱 → StickerBridge → 키보드**에서 **전체 접근 허용**을 켭니다. iOS는 이 권한이 있어야 키보드의 복사를 허용합니다.
3. 채팅에서 지구본을 길게 눌러 StickerBridge를 고르고, 스티커를 눌러 복사한 뒤 붙여넣습니다.

키보드는 입력한 내용과 기존 클립보드를 읽지 않고 네트워크도 쓰지 않습니다.
좌우로 밀면 팩이 바뀌고, 위쪽 팩 아이콘을 길게 잡아 끌면 키보드 안의 팩 순서가 바뀝니다.

**용량 최적화.** 설정이나 팩 메뉴에서 누르면 스티커를 최대 256px, 초당 15프레임으로 줄여 바로 적용합니다.
되돌릴 때는 텔레그램에서 원본을 다시 받으므로, 텔레그램에서 사라진 팩은 되돌릴 수 없습니다.

**팩 관리.** 내 스티커에서 아래로 당기면 업데이트를 확인합니다. **편집**으로 여러 팩을 골라 공유, 업데이트, 최적화, 삭제할 수 있습니다.
링크 목록 파일(`.stickerlinks`)을 열면 다른 기기의 팩 목록을 그대로 추가할 수 있습니다.

붙여넣은 GIF의 움직임과 투명도는 받는 앱에 따라 달라집니다.

## Mac에서 쓰기

StickerBridge는 메뉴 막대에서 대기하며 Dock에는 나타나지 않습니다.

1. **⌥⇧S**를 누르거나 메뉴 막대 아이콘에서 **스티커 팝업**을 고릅니다.
2. 스티커를 클릭하면 복사되고 팝업이 닫힙니다.
3. 채팅창에서 **⌘V**로 붙여넣습니다.

팩을 추가하고 관리하는 창은 메뉴 막대 아이콘의 **설정**이나 Finder에서 앱을 다시 열어 띄웁니다. 창의 사용법은 iPad와 같습니다.
단축키, 로그인 시 실행, 메뉴 막대 아이콘은 앱의 설정에서 바꿉니다. 키보드 확장과 전체 접근은 Mac에 필요하지 않습니다.

## 구성

| 위치 | 역할 |
| --- | --- |
| `TelegramSticker/` | 앱(SwiftUI). 받기, 변환, 설치, 최적화 |
| `StickerKeyboard/` | 키보드 확장(UIKit). 설치된 스티커 표시와 복사 |
| `MacDesktop/` | Mac의 메뉴 막대, 단축키, 팝업(AppKit) |
| `Shared/` | 앱과 키보드가 함께 쓰는 모델, 저장소 읽기, 이미지, 복사 |
| `Packages/StickerVP9/` | WebM 디코더. 앱만 사용 |
| `backend/worker/` | 텔레그램 API를 중계하는 Cloudflare Worker |

더 자세한 내용은 [파일 구조](File-structure.md), [작업 지침](AGENTS.md), [백엔드](backend/worker/README.md), [외부 라이브러리 고지](TelegramSticker/Resources/ThirdPartyNotices.txt)에 있습니다.
저장소에 든 샘플 PNG는 직접 만든 것이며 CC0-1.0입니다.

## 빌드

iOS, iPadOS, macOS 27 이상과 해당 SDK가 든 Xcode가 필요합니다. `TelegramSticker.xcodeproj`의 `TelegramSticker` 스킴을 실행합니다.
실제 기기에는 앱과 키보드가 같은 App Group으로 서명되어야 합니다.

```sh
# 연결된 iPhone에 Release로 설치하고 실행. 기존 팩은 그대로 남습니다.
bash Scripts/InstallDevice.sh

# 이 Mac에서 쓸 앱
bash Scripts/BuildMacPortable.sh --development
```

Debug 빌드는 변환과 키보드가 느리므로 매일 쓰는 기기에는 Release를 설치합니다.

## 다른 Mac에 배포

유료 Apple Developer Program 팀과 **Developer ID Application** 인증서가 필요합니다.

1. Xcode에서 **Any Mac (Mac Catalyst)**을 고르고 **Product → Archive**를 실행합니다.
2. Organizer에서 **Distribute App → Developer ID → Upload**로 공증을 요청합니다.
3. 공증이 끝나면 **Export Notarized App**으로 내보내 ZIP으로 전달합니다.

`bash Scripts/BuildMacPortable.sh`는 Developer ID로 서명한 앱과 ZIP을 만들지만 공증은 하지 않습니다.
`--development`로 만든 앱은 프로비저닝에 등록된 Mac에서만 실행됩니다.
앱을 다시 서명하거나 프로비저닝을 지우면 설치한 팩이 든 App Group을 읽지 못합니다.

## iCloud 동기화 켜기

같은 Apple 계정의 기기끼리 팩 목록, 순서, 팩 삭제를 맞추는 코드가 들어 있지만 유료 팀의 서명이 필요합니다.
일반 빌드에서는 꺼져 있고 설정 화면에도 나타나지 않습니다. 스티커 파일은 기기마다 따로 받습니다.

1. 팀에 앱과 키보드의 Bundle ID와 App Group을 등록하고, 앱 ID에 iCloud(CloudKit)와 Push Notifications를 켭니다.
2. 앱에 `iCloud.com.sihyeon.TelegramSticker` 컨테이너를 연결합니다. 키보드에는 연결하지 않습니다.
3. 아래처럼 빌드해 각 기기에 설치하고, 앱의 **설정 → iCloud**에서 동기화를 켭니다. iPhone은 destination만 바꿉니다.

```sh
xcodebuild -project TelegramSticker.xcodeproj -scheme TelegramSticker \
  -configuration Release -xcconfig Configuration/CloudKit.xcconfig \
  -destination 'platform=macOS,variant=Mac Catalyst,arch=arm64' \
  DEVELOPMENT_TEAM=YOUR_PAID_TEAM_ID -allowProvisioningUpdates build
```

이 구성은 CloudKit의 Development 환경을 사용합니다. 공개 배포하려면 스키마를 Production으로 올려야 합니다.
