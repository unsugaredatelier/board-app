# AGENTS.md — AI 에이전트 작업 규칙

이 저장소에서 코드를 고치는 AI 에이전트(ChatGPT/Codex, Claude 등)는 작업 전에 이 파일과 아래 문서를 읽는다.

1. `docs/HANDOFF.md` — 현재 상태, 아키텍처, 남은 일 (필독)
2. `docs/PRODUCT_SPEC.md` — 제품 기획과 **기각한 방향(다시 제안 금지)**
3. `docs/DESIGN.md` — 디자인 언어 Graphite
4. `docs/GITHUB.md` — 브랜치·워크플로·시크릿

## 꼭 지킬 것

- **언어:** 사용자와는 한국어. PR 제목·설명도 한국어. 코드 주석은 영어로 써 왔다.
- **CloudKit 스키마:** 필드는 모두 기본값/옵셔널, unique 금지, 관계는 옵셔널+역관계. 이미 있는 필드의 이름 변경·삭제·타입 변경 금지. 새 필드는 `SchemaV3`를 새로 만들고 `BoardMigrationPlan`에 경량 단계 추가 (V1/V2 제자리 수정 금지). 필드를 추가했다면 사용자에게 CloudKit 스키마 초기화 + Production 배포가 필요하다고 알린다.
- **모든 데이터 쓰기는 `BoardStore`를 거친다.** 순수 규칙은 `Packages/BoardCore`(UI·SwiftData 의존 금지)에 두고 테스트를 단다.
- **디자인:** `App/Sources/DesignSystem/Theme.swift`의 `Palette`, `.typed(role)`, `Metrics` 토큰만 쓴다. 생 색상값·카테고리별 색 금지. 포인트 색(버밀리언)은 오늘·기한 지남·선택·주요 동작에만. 미니멀·모던.
- **기기별:** Mac은 필기 없음(보기 전용). iPad는 펜슬=쓰기, 손가락=이동. iPhone은 빠른 입력·패널·모아보기 중심. 다크 모드 필수.
- **AI 기능은 넣지 않는다** (자동 분류·문장에서 일정 뽑기 등). AI 에이전트 기능은 사용자가 보류했다. 다시 요청하기 전엔 시작 금지.
- **비밀값 금지:** 저장소는 공개다. API 키, 인증서, 팀 ID, 기기 UDID, 이메일을 커밋하지 않는다.
- **배포:** main 머지와 `testflight.yml`·`cloudkit-schema.yml` 실행은 사용자 확인 후. 수정이 여러 개면 다 끝난 뒤 한 번에 머지하고 TestFlight는 1회만.
- `.xcodeproj`는 커밋하지 않는다 (`xcodegen generate`로 생성). 새 소스 파일은 `App/Sources` 아래에 두면 자동 포함된다.

## 빌드·테스트

```sh
brew install xcodegen && xcodegen generate
swift test --package-path Packages/BoardCore     # 리눅스에서도 가능
swift test --package-path Packages/BoardData     # macOS
xcodebuild build -project BoardApp.xcodeproj -scheme BoardApp -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
xcodebuild build -project BoardApp.xcodeproj -scheme BoardApp -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO
```

macOS·Xcode가 없는 환경이면 브랜치에 푸시하고 GitHub Actions `CI` 결과로 검증한다.
