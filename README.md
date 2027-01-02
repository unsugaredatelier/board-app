# 보드 (Board App)

혼자 쓰는 무한 캔버스 보드 앱. iPadOS · macOS · iOS, SwiftUI 네이티브, iCloud(CloudKit 개인 DB) 동기화, TestFlight 배포.

## 구조

| 경로 | 내용 |
|---|---|
| `Packages/BoardCore` | 순수 Swift 규칙: 카테고리, 보드 트리, 반복 규칙, `[[링크]]`, 필터, 패널, 그래프 연결선과 배치. 리눅스에서도 테스트됨 |
| `Packages/BoardData` | SwiftData 모델(`Board`, `CanvasItem`), `BoardStore`(모든 쓰기), CloudKit 설정, 동기화 상태 |
| `connector/` | 클로드 데스크톱 확장 프로그램(MCP). 도구 설명은 `server/tools.json`, 실제 동작은 `BoardData/BoardTools.swift` |
| `server/` | "어디서나 클로드"용 서버(Cloudflare Workers). 보드의 글 사본을 두고 폰·웹의 클로드가 읽게 함 |
| `App/` | SwiftUI 앱 (iPhone · iPad · Mac 한 타깃) |
| `project.yml` | XcodeGen 설정. `.xcodeproj`는 커밋하지 않음 |

### 데이터 모델 요점

- **모든 것은 보드.** 태스크·일정도 `Board`이고 `role`(board/task/event)에 따라 체크박스·마감일 또는 시간 속성이 붙을 뿐 캔버스·패널·하위 보드는 똑같다.
- **카테고리는 맨 위 보드에만** 저장한다. 하위는 부모를 따라 올라가 계산하므로 보드를 Archives로 옮기면 하위 전체가 따라간다.
- **이미지 카드**는 돌리지 않은 틀(`x·y·width·height`)과 각도로 저장한다. 각도는 `CanvasItem.rotation`이 이미지가 쓰지 않는 `urlString`에 넣는다(CloudKit 스키마 변경을 피하려고). 내려받기는 올린 원본 그대로.
- **카드는 한 보드에만** 있다(`CanvasItem.board`). 다른 곳에 보이려면 바로가기(`shortcut`) 카드.
- **수집함은 영역이 아니다.** 태스크 모아보기·캘린더에서 바로 만든 항목이 분류 전까지 머무는 곳(`categoryRaw == "inbox"`)이고, 잡무는 Projects·Areas와 같은 여섯 영역 중 하나(`chores`)다. 새 필드가 없어 CloudKit 스키마는 그대로다. 빌드 14 이하는 `inbox`를 모르므로 동기화된 수집함 항목을 잡무로 옮긴다(유실은 없음).
- 반복 태스크는 완료하면 같은 보드에서 마감일만 다음 회차로 넘어간다.
- **소속**(V3): 사업·개인처럼 보드가 속한 곳. 이름은 `Affiliation` 레코드로 앱에서 적고, 보드는 `affiliationsRaw`에 id를 쉼표로 저장한다(여러 개 가능). `nil`이면 위 보드를 따른다. 영역 바로 아래에 만들거나 옮길 때는 소속을 정해야 하고, 수집함은 예외다. 보고 있는 소속(`AffiliationScope`)은 저장하지 않아 앱은 항상 전체로 열린다. 수집함·검색·알림·아침 요약은 늘 전체를 다룬다.
- CloudKit 규칙: 모든 필드 기본값/옵셔널, unique 없음, 관계는 옵셔널+역관계. **운영 스키마 배포 후에는 필드 추가만** 하고 이름 변경·삭제는 하지 않는다.

## 클로드 연결

클로드 데스크톱 앱 → 확장 프로그램(`connector/`, stdio MCP) → `127.0.0.1:47825` → 맥의 보드 앱(`ClaudeConnector`) → `BoardTools` → `BoardStore`.

- 맥의 보드 앱 메뉴 **보드 › 클로드 연결…** 에서 켜고 연결 코드를 복사한 뒤, `board.mcpb`를 클로드에 설치할 때 붙여 넣는다. 확장 파일은 `scripts/pack-connector.sh`로 만든다.
- 앱이 꺼져 있으면 확장 프로그램이 뒤에서 연다. 지우는 도구는 일부러 없다. 저장소(SwiftData)를 앱 밖에서 직접 열지 않는다(동기화가 깨질 수 있음).
- 도구를 추가하면 `BoardTools.swift`, `tools.json`, `manifest.json`을 함께 고친다.

## 어디서나 클로드

보드 앱 → `server/`(글 사본) ← 폰·웹의 클로드(커스텀 커넥터, 원격 MCP + OAuth)

- **원본은 iCloud다.** 서버는 글 사본만 갖고, 지금은 읽기 도구 6개만 있다. 사진·파일·그림은 보내지 않는다.
- 앱은 저장하고 약 10초 뒤 바뀐 기록만 보낸다(`BoardCopy` → `CopySync` → `CopyClient`). 반복 일정이나 보드 사이 링크처럼 앱의 규칙이 필요한 값은 앱이 계산해 보낸다.
- 기기마다 자기가 보낸 것을 기억한다. 오래 꺼져 있던 기기가 서버의 새 글을 덮거나 지우지 않게, 서버는 더 오래된 기록을 받지 않는다.
- 앱이 만든 열쇠가 iCloud 키체인으로 다른 기기에 간다. 처음 켠 열쇠가 서버의 주인이 된다. 클로드는 앱이 보여 주는 8자리 코드로 로그인한다.
- 도구의 답은 맥 연결(`BoardTools.swift`)과 같아야 한다. `npm run parity`(macOS)가 앱 코드로 서버에 올리고 두 답을 비교한다.
- 배포: 저장소 secrets에 `CLOUDFLARE_ACCOUNT_ID`, `CLOUDFLARE_API_TOKEN`을 넣고 TestFlight 워크플로를 `platform: server`로 실행한다. 앱은 다음 TestFlight 빌드부터 주소를 알게 된다. 주소가 없으면 앱에 기능이 보이지 않는다.

## Mac에서 처음 여는 법

```sh
brew install xcodegen
xcodegen generate
open BoardApp.xcodeproj
```

1. BoardApp 타깃 → Signing & Capabilities → Team 선택
2. iCloud 컨테이너 `iCloud.com.unsugaredatelier.boardapp`가 체크돼 있는지 확인 (없으면 + 로 생성)
3. 번들 ID가 이미 쓰이고 있다면 `project.yml`의 `PRODUCT_BUNDLE_IDENTIFIER`와 두 entitlements 파일, `Persistence.cloudKitContainerID`를 함께 바꾼다

## 테스트

```sh
swift test --package-path Packages/BoardCore
swift test --package-path Packages/BoardData   # macOS
cd server && npm ci && npm test && npm run parity   # parity는 macOS
```

GitHub Actions가 푸시마다 두 패키지 테스트와 iOS·macOS 빌드를 돌린다 (서명 없이).
