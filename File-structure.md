# 파일 구조

StickerBridge는 텔레그램 스티커 팩을 받아 다른 채팅 앱에 붙여넣게 해 주는 앱입니다. 이 문서는 지금의 구조만 적습니다. 파일을 추가·이동하거나 책임이 바뀌면 해당 줄을 고치고, 날짜별 기록이나 빌드 결과는 적지 않습니다.

## 타깃

| 타깃 | 포함 폴더 | 하는 일 |
| --- | --- | --- |
| TelegramSticker | `TelegramSticker/`, `Shared/` | iPhone·iPad·Mac 앱. 받기, 변환, 설치, 관리 |
| StickerKeyboard | `StickerKeyboard/`, `Shared/` | 키보드 확장. 설치된 스티커를 읽어 복사만 함 |
| StickerBridgeDesktop | `MacDesktop/` | Mac 메뉴 막대, 단축키, 팝업(AppKit). 앱이 불러 쓰는 플러그인 |
| TelegramStickerTests / UITests | 같은 이름의 폴더 | 단위 테스트 / 시뮬레이터 전용 UI 테스트 |
| (Xcode 밖) `backend/worker/` | | 텔레그램 API를 중계하는 Cloudflare Worker |

폴더는 Xcode 파일 시스템 동기화 그룹이라 파일을 넣으면 타깃에 바로 포함됩니다. 단위 테스트에서 쓰는 키보드·Mac 파일만 프로젝트에 따로 연결돼 있습니다.

키보드에는 네트워크, 가져오기, 변환, Lottie, StickerVP9를 연결하지 않습니다. Mac 플러그인은 저장소를 직접 읽지 않고 앱이 넘겨준 목록만 씁니다.

## 폴더

```text
TelegramSticker/
├── App/               앱 시작, 탭, 창별 이동과 시트(AppRouter), 어느 창인지(WindowReader), Mac 연결
├── Features/
│   ├── Library/       팩 목록, 팩 상세, 업데이트 검토
│   ├── Gallery/       추천 팩, 미리보기 캐시
│   ├── Import/        팩 추가 화면과 받기·설치·이어받기
│   ├── Optimization/  용량 최적화
│   ├── KeyboardSetup/ 키보드 켜는 방법, 전체 접근 상태
│   ├── Onboarding/
│   └── Settings/      저장 공간, 기록, 초기화, Mac 설정
├── Core/
│   ├── LibraryActivity.swift  라이브러리를 바꾸는 작업을 한 번에 하나로 제한
│   ├── Networking/    Worker 통신, 세션, 요청 한도
│   ├── Media/         TGS·WebM·이미지 변환
│   ├── Library/       설치 쓰기, 업데이트 비교, 최적화, 링크
│   ├── Background/    백그라운드 실행과 알림
│   ├── Diagnostics/   다운로드 기록
│   └── Sync/          CloudKit 동기화(유료 팀 서명에서만 켜짐)
├── UI/                여러 기능이 쓰는 뷰와 버튼, 공유
├── DebugSupport/      DEBUG 전용 예시 데이터
└── Resources/         에셋, 개인정보 매니페스트, 라이선스 고지
StickerKeyboard/
├── KeyboardViewController.swift  수명 주기, 높이, 권한, 메뉴
├── State/             선택, 최근 사용, 팩 순서, 스크롤 위치, 위쪽 여백
├── Interaction/       목록 읽기, 페이지 넘김, 순서 바꾸기, 복사
└── Views/             그리드, 탭, 안내 문구, 높이표
Shared/                앱과 키보드가 함께 쓰는 모델, 저장소 읽기, 이미지·GIF, 복사
MacDesktop/            플러그인 본체와 단축키·메뉴·로그인 항목, Picker/는 팝업
Packages/StickerVP9/   WebM 디코더(libvpx 포함)
Configuration/         plist, entitlements, CloudKit용 xcconfig
Scripts/               기기 설치, Mac 배포, 예시 파일 생성
backend/worker/        서버. 자체 README 참고
docs/branding/         앱 아이콘 원본
```

## 배치 규칙

- 의존 방향은 `App → Features → UI·Core → Shared`입니다. `Core/`와 `Shared/`는 기능을 모릅니다.
- 기능 하나에서만 쓰는 코드는 그 기능 폴더에 둡니다. 두 기능 이상이 쓰면 화면은 `UI/`, 나머지는 `Core/`로 옮깁니다.
- `Shared/`에는 앱과 키보드가 실제로 함께 쓰는 제품 코드만 둡니다.
- 뷰의 이니셜라이저는 작업을 만들거나 공유 상태를 바꾸지 않습니다. 작업은 버튼이나 `AppRouter`에서 시작해 완성된 객체로 넘깁니다.
- 상태는 문구가 아니라 enum으로 구분하고, 문구와 색은 거기서 만듭니다.

## 어디서 시작할까

| 바꿀 것 | 먼저 볼 파일 |
| --- | --- |
| 탭, 시트, 화면 사이 이동 | `App/ContentView.swift`, `App/AppRouter.swift` |
| 팩 목록 / 팩 상세 | `Features/Library/PackListView.swift` / `PackDetailView.swift` |
| 두 열 배치, 열려 있는 팩 | `Features/Library/LibraryView.swift` |
| 갤러리 카드 / 미리보기 받기 | `Features/Gallery/GalleryPackCard.swift` / `GalleryPreviewStore.swift` |
| 팩 추가 화면 | `Features/Import/ImportView.swift`, `ImportListView.swift`, `ImportPackView.swift` |
| 받기 흐름과 상태 | `Features/Import/ImportModel.swift`, `ImportItem.swift` |
| 받을 스티커 결정 / 결과 합치기 | `Features/Import/ImportPlan.swift` / `PackMerge.swift` |
| 스티커 하나 받기·변환·재시도 | `Features/Import/StickerPipeline.swift` |
| 끝나지 않은 팩 이어받기 | `Features/Import/ImportDraftStore.swift`, `ImportBatch.swift` |
| 설치 파일 쓰기 / 읽기 | `Core/Library/LibraryWriter.swift` / `Shared/Storage/LibraryReader.swift` |
| 업데이트 확인과 비교 | `Core/Library/PackUpdateService.swift`, `PackUpdateDifference.swift` |
| 용량 최적화 | `Features/Optimization/OptimizationSession.swift`, `Core/Library/StickerStorageOptimizer.swift` |
| 작업 진행 표시 / 알림 | `UI/WorkAccessory.swift` / `Core/Background/` |
| 버튼 모양 / 글자와 버튼 배치 | `UI/AppButtonStyle.swift` / `UI/ButtonRow.swift` |
| 선택 모드의 아래쪽 버튼 | `UI/SelectionBar.swift` |
| GIF 재생 | `Shared/Imaging/GIFFrameDecoder.swift`, `GIFPlaybackView.swift` |
| 키보드 페이지 넘김 / 탭 | `StickerKeyboard/Interaction/PackPager.swift` / `Views/PackTabStrip.swift` |
| 키보드 높이 / 위쪽 여백 / 이모지 다음인지 | `StickerKeyboard/Views/SystemKeyboardHeight.swift` / `State/SystemTopGap.swift` / `State/EmojiDetour.swift` |
| Mac 팝업 | `MacDesktop/Picker/PickerController.swift` |
| 서버 | `backend/worker/README.md` |

## 저장 위치

사용자 데이터가 들어 있으므로 경로, 키, 형식을 바꾸지 않습니다.

```text
App Group group.com.sihyeon.TelegramSticker
└── StickerLibrary/index.json, packs/<팩>/<revision>/, staging/
앱 Application Support
├── ImportJobs/            받는 중인 파일과 batch-draft.json
├── ImportFailures/        팩별 실패 목록
├── Gallery/catalog-v1.json
├── RemovedStickers.json   사용자가 지운 스티커. 업데이트에서 제외
└── DownloadLogs/
앱 Caches                  GalleryPreviews/, PackUpdateChecks/ (지워도 됨)
키보드                     Application Support/Keyboard/, 자체 UserDefaults
```

UserDefaults 키: `hasCompletedOnboarding`, `library.*`, `keyboard.*`, `mac.*`

설치된 팩은 `LibraryWriter`만 바꿉니다. 새 revision을 `staging/`에서 완성해 옮긴 뒤 `index.json`을 한 번에 바꾸므로, 중간에 멈춰도 이전 팩이 남고 키보드는 반쯤 쓰인 팩을 보지 않습니다.

## 이유가 있는 결정

다시 바꾸기 전에 이유를 확인합니다.

- **진동을 쓰지 않습니다.** 시스템 버튼·스위치 스타일은 자체 반응이 있어 `AppButtonStyle`과 `AppQuietToggleStyle`을 씁니다.
- **팩 화면의 복사 표시는 체크가 아니라 복사 아이콘**입니다(키보드는 체크). 빨간색은 삭제에만 쓰고, 메뉴는 시스템 메뉴를 씁니다.
- **용량 최적화는 바로 적용**합니다. 팩 메뉴에서 원본을 다시 받아 되돌립니다.
- **삭제 확인은 화면 전체 alert**입니다. 분할 화면 안의 팝오버를 닫으면 다음 팩의 제목이 사라집니다. 목록의 밀어서 삭제 버튼에도 destructive 역할을 주지 않습니다. 줄이 먼저 사라지며 확인 창까지 닫힙니다.
- **탭 막대에만 compact 크기 클래스**를 줍니다. iPad와 Mac에서 탭을 아래에 두기 위해서이고, 각 화면은 실제 값을 돌려받습니다.
- **두 열은 iPad에서 700pt부터**입니다. 그보다 좁으면 iPadOS가 목록을 팩 위에 덮거나 숨깁니다. 목록이 보이는지는 `columnVisibility`가 아니라 목록이 나타나고 사라지는 것으로 압니다. 회전 직후 iOS가 틀린 값을 넣습니다.
- **키보드 높이는 기종별 시스템 키보드를 재서 만든 표**입니다. 세로 모드에서 iOS는 위에 여백을 두는데, 글자 키보드 다음에는 17pt, 이모지 키보드 다음에는 21pt이고 앱에서 우리 키보드가 처음 뜰 때는 0입니다. `SystemTopGap`이 어느 경우인지 알아내 높이를 똑같이 맞춥니다. 우리 키보드에서 이모지로 갔다가 바로 돌아왔는지는 `EmojiDetour`가 iOS의 공용 키보드 설정에서 읽습니다. 문서에 없는 설정이라, 읽지 못하거나 글자 키보드를 거쳤으면 글자 키보드 다음으로 봅니다. 그래서 글자 → 이모지 → 우리 키보드로 바로 고르면 4pt 크고, 키보드를 닫은 채 앱을 나갔다 오면 17pt 낮습니다. iPad에서 화면에 띄운 작은 키보드는 폭으로 알아보고, 스티커도 iPhone처럼 배치합니다.
- **키보드 배경은 1% 불투명**합니다. 완전히 투명하면 스티커의 빈 부분이 터치를 받지 못합니다.
- **Mac 앱은 Dock 아이콘 없이** 메뉴 막대에서 기다립니다.
- **서버의 HTTP 계약은 고정**입니다. 설치된 앱이 이미 배포된 서버와 통신합니다.

빌드, 테스트, 설치, 버전 규칙은 [AGENTS.md](AGENTS.md)에 있습니다.
