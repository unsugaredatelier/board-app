# GitHub 정리 — unsugaredatelier/board-app (2026-12-18 기준)

## 저장소

- 주소: https://github.com/unsugaredatelier/board-app
- **공개(public) 저장소.** 원래 비공개였으나 비공개 저장소의 macOS Actions 요금(결제 실패로 작업이 안 돌았음) 때문에 2026-12-01 공개로 전환. → **비밀값·개인정보·기기 UDID·팀 ID 등을 절대 커밋하지 말 것.**
- 기본 브랜치: `main`. 브랜치 보호 규칙 없음. 머지 방식: squash·merge commit 모두 허용 (지금까지는 PR 단위로 squash처럼 한 커밋씩 들어감).
- `.xcodeproj`는 커밋하지 않는다. `project.yml`(XcodeGen)에서 생성.

## 작업 흐름 (지금까지의 규칙)

1. 기능·수정마다 새 브랜치 (`claude/...` 형식을 써 왔음. 다른 AI가 이어받으면 `gpt/...` 등 새 접두어를 써도 됨. 단, `usability.yml`은 `claude/**` 브랜치 푸시에만 자동 실행되므로 접두어를 바꾸면 그 워크플로의 `branches` 패턴도 같이 바꿀 것).
2. 푸시 → `CI` 자동 실행 → 통과 확인.
3. PR 생성 (제목·설명 한국어). 담당자·리뷰어: `unsugaredatelier`.
4. **main 머지는 사용자(Seo) 승인 후.** 수정이 여러 개면 모두 끝난 뒤 한꺼번에 머지.
5. 머지 후 **TestFlight 워크플로를 1회** 수동 실행 (Apple 계정에 영향을 주므로 사용자 확인 후).

## PR 이력 (모두 머지됨, 열린 PR 없음)

| # | 제목 | 머지일 |
|---|---|---|
| 1 | 독립 개발자·디자이너 리뷰 수정 | 12-01 |
| 2 | 리뷰 나머지 수정: 창별 레이아웃, 파일 크기, 마크다운 캐시, 반복 실행 취소 | 12-01 |
| 3 | 캔버스: 스크롤 시 모든 카드 다시 그리지 않기 | 12-01 |
| 4 | Graphite: 미니멀 디자인 전면 개편 | 12-01 |
| 5 | iPhone: 보드를 왼쪽 위부터, 제목 아래로 열기 | 12-02 |
| 6 | CloudKit 스키마용 개발 서명 Mac 빌드 워크플로 | 12-02 |
| 7 | 사용성 테스트: 가상 사용자 시나리오와 버그 5건 수정 | 12-02 |
| 8 | TestFlight 빌드 번호가 올라가도록 Info.plist 수정 | 12-02 |
| 9 | 펜 도구 팔레트를 툴바에 노출 | 12-04 |
| 10 | 동기화 오류를 원인별로 보여 주기 (CKError 2) | 12-04 |
| 11 | 보드 탐색: 확대 비율·전체 보기·가운데로, iPad 사이드바 +, 제목 가운데 | 12-04 |
| 12 | 그래프: 노드 라벨까지 탭·호버 영역 | 12-04 |
| 13 | 태스크·일정 알림 | 12-04 |
| 14 | 입력칸 키보드가 바로 닫히던 문제와 실행 중 종료 수정 | 12-10 |

PR #1 이전(1~8단계 기본 기능, TestFlight 준비)은 main에 직접 커밋됨.

## 브랜치

| 브랜치 | 용도 |
|---|---|
| `main` | 배포 기준 |
| `ui-shots` | `Screenshots` 워크플로가 시뮬레이터 스크린샷 PNG를 커밋하는 곳 |
| `usability-shots` | `Usability` 워크플로의 스크린샷 + journal.md (+ 크래시 로그) |
| `claude/project-thread-*` | 지난 작업 브랜치 (모두 머지됨, 지워도 됨) |
| `step2-sidebar` … `step8-external`, `polish-1~3`, `testflight`, `screenshots` | 초기 단계 브랜치 (머지됨, 지워도 됨) |

> 클라우드 환경에서는 Actions 아티팩트 다운로드가 막혀 있어서, 스크린샷을 브랜치에 커밋하는 방식을 썼다. 로컬/다른 환경에서 아티팩트를 받을 수 있다면 아티팩트로 바꿔도 된다.

## Actions 워크플로 (`.github/workflows/`)

| 파일 | 실행 시점 | 하는 일 | 시크릿 |
|---|---|---|---|
| `ci.yml` | 모든 push, PR, 수동 | ① 리눅스(swift:6.1 컨테이너)에서 BoardCore 테스트 ② macOS-15에서 BoardCore·BoardData 테스트, xcodegen, iOS 시뮬레이터·macOS 빌드 (서명 없음) | 없음 |
| `screenshots.yml` | main push, 수동 | 데모 데이터(`-demo YES`)로 iPhone·iPad 시뮬레이터 스크린샷 → `ui-shots` 브랜치 | 없음 (`contents: write`) |
| `usability.yml` | `claude/**` push(App·UITests 등 변경 시), 수동 | `scripts/usability.sh`: 가상 사용자 XCUITest(iPhone 세로, iPad 가로, 다크 투어) → `usability-shots` 브랜치. 크래시 `.ips`를 `crashes/`에 수집 | 없음 (`contents: write`) |
| `testflight.yml` | **수동만** (입력: both/ios/macos) | 최신 안정 Xcode 선택 → xcodegen → API 키로 자동 서명 아카이브(`-allowProvisioningUpdates`) → App Store Connect 업로드. 빌드 번호 = `github.run_number` | 4개 모두 |
| `cloudkit-schema.yml` | **수동만** (입력: Mac Provisioning UDID) | 그 Mac 한 대용 개발 서명 Debug 앱 빌드. 그 앱을 `-initCloudKitSchema YES`로 1회 실행해 CloudKit 개발 스키마를 만든 뒤 Console에서 Production 배포 | 4개 모두 |

### 필요한 Repository Secrets (이름만, 값은 Settings › Secrets and variables › Actions에 저장됨)

| 이름 | 내용 |
|---|---|
| `APPLE_TEAM_ID` | Apple 개발자 팀 ID (10자) |
| `ASC_KEY_ID` | App Store Connect API 키 ID |
| `ASC_ISSUER_ID` | App Store Connect API Issuer ID |
| `ASC_KEY_P8` | AuthKey_XXXX.p8 파일 전체 텍스트 |

## 러너·Actions 주의사항

- **macOS 러너는 `macos-15`** 사용. `macos-latest`(arm64)는 작업이 러너를 못 받는 일이 있어 바꿨다.
- macOS 작업이 "The job was not acquired by Runner"로 시작 못 하면 용량 문제 → **한 번 재실행**.
- Xcode는 워크플로에서 `/Applications/Xcode_*.app` 중 베타 아닌 최신을 고른다.
- `xcodegen`은 매 실행 `brew install`.
- 결제 문제(비공개 저장소 시절 "recent account payments have failed")가 생기면 github.com/settings/billing 확인. 공개 저장소는 표준 러너 무료.
- **TestFlight iOS 실패(2026-12-10):** 매 실행 새 러너에서 Apple Development 인증서를 새로 만들어 "maximum number of certificates"에 걸림. 임시: developer.apple.com › Certificates에서 오래된 Apple Development 인증서 폐기 후 재실행. 근본: 배포 인증서 .p12와 비밀번호를 Secret(예: `DIST_CERT_P12`, `DIST_CERT_PASSWORD`)으로 추가하고, 워크플로에서 임시 키체인에 가져와 수동 서명으로 아카이브하도록 변경 (미완).
- CI의 UI 테스트가 "Application is not running"으로 실패하면 앱 크래시 → `usability-shots`의 `crashes/*.ips` 확인. (예: 같은 단축키를 가진 key command 두 개 → UIKit 예외로 종료된 적 있음)

## 권한

- 저장소 소유자: `unsugaredatelier` (Seo). 머지·시크릿·Settings 변경은 소유자 권한.
- 다른 AI 도구(예: ChatGPT Codex)를 연결하려면 그 도구의 GitHub 앱을 이 저장소에 설치하고 접근을 허용해야 한다.
