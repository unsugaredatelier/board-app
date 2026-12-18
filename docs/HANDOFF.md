# 인수인계 문서 — 보드 앱 (2026-12-18 기준)

이 문서는 다른 AI(또는 개발자)가 이 앱 개발을 이어받기 위한 전체 정리다. 함께 읽을 문서:

| 파일 | 내용 |
|---|---|
| `AGENTS.md` | AI 에이전트가 지켜야 할 작업 규칙 (짧음, 먼저 읽기) |
| `docs/PRODUCT_SPEC.md` | 제품 기획: 무엇을 왜 만드는지, 기각한 방향 |
| `docs/DESIGN.md` | 디자인 언어 "Graphite": 토큰, 컴포넌트, 기기별 규칙 |
| `docs/GITHUB.md` | 저장소·브랜치·PR 이력·Actions 워크플로·시크릿·러너 주의사항 |
| `README.md` | 폴더 구조, Mac에서 여는 법, 테스트 명령 |

---

## 1. 한 줄 요약

혼자 쓰는 무한 캔버스 "보드" 앱. 일정·태스크·자료·필기를 모두 **보드** 하나의 단위로 합친다. iPad(애플펜슬 중심)·iPhone·Mac, SwiftUI 네이티브 한 타깃, SwiftData + CloudKit 개인 DB로 동기화, TestFlight로 본인 기기에만 배포한다. 앱 이름(표시): **보드**. 번들 ID `com.unsugaredatelier.boardapp`.

## 2. 현재 상태

- `main` 최신 커밋: `6d1311d` (PR #14, 2026-12-10). 열린 PR 없음.
- 기획 문서의 개발 순서 1~8단계 **모두 구현·머지 완료**, 그 뒤로 리뷰 수정·디자인 개편·사용성 수정·기능 추가(PR #1~#14).
- TestFlight: macOS 빌드는 업로드 성공. **iOS 빌드는 마지막 실행(2026-12-10)에서 서명 인증서 한도 초과로 실패** (아래 6장).
- CI(`ci.yml`)는 main에서 통과 중.

### 구현된 기능

| 영역 | 내용 | 주요 파일 |
|---|---|---|
| 데이터 | 보드 트리, 카드, 태스크·일정 속성, 반복, 알림, CloudKit 동기화 | `Packages/BoardData`, `Packages/BoardCore` |
| 사이드바 | 6개 카테고리, 보드 만들기·하위 보드·이동, 동기화 상태 배지 | `Views/Sidebar.swift`, `MoveSheet.swift` |
| 캔버스 | 무한 캔버스, 포스트잇·텍스트·이미지·파일·링크·화살표·문서(마크다운)·하위 보드·바로가기 카드, PencilKit 필기(iOS), 확대/전체 보기(⌘0) | `Canvas/*` |
| 펜 | 메모 앱식 펜·색 팔레트를 툴바에 노출 (PR #9) | `Canvas/DrawingSurface.swift` |
| 패널 | 보드별 태스크·일정, 하위 보드 그룹, 백링크, 빠른 입력 → 미배치 트레이 | `Panel/*` |
| 태스크 모아보기 | 트리 + 필터(전체/오늘/이번 주/기한 지남/완료 숨기기) | `Collections/TaskListView.swift` |
| 캘린더 | 앱 일정 + 마감 태스크 토글 + 외부 캘린더(EventKit, 읽기 전용, 회색) | `Collections/CalendarView.swift`, `ExternalCalendar.swift` |
| 그래프 | Grape 힘 기반, 노드 모양으로 종류 구분, 필터, 로컬 그래프, 라벨까지 탭 영역 (PR #12) | `Graph/*` |
| 검색 | 전체 검색 + 손글씨 검색(Vision 온디바이스 OCR, 한/영) + 올가미로 태스크·일정 만들기 | `Search/*`, `Canvas/CaptureOverlay.swift` |
| 알림 | 태스크·일정 알림, 기기마다 로컬 알림 예약, 스누즈 (PR #13) | `Reminders/*`, `BoardCore/Reminder.swift` |
| 동기화 오류 | CKError를 원인별로 분류해 사이드바 배지 → 설명 + 복사 가능한 상세 (PR #10) | `BoardData/SyncIssue.swift`, `SyncMonitor.swift` |
| 디자인 | Graphite 디자인 시스템 (토큰, 기기별 타입 스케일) | `DesignSystem/Theme.swift` |

## 3. 아키텍처

```
project.yml                 XcodeGen 설정 (.xcodeproj는 커밋 안 함, xcodegen generate로 생성)
App/
  Sources/
    BoardApp.swift          앱 진입점, ModelContainer 생성, 런치 인자 처리, 메뉴 명령
    DemoData.swift          -demo YES 일 때 쓰는 데모 데이터
    Views/                  RootView(NavigationSplitView), Sidebar, BoardScreen, MoveSheet, BoardActions
    Canvas/                 BoardCanvasScreen(가장 큼), CanvasViewport, CardLayer, CardContent,
                            DrawingSurface(PencilKit), DocumentEditor, ZoomControl, CaptureOverlay
    Panel/                  BoardPanel, ScheduleRow, ScheduleInspector
    Collections/            TaskListView, CalendarView, ExternalCalendar(EventKit)
    Graph/                  GraphView(Grape), GraphHitTesting, LinkCache
    Search/                 SearchResultsView, HandwritingRecognizer(Vision)
    Reminders/              ReminderScheduler(UNUserNotificationCenter), ReminderEditor
    DesignSystem/Theme.swift  Palette, .typed(role), Metrics, Motion, Hairline 등
  Resources/                Assets(아이콘), PrivacyInfo.xcprivacy
  BoardApp-iOS.entitlements / BoardApp-macOS.entitlements   iCloud 컨테이너
Packages/
  BoardCore/                순수 Swift 규칙 (UI·SwiftData 없음, 리눅스에서도 테스트)
                            Category(카테고리·역할·카드 종류), Tree, Schedule(필터), Recurrence,
                            WikiLink([[링크]] 파싱), Links(그래프 연결선), Reminder
  BoardData/                SwiftData 모델 + 저장소
                            SchemaV1, SchemaV2(현재), Persistence(컨테이너·CloudKit), BoardStore(모든 쓰기),
                            Board+Core(모델↔Core 연결), SyncMonitor, SyncIssue
UITests/PersonaUsabilityTests.swift   가상 사용자 시나리오 XCUITest
scripts/                    screenshots.sh, usability.sh
ci/ExportOptions.plist      TestFlight 내보내기 설정
.github/workflows/          ci, screenshots, usability, testflight, cloudkit-schema
```

### 데이터 모델 핵심 (`Packages/BoardData/Sources/BoardData/SchemaV2.swift`)

- **모델은 두 개뿐:** `Board`, `CanvasItem`.
- **모든 것은 보드.** 태스크·일정도 `Board`이고 `roleRaw`(board/task/event)로 구분. 캔버스·패널·하위 보드는 똑같다.
- `Board`: `id, title, categoryRaw(맨 위 보드만), roleRaw, parent, children, items, isPlaced/canvasX/Y/W/H/Z(부모 캔버스 위 카드 위치; isPlaced=false면 미배치 트레이), sortIndex, isCompleted, completedAt, dueDate, hasDueTime, recurrenceData(JSON), startDate, endDate, isAllDay, externalEventID, remindersData(JSON, V2)` 등.
- **카테고리는 맨 위 보드에만 저장.** 하위는 부모를 따라 올라가 계산 → 보드를 옮기면 하위 전체가 따라간다.
- **카드는 한 보드에만** (`CanvasItem.board`). 다른 곳에 보이려면 `shortcut` 카드.
- 태스크 모아보기·캘린더에서 만든 항목은 **잡무(chores)** 맨 위 보드로.
- 반복 태스크 완료 시 같은 보드에서 마감일만 다음 회차로.
- 필기(잉크)는 현재 보드당 PKDrawing 하나(blob)이고, 동시 편집 충돌은 획 단위 3-way 병합으로 처리.
- **모든 쓰기는 `BoardStore`를 거친다** (`createRoot`, `createChild`, `addItem`, `move`, `complete`, `reopen`, `delete`, `repairTree` 등).

### CloudKit 규칙 (반드시 지킬 것)

- 모든 필드는 기본값이 있거나 옵셔널. `@Attribute(.unique)` 금지. 관계는 옵셔널 + 역관계.
- **운영(Production) 스키마 배포 후에는 필드 추가만.** 이름 변경·삭제·타입 변경 금지.
- 새 필드는 **새 `SchemaV3`**를 만들고 `BoardMigrationPlan`에 경량 마이그레이션 단계를 추가한다. V1/V2를 제자리에서 고치면 SwiftData 마이그레이션이 모르는 모델 해시로 크래시한다.
- 필드를 추가하면 CloudKit 스키마 초기화(Debug 빌드를 `-initCloudKitSchema YES`로 1회 실행) → CloudKit Console에서 **Deploy Schema Changes to Production**이 필요하다. 이건 사용자(Seo)가 Mac에서 해야 하는 수동 단계다. `cloudkit-schema.yml` 워크플로가 그 Mac용 개발 서명 Debug 앱을 만들어 준다.
- 서버 없음. CloudKit 개인 DB는 서버에서 읽을 수 없다.

### 런치 인자 (디버그·테스트용)

| 인자 | 효과 |
|---|---|
| `-demo YES` | 데모 데이터로 실행 (`-demoBoard`, `-demoDestination`로 시작 화면 지정) |
| `-uitestFreshStore YES` | 빈 인메모리 저장소 (UI 테스트) |
| `-initCloudKitSchema YES` | (Debug) CloudKit 개발 스키마 생성 후 종료 |
| `-demoDebug YES` | 레이아웃 디버그 오버레이 |

## 4. 디자인 규칙 요약 (자세히는 `docs/DESIGN.md`)

- 사용자 취향: **미니멀리즘·모더니즘, 약간 예술적인 감성.** 유료 앱 수준 완성도.
- 따뜻한 종이색 배경 + 흑연색 글자. **포인트 색은 버밀리언 하나** (라이트 `#D93B22` / 다크 `#FF6A4D`), 오늘·기한 지남·선택·주요 동작에만.
- **카테고리별 색 없음.** 카테고리는 `01 PROJECTS`처럼 번호+라벨. 그래프는 노드 모양으로 구분.
- 새 UI는 반드시 `Theme.swift`의 `Palette`, `.typed(role)`, `Metrics` 토큰을 쓴다. 생 색상값 금지.
- 기기별: **Mac** = 필기 없음(보기 전용), 키보드 단축키·메뉴·호버. **iPad** = 펜슬·포인터, 떠 있는 사이드바, 사이드바 토글 ⌃⌘S·가장자리 스와이프. **iPhone** = 한 손 조작, 빠른 입력·패널·모아보기 중심, 패널은 기본 닫힘.
- 다크 모드 지원 필수.

## 5. 개발 환경과 검증 방법

### Mac에서 직접 개발할 때

```sh
brew install xcodegen
xcodegen generate
open BoardApp.xcodeproj
# 테스트
swift test --package-path Packages/BoardCore
swift test --package-path Packages/BoardData   # macOS
```

Xcode에서 Signing & Capabilities → Team 선택, iCloud 컨테이너 `iCloud.com.unsugaredatelier.boardapp` 체크 확인.

### 지금까지의 방식 (Mac 없이 클라우드에서)

지금까지는 사용자가 맥북을 꺼도 개발이 계속되도록 **클라우드 컨테이너 + GitHub Actions만으로** 개발했다. 리눅스에는 Swift/Xcode가 없으므로:

- 빌드·테스트 검증은 **푸시 → GitHub Actions(macOS-15 러너)** 결과로 확인.
  - `ci.yml`: BoardCore(리눅스+맥), BoardData 테스트, iOS 시뮬레이터·macOS 빌드(서명 없음). 모든 푸시에서 실행.
  - `screenshots.yml`: 데모 데이터로 시뮬레이터 스크린샷 → `ui-shots` 브랜치에 PNG 커밋.
  - `usability.yml`: `claude/**` 브랜치 푸시 시 가상 사용자 XCUITest → `usability-shots` 브랜치에 스크린샷+journal. 크래시 시 `.ips`를 `crashes/`에 모음.
  - `testflight.yml`: 수동 실행(workflow_dispatch). 서명 아카이브 → TestFlight 업로드. 빌드 번호 = 실행 번호.
  - `cloudkit-schema.yml`: 수동 실행. Mac UDID를 받아 개발 서명 Debug 앱을 만든다.
- macOS 러너가 가끔 "not acquired by Runner"로 시작을 못 하면 한 번 재실행.
- 저장소는 **공개(public)** 다 (비공개 저장소의 macOS Actions 요금 문제로 2026-12-01 공개 전환). 비밀값·개인정보를 커밋하지 말 것.

### GitHub Secrets (값은 저장소 Settings에만 있음, 문서에 적지 않음)

`APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` — App Store Connect API 키. TestFlight·cloudkit-schema 워크플로가 사용.

## 6. 알려진 문제와 남은 일 (우선순위 순)

1. **TestFlight iOS 서명 인증서 한도.** `testflight.yml`이 매번 새 러너에서 `-allowProvisioningUpdates`로 Apple Development 인증서를 새로 만들어 한도에 걸린다. 임시 해결: developer.apple.com에서 오래된 Apple Development 인증서를 폐기(revoke)하고 main에서 TestFlight 재실행. **근본 해결(미완):** 배포 인증서(.p12)를 Secret으로 저장해 키체인에 넣고 수동 서명으로 아카이브하도록 워크플로 변경.
2. **CloudKit 운영 스키마 배포 확인.** 2026-12-04 사용자 앱에서 "동기화 오류 · CKErrorDomain 오류 2(partialFailure)"가 났고, 원인은 운영 스키마 미배포로 추정. SchemaV2(`remindersData`)도 포함해 스키마 초기화 → Production 배포가 필요. CloudKit Console에서는 **컨테이너가 있는 팀으로 전환**해야 컨테이너가 보인다 (기본 개인 팀에서는 "No Containers"). 배포 후에도 오류가 남으면 사이드바 동기화 배지에서 상세를 복사받아 원인 확인.
3. **사용성 제안(미반영):** 패널에서 만든 일정의 기본 시간이 "다음 정각"이라 새벽엔 03:00이 됨 → 오전 9시 같은 기본값. iPad에서 카테고리 옆 +가 호버해야만 보임(손가락 사용자는 못 봄). iPhone 패널이 전체 높이 시트 → 중간 높이 시트가 자연스러움.
4. **성능:** 핀치 줌 중 카드가 다시 레이아웃됨. 잉크가 보드당 하나의 blob (큰 보드에서 동기화 비용) — 청크 모델은 미도입.
5. **미검증:** 실기기 iCloud 동기화, 애플 펜슬 필기감, Mac 앱 실사용은 자동화 범위 밖이라 사용자 기기 확인 필요.
6. 외부 캘린더 양방향 동기화는 "나중에"로 남겨 둔 범위.

### 보류된 작업 — AI 에이전트 (사용자가 다시 요청하기 전엔 시작 금지)

2026-12-02 사용자가 "먼저 필요한 것을 알려 주는 능동형 AI 에이전트"를 원했다가 같은 날 보류했다. 당시 설계안:
1. 규칙 기반 Watcher (무료·로컬): 기한 지남/곧 마감/멈춘 Projects/트레이 쌓임 → 미리 예약한 로컬 알림 + "오늘" 화면.
2. LLM 에이전트: 아침 브리핑(BGAppRefresh / 앱 열 때), 보드를 읽고 쓰는 도구를 가진 채팅 패널(쓰기는 확인 + 되돌리기), API 키는 키체인에만.
3. 나중: App Intents, Mac 로컬 MCP 서버.
서버 없음(CloudKit 개인 DB는 서버에서 못 읽음). Watcher 로직 초안(`Watch.swift`)은 저장소에 없고 별도 보관 중.

## 7. 사용자(Seo)와 일하는 방식

- **한국어**로 대화한다. 쉬운 말로, 결과부터.
- 개발은 **알아서 진행**하길 원한다. 묻기보다 합리적으로 결정하고 무엇을 했는지 알려 준다. 단, 되돌릴 수 없는 일(운영 CloudKit 변경, Apple 계정에 영향을 주는 워크플로 실행, main 머지)은 먼저 확인받는다.
- **배포는 모아서 한 번에:** 수정 요청이 여러 개면 PR을 각각 만들고, 다 끝나면 함께 머지한 뒤 TestFlight 빌드를 1회만 올린다.
- 사용자가 기기에서 해야 할 일(CloudKit 콘솔, 인증서 정리, TestFlight 설치)은 단계별로 아주 구체적으로 안내한다.
- 비용 효율: 불필요한 CI 반복을 피하고, 실패한 부분만 고쳐 배치로 푸시.
- 브랜치 → PR → CI 통과 → 사용자 승인 후 머지. PR 제목·설명은 한국어.
