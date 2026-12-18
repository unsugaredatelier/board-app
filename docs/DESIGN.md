# Board — Design Language "Graphite"

Spec version 1.0 · for the SwiftUI implementer · replaces the Notes/Freeform + rainbow-category direction.

## 요약 (제품 오너용)

- 콘셉트 **"Graphite(흑연)"**: 따뜻한 종이 위의 흑연 잉크. 색은 거의 없애고 **주홍(Vermilion) 하나**만 "지금·주의·선택"에 쓴다.
- 카테고리별 무지개색(빨강/파랑/초록/보라/주황)은 **전부 없앤다**. 대신 `01 PROJECTS` 같은 번호+자간 넓은 라벨로 구분한다.
- 둥근 회색 카드 묶음(iOS 설정 앱 느낌)과 캡슐 버튼을 걷어내고, **얇은 선(헤어라인)과 여백**으로 위계를 만든다.
- 캔버스는 종이색 바탕에 24pt 점 격자 + 96pt마다 십자 표시. 카드는 그림자 없이 테두리만, 드래그할 때만 떠오른다.
- 글자 크기·간격을 Mac(촘촘)·iPad(넉넉)·iPhone(한 손) 별로 따로 정하고, Dynamic Type과 다크 모드를 모두 지원한다.
- 툴바 아이콘을 5개 → 2개로 줄이고, 보드 제목을 캔버스 왼쪽 위에 크게 놓아 "어디에 있는지"를 분명히 한다.
- 기능과 정보 구조는 그대로. 바뀌는 것은 시각 언어와 배치뿐이다.

---

## 1. Critique (prioritized)

**P0 — systemic**
1. **Color has no meaning, only decoration.** Six category tints (`Theme.swift` `BoardCategory.tint`) appear on sidebar icons, breadcrumb, calendar chips, graph nodes, plus a red accent, plus five pastel stickies, plus PencilKit's palette. In `ipad-1` there are ~9 hues on one screen; none answers "what needs me now". The red accent and the Projects red are nearly the same hue, so "overdue/어제" and "this is a project" read identically.
2. **No typographic hierarchy.** Everything is system `.body` at one weight. Sidebar section headers ("Projects") are *larger-looking* than the rows because of the icon+tint; board title "이사 준비" is a 17pt nav title floating in the toolbar; panel headers ("이 보드", "하위 보드") are grey body text. Nothing is a confident display size except the graph's huge generic large title.
3. **Wrong container idiom.** The side panel (`BoardPanel`) and iPhone sidebar use inset-grouped rounded slabs (Settings-app look). On a canvas tool this reads as a form, not a workspace, and the 16–20pt corner radii fight the 14pt cards and the capsule breadcrumb. Three different radii families on one screen.
4. **Canvas content is microscopic.** `ipad-1`/`iphone-2`: cards render at ~0.45× with 5–7pt text; 70% of the canvas is empty dots. Initial fit has no minimum readable scale. Card internals (kind label "문서" at 11×s, meta at 12×s) disappear first.
5. **Tasks screen renders blank** (`ipad-3`): no sidebar, no list, no empty state. Treat as a bug before styling.

**P1 — per screen**
- **Sidebar (iPad):** every board row carries the same `square.on.square` icon in category color — 13 identical icons that add zero information and push text right by 34pt. Section "+" buttons are permanently visible red, so the sidebar has 6 bright red glyphs. "비어 있음" under 잡무 wastes a row. Sync badge "iCloud 대기 중" is fine but lives in a `.bar` band that clashes with the floating glass sidebar.
- **Board header:** breadcrumb is a material capsule showing only the root category ("Projects") in red — the actual board name is in the toolbar, the path between is missing. Two places for one fact.
- **Toolbar:** 5 equal-weight icons (+, recenter, graph, panel, more). Recenter and local graph are rare actions given primary status. On iPhone that becomes back + "…" + a 5-icon capsule = 7 tap targets in the thumb-unreachable top.
- **Cards:** sticky pastels (`FFE58A`, `FFB8CB`, `BDEBB6`) are toy-like; sticky text uses `.rounded` design (Freeform cliché). Board/task/event cards share one grey `background.secondary` box with a tiny tinted icon — task vs sub-board vs event are distinguishable only by a 7pt glyph. Link card uses a tinted icon tile (generic). The 📝 emoji for notes is out of place. Connector arrows use filled triangle heads at `.secondary`, heavy relative to the cards. Resting shadow (0.08/r3) + 0.5pt border is double-encoding.
- **Panel:** quick-add field truncates its placeholder ("태스크 빠르게…") behind a two-icon segmented pill. "완료 보기" in accent red looks like an error. "하위 보드의 태스크·일정" and "하위 보드" list the same two boards twice.
- **Calendar (iPad):** month grid uses tinted pill chips truncated to 2 characters ("인터…", "주 3…") — unreadable. Today = filled red circle *and* pink column fill. Agenda rows repeat date ("오늘") and a 4-level breadcrumb in light grey — three lines per task.
- **Calendar (iPhone):** coloured dots below dates are the only event signal; three colours under "1" mean categories, not urgency.
- **Graph:** a default force layout with category-coloured dots, labels overlapping nodes ("이사 준비" label collides with the edge), huge empty margins, generic large title "그래프". Only one link edge is accent; the rest are near-invisible.
- **iPhone sidebar:** large title + three inset cards before the first board; the "+" per section and coloured icons repeat the iPad issues at bigger scale.

**P2:** status bar collides visually with the floating sidebar header ("보드" + two icons); `MarkdownText` heading sizes (×1.5/1.25/1.1) are too close together; selection outline (2pt accent) and resize handle (26pt accent circle with white arrows) are heavy for a minimalist canvas.

---

## 2. Concept — "Graphite"

Graphite treats the app as a drafting table: warm paper, graphite ink, and a single vermilion pencil for what matters *now*. Structure is carried by type, alignment and 1-pixel rules — never by fills, pills or colour-coding. Every element earns its ink: an icon appears only where it is faster than a word; colour appears only to mean *today, overdue, selected, or act here*. Density is tuned per device like a well-set book — tight and precise on Mac, generous on iPad, thumb-first on iPhone. The canvas is the hero; chrome recedes to hairlines and system glass.

**Rules of thumb**
- One accent. If two accent things compete on screen, one of them is wrong.
- Rules (hairlines) over boxes. Boxes over shadows. Shadows only while something is physically lifted.
- Latin labels in tracked caps; Hangul never uppercased (n/a), tracked lightly.
- Numbers are always `monospacedDigit()`.

---

## 3. Tokens

### 3.1 Color

Define as dynamic colors in `Theme.swift` (`enum Palette`), built with `UIColor { trait in … }` / `NSColor(name:dynamicProvider:)`. Use hex below exactly. Alpha-based tokens are given as hex + alpha so they composite correctly on any layer.

| Token | Light | Dark | Use |
|---|---|---|---|
| `paper` | `#F4F3EF` | `#121211` | Canvas, app background, calendar/task backgrounds |
| `paperDeep` | `#ECEBE6` | `#0B0B0A` | iPhone sidebar list background, sticky "shadow" edge, unplaced tray |
| `surface` | `#FFFFFF` | `#1B1B1A` | Cards, panel, sheets content |
| `raised` | `#FFFFFF` | `#242423` | Popovers, menus (custom), hover card on Mac |
| `fill` | `#000000` @ 5% | `#FFFFFF` @ 7% | Selected row, hover row, pressed |
| `fillStrong` | `#000000` @ 9% | `#FFFFFF` @ 12% | Selected row while focused (Mac key window) |
| `hairline` | `#000000` @ 10% | `#FFFFFF` @ 10% | Separators, card borders |
| `hairlineStrong` | `#000000` @ 22% | `#FFFFFF` @ 24% | Hovered card border, section top rule, calendar grid |
| `ink` | `#161616` | `#EDECE8` | Primary text, icons, graph nodes |
| `ink2` | `#5C5B57` | `#A3A29D` | Secondary text, meta |
| `ink3` | `#999893` | `#6D6C68` | Tertiary text, labels, placeholders, done items |
| `ink4` | `#C9C8C2` | `#43423F` | Disabled, out-of-month days, grid dots base |
| `accent` | `#D93B22` | `#FF6A4D` | Vermilion. Today, overdue, selection, primary action, focus ring |
| `accentWash` | `#D93B22` @ 10% | `#FF6A4D` @ 16% | Today cell tint, accent hover background (rare) |
| `onAccent` | `#FFFFFF` | `#1A0703` | Text/glyph on accent fill |

Contrast: `accent` on `paper` 5.5:1 (light), 6.5:1 (dark) — safe for 11pt text. `ink3` is for ≥12pt or non-essential text only.

**Semantic**
| Meaning | Treatment |
|---|---|
| **Today** | `accent` text for the date/"오늘"; in calendar, accent numeral + 2pt accent top rule on the cell |
| **Overdue** | `accent` meta text ("어제", "3일 지남"), plus a 4pt accent dot before the title in lists. Never a red fill. |
| **Done** | `ink3` title + strikethrough (`ink4` line), checkbox filled `ink3`. No green anywhere. |
| **Sync failed** | `accent`; succeeded = `ink3` (no green) |
| **Selection** | `accent` 1.5pt outline on canvas; `fill` background in lists (not accent wash) |

Set the asset-catalog `AccentColor` to the `accent` pair so system controls (toggles, segmented, links, focus) inherit it.

**Categories: monochrome.** Remove `BoardCategory.tint` from every call site. Categories are identified by a fixed **index** and **label** (Section 4.1) and, in the graph only, by node *form* (Section 4.9). Replace `tint` with:

```swift
var index: String { "0\(BoardCategory.allCases.firstIndex(of: self)! + 1)" } // 01…06
```

**Stickies** — muted paper tints. Keep `StickyColor` raw values (they are stored in `colorHex` in CloudKit; never change persisted data). Add a display mapping:

| Case (stored) | Light fill | Dark fill | Text |
|---|---|---|---|
| yellow `FFE58A` | `#F3E7B8` | `#3A3422` | `ink` light / `#EDE3C8` dark |
| pink `FFB8CB` | `#F0D9D6` | `#3A2828` | same rule |
| blue `AFD8FF` | `#D9E2EA` | `#232C34` | |
| green `BDEBB6` | `#DCE5D5` | `#26302A` | |
| purple `D9C7FF` | `#E2DCE8` | `#2C2833` | |
| orange `FFCB8E` | `#F1DDC6` | `#3A2E22` | |

Default new sticky = yellow. Any unknown hex → render as-is (backward compatible).

### 3.2 Typography

All chrome uses SF Pro (default design). SF Mono only for indices, counts in labels, URLs/hosts and file sizes. New York (`.serif`) is used for exactly one thing: the **document card's H1** and the **document editor's H1** — a quiet editorial touch.

**Dynamic Type.** `Font.system(size:)` does not scale, so implement a `Typo` role enum + modifier:

```swift
struct TypeRole { let size: CGFloat; let weight: Font.Weight; let design: Font.Design
                  let width: Font.Width?; let tracking: CGFloat; let lineSpacing: CGFloat
                  let textStyle: Font.TextStyle; let caps: Bool }
struct Typed: ViewModifier {
  let role: TypeRole
  @ScaledMetric var size: CGFloat
  init(_ r: TypeRole) { role = r; _size = ScaledMetric(wrappedValue: r.size, relativeTo: r.textStyle) }
  func body(content: Content) -> some View {
    content.font(.system(size: size, weight: role.weight, design: role.design).width(role.width ?? .standard))
      .tracking(role.tracking).lineSpacing(role.lineSpacing)
      .textCase(role.caps ? .uppercase : nil)
  }
}
```
`.typed(.label)` everywhere; `Typo.for(DeviceClass)` returns the table below. Clamp chrome with `.dynamicTypeSize(...DynamicTypeSize.accessibility3)` on the sidebar and toolbar only. **Canvas card text does not use Dynamic Type** (it is scaled by zoom `s`); instead the default zoom honours Dynamic Type (Section 4.4).

**Scale** (size pt / weight / tracking pt / lineSpacing pt / relativeTo):

| Role | Mac | iPad | iPhone | relativeTo |
|---|---|---|---|---|
| `display` — board title, collection title | 22 / semibold / −0.4 / 0 | 30 / semibold / −0.7 / 0 | 28 / semibold / −0.6 / 0 | `.largeTitle` |
| `title` — calendar month, inspector title, sheet title | 15 / semibold / −0.1 / 0 | 20 / semibold / −0.3 / 0 | 20 / semibold / −0.3 / 0 | `.title3` |
| `label` — section label, caps for Latin | 10 / semibold / +0.8 / 0, caps | 11 / semibold / +0.9 / 0, caps | 11 / semibold / +0.9 / 0, caps | `.caption2` |
| `index` — SF Mono category index & counts in labels | 10 / medium / 0 | 11 / medium / 0 | 11 / medium / 0 | `.caption2` |
| `row` — sidebar/list primary | 13 / regular / 0 / 2 | 17 / regular / −0.2 / 3 | 17 / regular / −0.2 / 3 | `.body` |
| `rowStrong` — selected row, task title | 13 / medium | 17 / medium | 17 / medium | `.body` |
| `meta` — due date, path, secondary | 11 / regular / 0 / 1 | 13 / regular / 0 / 2 | 13 / regular / 0 / 2 | `.footnote` |
| `caption` — sync, hints, empty-state line | 10 / regular | 12 / regular | 12 / regular | `.caption` |
| `numeral` — calendar day number | 12 / medium, monospacedDigit | 15 / medium, mDigit | 16 / regular, mDigit | `.callout` |
| `numeralDisplay` — agenda date "1" | 34 / light / −1.0, mDigit | 48 / light / −1.5 | 44 / light / −1.4 | `.largeTitle` |
| `button` | 13 / medium | 15 / medium | 17 / medium | `.body` |

Hangul: apply negative tracking only to `display` and `numeralDisplay`; `label` tracking is +0.9 for Latin and +0.3 for Hangul strings (detect: `string.unicodeScalars.contains { $0.properties.isIdeographic || (0xAC00...0xD7A3).contains($0.value) }`).

**Canvas card type** (canvas points, multiply by `s`; same on all devices):

| Role | Spec |
|---|---|
| card kind label | SF Pro 9.5 semibold, tracking +0.8, caps, `ink3` |
| card title | 15 semibold, tracking −0.1, lineSpacing 2 |
| card body | 13 regular, lineSpacing 4 |
| card meta | 11 regular, monospacedDigit, `ink2` (overdue → `accent`) |
| sticky text | 15 regular (drop `.rounded`), lineSpacing 4 |
| free text (`.text`) | 26 semibold, tracking −0.5 |
| doc H1 | New York 20 semibold; H2 15 semibold SF; H3 13 semibold caps-free `ink2` |
| link host / file size | SF Mono 10 regular, `ink3` |

### 3.3 Spacing, radii, lines

Base unit **4pt**. Every padding/gap is a multiple of 4 (2pt allowed only inside text stacks).

| Token | Mac | iPad | iPhone |
|---|---|---|---|
| `s1` | 4 | 4 | 4 |
| `s2` | 8 | 8 | 8 |
| `s3` | 12 | 12 | 12 |
| `s4` | 16 | 20 | 16 |
| `s5` | 24 | 32 | 24 |
| `s6` | 32 | 48 | 32 |
| screen margin (content inset) | 24 | 32 | 20 |
| sidebar row height | 24 | 40 | 44 |
| list row min height (tasks, panel) | 28 | 48 | 52 |
| sidebar width | 232 | 300 (system) | full |
| inspector width (min/ideal/max) | 260/280/360 | 300/340/420 | sheet |
| min hit target | 22 | 44 | 44 |
| default card size (canvas pt) | 240×152 | 240×152 | 240×152 (one canvas, one size) |
| `Metrics.rowVerticalPadding` | 4 | 10 | 12 |

Radii (all `.continuous`): card **6**, image card **4**, sticky **2**, row selection **6** (Mac) / **10** (iPad/iPhone), buttons/text fields **8**, calendar chip **3**, checkbox circle, popover/sheet = system. Remove all `Capsule()` from content (keep only system glass toolbars).

Hairlines: `1 / displayScale` (true pixel) for separators and card borders — read `@Environment(\.displayScale)`. Emphasis rule: 1pt `hairlineStrong`. Selection: 1.5pt `accent`, drawn **outside** the card at 2pt offset. Never 0.5pt "points" — use the pixel value.

Elevation (flat by default):
| Level | Use | Shadow |
|---|---|---|
| 0 | cards at rest, rows, panel | none |
| 1 | Mac hover on card | none — border → `hairlineStrong` |
| 2 | card while dragging / resizing | `black @ 12%`, radius 24, y 8 (dark: `black @ 50%`) + scale 1.015 |
| 3 | custom floating panels (graph detail card) | `black @ 10%`, radius 32, y 12, plus `hairline` border |

Materials: system glass/`.bar` only for chrome that floats *over* the canvas (navigation/toolbar, Pencil palette, the graph detail card). Never use `.regularMaterial` on content (breadcrumb capsule, tray, unplaced chips — remove). The sidebar keeps the system sidebar material (Mac vibrancy, iPad floating glass); its *contents* follow this spec.

### 3.4 Iconography

- SF Symbols, `.symbolRenderingMode(.monochrome)`, weight matches adjacent text (`regular` next to row text, `medium` in toolbar), `imageScale(.medium)` in toolbars, `.small` in rows. Colour = `ink2` (rows), `ink` (toolbar), `accent` only for the primary toolbar action when it is "active" (e.g. connecting).
- **Drop icons** from: board rows in sidebar, sub-board rows in panel, category headers, task-list category headers, breadcrumb, card kind labels, document/link/file/shortcut card headers (use text labels), the 📝 emoji (replace with `text.alignleft` 10pt `ink3` after title).
- **Keep icons** for: the three destinations (태스크 `checklist`, 캘린더 `calendar`, 그래프 `point.3.connected.trianglepath.dotted`), toolbar actions, checkboxes, `repeat` (10pt `ink3`), `bell` (10pt `ink3`, after `repeat`, only while an alarm will still ring), context menus, move sheet.
- Category symbols (menus/move sheet only, monochrome): projects `flag`, areas `circle.grid.2x2`, resources `books.vertical`, archives `archivebox`, worries `cloud`, chores `tray`.
- Checkbox: custom `Circle` not SF symbol — 16pt (Mac) / 22pt (iPad, iPhone) diameter, stroke 1.25pt `ink3`; done = filled `ink3` with `checkmark` 9/12pt bold in `surface`; overdue unchecked = stroke `accent`.

### 3.5 Motion

| Name | Value | Used for |
|---|---|---|
| `standard` | `.spring(response: 0.32, dampingFraction: 0.88)` | panel/inspector open, tray open, sidebar disclosure, selection outline appear |
| `quick` | `.spring(response: 0.20, dampingFraction: 0.92)` | checkbox fill, hover border, row selection |
| `lift` | `.spring(response: 0.24, dampingFraction: 0.80)` | card pick-up/drop (shadow + 1.015 scale) |
| `zoom` | `.spring(response: 0.45, dampingFraction: 0.90)` | recenter / zoom-to-fit, jump to card from search |

Animate: selection outline (opacity), checkbox (fill + symbol `contentTransition(.symbolEffect(.replace))`), card lift, panel slide, task completion (title fades to `ink3` 0.2s, row removed after 0.6s delay when "완료 숨기기"), calendar month change (crossfade 0.18s, no slide).
Do **not** animate: canvas pan/zoom gestures (direct), dot grid, text, sidebar selection highlight (instant), graph simulation on first appear (run 120 ticks off-screen, then show static; animate only on drag). No bounce anywhere (damping ≥ 0.8). With Reduce Motion: replace springs with `.easeOut(duration: 0.12)` opacity only.

---

## 4. Components

### 4.1 Sidebar (`Views/Sidebar.swift`)
Structure unchanged: destinations section, then six category sections.

- **Destinations**: icon + label, `row` type, icon `ink2` 15/17pt frame width 20 (Mac) / 28 (touch). Count (태스크) right-aligned, `index` type (SF Mono), `ink3`; if any overdue, show count in `accent`. After this section a `s4` gap and a full-width `hairline`.
- **Category header**: one line: `01` (`index`, `ink3`) + `s2` gap + `PROJECTS` (`label`, `ink2`); chores shows `06  잡무` (Hangul tracking rule). Header top padding `s5`, bottom `s1`. **"+" button hidden until hover** (Mac/iPad pointer) — 12pt `plus` `ink3`, `accent` on hover. On iPhone and touch iPad without pointer: no per-section "+"; new board via toolbar `square.and.pencil` which opens a category menu (Menu with the six categories).
- **Board row**: text only, no icon. Leading inset aligns with destination labels (Mac 28pt, iPad 40pt). Nested children indent **12pt (Mac) / 16pt (touch)** per level with a 1px `hairline` vertical guide at the parent's text x. Disclosure chevron: system, but colour `ink3`, 9pt. Untitled board: `ink3` "제목 없음".
- **Empty category**: omit the "비어 있음" row; show header only, with `ink4` header text.
- **Selection**: `fill` (Mac: `fillStrong` when window key) rounded 6/10pt, text → `rowStrong` `ink`. No accent colour, no tinted icon. Use `.listRowBackground` / custom selection on iOS; on Mac `List(selection:)` native but `.tint(Palette.fillStrong)` is not possible — use `.listStyle(.sidebar)` + `.accentColor`-independent: set `.tint(Palette.ink)` so the native highlight is graphite.
- **Drop target highlight**: 1.5pt `accent` outline on the row, radius 6.
- **Sync status** (bottom): no `.bar` band. A single line in `caption` `ink3`: `icloud` 11pt + "동기화됨 · 9:41" ; failed → `accent`. Padding `s4` horizontal, `s3` vertical; 1px `hairline` above.

### 4.2 Toolbar / navigation chrome (`BoardCanvasScreen.toolbar`, `RootView`)
- Board screen items (left→right, trailing group): **`+` add menu** (primary, `plus` medium), **panel toggle** (`sidebar.right`). Everything else — 다시 가운데로 (recenter, ⌘0), 로컬 그래프 (⌘⇧G), 이동, 삭제 — goes in the **`ellipsis`** menu. iPad/Mac: 3 items. iPhone: 2 (`+`, `ellipsis`; panel opens from the `ellipsis` menu or the bottom "일정" button, see 5.3).
- No principal title in the toolbar; the title lives on the canvas (4.3). Mac: `navigationTitle(board.displayTitle)` + `navigationSubtitle(path)` for the window title only, `.toolbar(removing: .title)` is *not* used — Mac window titles are native and valuable.
- Calendar: `‹  오늘  ›` stays, `오늘` as a text button in `button` type; filter + add trailing. Tasks: segmented control 전체/오늘/이번 주/기한 지남 stays, `.controlSize(.small)` on Mac.
- Connecting state: replace the header label with a toolbar-adjacent banner: `accent` 1pt underline under the canvas title area with text "‘X’에서 이을 카드를 누르세요" in `meta` `accent` + "취소" text button `ink2`.

### 4.3 Board title & breadcrumb (`BoardCanvasScreen.header`, `Breadcrumb`)
Top-left of the canvas, fixed (not scrolling), at screen margin (24/32/20) and `s3` below the toolbar:
```
PROJECTS / 이사 준비 / 업체 비교          ← label type, ink3; each segment a button; separator "/" ink4 with s2 spaces
업체 비교                                 ← display type, ink; tap = rename (inline TextField)
마감 12.13 일 · 태스크 3 · 하위 보드 2       ← meta, ink2 (only for task/event boards: date; always counts)
```
Background: none. To keep it legible over cards, put a `paper` rectangle behind the block with a 24pt bottom fade (`LinearGradient(paper → paper@0)`), width = text width + 24. Truncate path from the middle on iPhone (`PROJECTS / … / 업체 비교`). Remove the material capsule.

### 4.4 Canvas background & viewport (`CardLayer.DotGrid`, `CanvasViewport`)
- Fill `paper`.
- **Minor dots**: every 24 canvas pt, 1.0pt diameter (×min(zoom,1.25)), `ink` @ 9% light / `ink` @ 11% dark. Hidden when on-screen spacing < 10pt.
- **Major crosses**: every 96 canvas pt, a "+" of 5pt arms, 1px stroke, `ink` @ 18%. Always visible ≥ zoom 0.25.
- Origin (0,0): a 9pt cross, `ink` @ 30% — subtle "registration mark".
- **Default zoom / fit**: zoom-to-fit content but clamp so card title text is ≥ 12pt on screen: min fit zoom = 0.8 (iPhone), 0.9 (iPad), 1.0 (Mac), multiplied by `UIFontMetrics.default.scaledValue(for: 1)` to honour Dynamic Type. If content doesn't fit at that zoom, centre on the most recently edited card instead.
- **Connectors** (arrows): 1pt `ink2` stroke (selected: 1.5pt `accent`), round caps; arrowhead = open chevron, 7pt arms at 28°, same stroke. No filled triangles.

### 4.5 Cards (`Canvas/CardContent.swift`, `CardLayer.swift`)
All in canvas points × `s`. Common `CardSurface`: fill `surface`, border pixel `hairline`, radius 6, padding **14** (16 for document), no resting shadow (delete line 88's rest shadow; keep only lift).

| Kind | Layout |
|---|---|
| **Sticky** | fill = sticky display tint, no border, radius 2, padding 14, sticky text style. Bottom-right 10×10 "fold": a triangle of `paperDeep` @ 60% — subtle paper cue, nothing else. Placeholder "두 번 눌러 쓰기" `ink` @ 35%. |
| **Text** | No chrome. Free-text style 26/semibold/−0.5, `ink`. Selection draws the outline around text bounds. |
| **Document** | Kind label `DOC` top (label style) → `s2` → title as New York H1 → 1px `hairline` full-bleed rule with 10pt vertical margin → markdown body 13/lineSpacing 4. Checklist: 11pt square, 1pt `ink3` stroke, radius 2; done = `ink3` fill + strike. Quote: 2pt `ink4` left rule. Fade the bottom 24pt into `surface` when truncated. |
| **Link** | Kind label = host in SF Mono 10 `ink3` (e.g. `www.gov.kr`) + trailing `arrow.up.right` 9pt `ink3`. Title card-title style, 2 lines max. If OG image exists (future) show it top, 4pt radius. No tinted icon tile. |
| **Image** | Image fills, radius 4, pixel `hairline` overlay border (needed for white images on paper and in dark mode). Missing image: `paperDeep` fill + `photo` 20pt `ink4` centred. |
| **File** | Kind label = extension caps (`PDF`); title = file name (card title, middle-truncated); meta = size SF Mono 10. No big doc glyph. |
| **Shortcut** | Transparent fill, **1pt dashed** border `hairlineStrong` (dash 4, gap 3), radius 6. Kind label `바로가기 →` ; title = target title; meta = target path. Dashed = alias, everywhere. |
| **Sub-board** | `CardSurface` + a "stack" cue: a second 1px `hairline` rounded rect offset (+4, +4) behind the card, filled `surface`. Title card-title; footer meta: `보드 3 · 태스크 2` (SF Pro meta, digits monospaced), `ink3`. No icon. |
| **Task** | Checkbox (14pt canvas, 1.25 stroke) aligned to title first baseline, `s2` gap, title 14 medium. Meta row below (indent to title): `12.02 수` / `오늘 19:00` / overdue `어제` in `accent`; `repeat` glyph if recurring; `bell` if an alarm will ring; `text.alignleft` if has notes. Done: title `ink3` + strike, card border stays. Default size 240×64. |
| **Event** | Left date block 40pt wide: day numeral 22 light monospaced + weekday label (label style) below; a 1px vertical `hairline` divider; right: title + time meta. Today's events: numeral and divider in `accent`. Default 240×72. |
| **Handwriting** (PencilKit layer) | Not a card. Default tool: pen, colour `ink` (dynamic: PencilKit inverts in dark, keep `.black` base so it maps). Order palette swatches: ink, ink2, accent, and the six sticky dark tones. Hide our UI chrome while the tool picker is visible on iPhone. |

**States**
- **Hover** (Mac pointer, iPad pointer): border → `hairlineStrong`, `quick` animation. iPad: `.hoverEffect(.highlight)` **off** for cards (it scales/tints); use `onHover`/`onContinuousHover` with the border change. Cursor: `.pointerStyle(.grabIdle)` on Mac.
- **Selected**: outline 1.5pt `accent` at 2pt outside; resize handle = 8×8 `surface` square with 1.5pt `accent` border at bottom-right corner (hit area stays `minHitTarget`). Remove the 26pt accent circle.
- **Connect target**: 1.5pt dashed `accent` outline.
- **Editing**: outline 1.5pt `ink` (not accent), text caret = `accent`.
- **Dragging**: Level 2 shadow, scale 1.015.
- **Unplaced tray** (`bottomBar`): a text button bottom-centre: `미배치 1` in `meta` `ink2` with a 1px `hairline` top rule spanning 160pt above it — no capsule. Expanded: a `surface` strip, radius 8, pixel border, holding cards as 160×40 mini-rows (title + kind label), horizontally scrolling.

### 4.6 Side panel (`Panel/BoardPanel.swift`, `ScheduleRow.swift`, `ScheduleInspector.swift`)
`List` with `.listStyle(.plain)`, background `surface`, separated from canvas by the system inspector divider (pixel `hairline`). No inset groups.

- **Quick add** at top: a single line `TextField` "태스크 추가" (`row`), `s4` horizontal padding, height = list row min, with a pixel `hairline` beneath. Leading: a two-state text toggle `태스크 | 일정` in `meta` — active `ink` medium, inactive `ink3`, separated by `ink4` "|". Return = add. No pill.
- **Section headers**: `label` style, `ink3`, top padding `s5`, bottom `s2`; a 1pt `hairlineStrong` rule **above** the label spanning the panel width (Swiss section rule). Trailing in "이 보드": text button `완료 보기` in `meta` `ink2` (not accent).
- **Schedule row**: checkbox (or 8pt `ink` square for events), title `row`, meta below in `meta` — date (overdue `accent`), recurring glyph, notes glyph. Separators: pixel `hairline`, inset to title x. Selected: `fill` background.
- **"하위 보드의 태스크·일정"**: merge with "하위 보드" into one section **하위 보드**: each row = board title + right count (SF Mono `index`, `ink3`) + chevron `ink4`; expanding shows its tasks indented 16pt. Removes the duplicate list.
- **Backlinks**: section `연결됨`; rows title + path in `meta` `ink3`.
- **Inspector (미리보기)** at top when a task/event is selected: title `title` type, then a key/value grid (Mac: 2 columns label 72pt wide; touch: stacked) — labels in `label` style `ink3` (`마감`, `반복`, `알림`, `위치`), values `row`. **알림**: one row per alarm (`bell` 11pt `ink3` + offset text `ink`, whole-day alarms add a compact time picker, trailing `xmark` 10pt `ink3`); the row label's trailing text menu reads `없음` / `추가` in `ink2`. If the device denied notifications: `meta` line in `accent` + text button `설정 열기`. Notes preview 3 lines `meta`. Bottom actions as text buttons: `보드 열기` (`accent`), `이동…`, `삭제` (`ink2`, destructive confirm). 1pt `hairlineStrong` below the inspector.

### 4.7 Task list (`Collections/TaskListView.swift`)
Background `paper`; content column max width **720pt** centred on Mac/iPad (Swiss measure), full width on iPhone.
- **Top**: `display` "태스크" + `meta` summary right-aligned on the same baseline: `오늘 3 · 지남 1` (the overdue number in `accent`). Then segmented filter, then quick-add row (same as panel).
- **Group headers** (per category): 1pt `hairlineStrong` rule, then `01  PROJECTS` + right count `3` (`index`). Top padding `s5`.
- **Path rows** (boards on the way to a task): `meta` `ink3`, indent 16pt × depth, no icon, not selectable — reads like a breadcrumb sub-head: `이사 준비 / 업체 비교`. Collapse consecutive path rows into one slash-joined line.
- **Task row**: `[checkbox] Title ............ 12.02 수` — date right-aligned in a fixed 72pt (touch) / 56pt (Mac) column, `meta` monospaced digits; today → `오늘` `accent`; overdue → `어제`/`3일 지남` `accent` + 4pt accent dot left of the checkbox (in the gutter, so titles stay aligned). Recurring glyph after title. Pixel separators inset to title.
- **Empty**: text-only (4.11).
- Fix the blank render seen in `ipad-3` before styling.

### 4.8 Calendar (`Collections/CalendarView.swift`)
- **Header**: month as `display` "12월" + `title` "2026" in `ink3` on same baseline. Weekday row: `label` style `ink3`, left-aligned in cells (Mac/iPad), centred (iPhone). Sunday label `ink2` — no red.
- **Grid**: cells separated by pixel `hairline` vertical and 1pt `hairlineStrong` horizontal week rules (Swiss timetable). No cell fill, no rounded cells.
- **Day number**: `numeral`, **top-left** aligned with 6pt inset (iPad/Mac); centred on iPhone. Out-of-month `ink4`. Weekend same as weekday.
- **Today**: numeral `accent` semibold + 2pt `accent` rule across the top edge of the cell. No filled circle.
- **Selected day**: `fill` background. Today+selected: both.
- **Event chips** (iPad/Mac, non-compact): no pill fill. Each item one line, `caption` (Mac 10 / iPad 12): events = 2pt `ink` left bar + title; tasks = 6pt circle outline + title; done = `ink3` strike; overdue task = circle `accent`; external calendar events = `ink3` text with 2pt `ink4` bar. Truncate by tail but show ≥ 6 characters — chip width is full cell width minus 8. Max 3, then `+2` in `index` `ink3`.
- **Compact (iPhone)**: under the numeral, up to 3 **2pt-tall bars** (6pt wide, gap 2) — `ink` for own items, `ink4` external, `accent` if any overdue that day. No category colours.
- **Agenda** (right pane on iPad/Mac, below on iPhone): header = `numeralDisplay` "1" + stacked `label` `DEC` / `title` "화요일" beside it. Rows as task rows (4.7) with time column instead of date ("19:00", "종일"). Path shown only on hover/selection (Mac/iPad) or as one `meta` `ink3` line on iPhone — never 3 lines.

### 4.9 Graph (`Graph/GraphView.swift`)
- Background `paper` with the canvas dot grid (minor dots only).
- **Nodes** by category *form*, all `ink`-based: projects = filled `ink`; areas = filled `ink2`; resources = 1.5pt ring `ink`; archives = 1px ring `ink4`; worries = filled `ink3`; chores = filled `ink4`. Radius: 3 + 1.5×√degree, clamp 3…12. Task nodes: square of same area; event nodes: diamond.
- **Focus/selected node**: filled `accent`, 3pt `paper` halo ring. Neighbours full opacity, others 35%.
- **Edges**: hierarchy = pixel `ink` @ 14%; `[[link]]` = 1pt `ink` @ 55%; links touching the focus node = 1pt `accent`.
- **Labels**: `caption` (Mac 10 / iPad 12 / iPhone 11), `ink2`, placed to the right of the node (offset r+4, vertically centred), with a `paper` background padding 2 so edges don't strike through. Show labels for degree ≥ 2 or focus/neighbours at zoom < 1; all at zoom ≥ 1.
- Title: replace the large title with the standard `display` header at screen margin and a legend line in `meta` `ink3`: `● 프로젝트  ● 영역  ○ 자료  ◦ 보관` (actual glyph shapes).
- Detail card on tap: Level 3 floating panel, radius 10, `raised`, width 320 — title `title`, path `meta`, actions as text buttons.
- Controls: filter + pause stay in toolbar; pause icon `pause` → once settled, hide pause and show `arrow.clockwise` "다시 배치".

### 4.10 Search (`Search/SearchResultsView.swift`)
Plain list on `paper`, column max 720. Row: kind label (`BOARD`, `TASK`, `DOC`, `LINK`, `손글씨`) `label` `ink3` above title (`rowStrong`); snippet `meta` `ink2` 2 lines with matches in `ink` semibold + 1pt `accent` underline (`.underline(color:)`), no yellow highlight; path `index`-sized SF Pro `ink3` with `/` separators. Group headers by kind with the section rule. Keyboard: ↑↓ moves `fill` selection, ⏎ opens (Mac/iPad keyboard).

### 4.11 Empty states
Never `ContentUnavailableView` with a big symbol. Text only, left-aligned at the content column start, `s6` from top:
- line 1 `title` `ink2`: "오늘 할 일이 없어요"
- line 2 `meta` `ink3`: "보드 캔버스나 위 칸에서 태스크를 만들 수 있어요."
- optional text button `button` `accent`: "새 태스크".
Empty canvas: centred `meta` `ink3` "두 번 눌러 쓰기 · ⌘V 붙여넣기" at the origin cross, disappears after first card.

### 4.12 Sheets, menus, buttons, fields
- Sheets (Move, Document editor): system sheet; content background `surface`; title `title` left-aligned (not centred), `s4` padding; `.presentationDetents([.medium, .large])` on iPhone; `.presentationCornerRadius` default.
- Move sheet: tree list like the sidebar (text rows, category headers with index). Current location row shows `현재` in `meta` `ink3`.
- Menus/context menus: system. Order: primary actions, Divider, 이동…, Divider, 삭제 (destructive). Icons monochrome (system default).
- **Buttons**: (a) *Text button* — default everywhere in content; `button` type, `ink` or `accent` for the single primary per view. (b) *Bordered* — only in sheets' footers: 1px `hairlineStrong`, radius 8, height 32 (Mac 24), `ink`. (c) *Prominent* — `accent` fill, `onAccent` text, radius 8, used max once per screen (e.g. "추가" in a sheet). No capsule buttons.
- **Text fields** in content: no box; pixel `hairline` underline that becomes 1pt `ink` when focused. Placeholder `ink3`.
- **Toggles/segmented**: system, tinted by `AccentColor`.

---

## 5. Per-device notes

### 5.1 Mac
- Density: Mac column of every table. Sidebar rows 24pt, list rows 28pt, toolbar `.controlSize(.small)` for segmented/date controls.
- Window: unified toolbar (`.windowToolbarStyle(.unified(showsTitle: true))`), minimum window 900×600; inspector default visible ≥ 1200pt width.
- Hover everywhere: rows `fill` on hover; cards border strengthen; sidebar section "+" reveal; graph node hover shows label + neighbours.
- Keyboard: ⌘N new board, ⌘⇧N new task (quick add focus), ⌘0 recenter, ⌘1/2/3 destinations, ⌘⌥S toggle sidebar, ⌘⌥I toggle panel, ⌘F search, Delete removes selected card. Focus ring = system (accent).
- Right-click = context menu identical to touch long-press.
- Canvas pinch/scroll: two-finger scroll pans, ⌘-scroll / pinch zooms.

### 5.2 iPad
- Keep the system floating glass sidebar; content per 4.1 at iPad sizes. When the sidebar overlaps the canvas, the canvas title (4.3) shifts right to stay clear (use `ChromeLayout.shared.sidebar`).
- Pointer: `.hoverEffect(.highlight)` on rows/toolbar only; cards use border hover. Pointer over card resize handle → `.pointerStyle(.frameResize(position: .bottomTrailing))` (iPadOS 26) else default.
- Pencil: Pencil touches draw, fingers pan (`PKCanvasView.drawingPolicy = .pencilOnly` when a Pencil has been seen). Double-tap Pencil = eraser toggle (system). Pencil hover (M2/Pro) shows a 1px `ink3` reticle; no custom cursor.
- Stage Manager / narrow widths: below 700pt width, behave like iPhone layout for panel (sheet) and calendar (compact).
- Keyboard shortcuts as Mac.

### 5.3 iPhone
- Sidebar root: `.listStyle(.plain)` on `paper` (not inset-grouped), `display` "보드" as the large title (use `.toolbarTitleDisplayMode(.inlineLarge)` on iOS 26 or a custom header), row height 44, separators pixel `hairline` inset to text. Category headers per 4.1. Search stays in the bottom toolbar (system).
- Board screen: top = back + `ellipsis` only (`+` moves to bottom). **Bottom bar** (thumb zone), 52pt, transparent over canvas with system glass: leading `일정 3` text button (opens panel as sheet, `.medium`/`.large` detents), centre `미배치 1` (if any), trailing `+` add (primary, 44pt). Canvas title (4.3) in compact form: path line + `display` 28.
- Default card zoom per 4.4 (≥0.8). Double-tap empty canvas = new sticky at point; long-press = context menu.
- Calendar: compact grid (4.8) occupying the top; agenda below with `numeralDisplay` header; swipe left/right on grid changes month.
- Respect one-hand reach: no primary action in the top 120pt except back.

---

## 6. Dark mode

- Dark is "graphite on carbon", not pure black: `paper` `#121211`, cards `#1B1B1A`. Never `#000000` backgrounds (current dark screenshot is pure black + grey cards — too harsh).
- Hairlines carry structure in dark; keep `hairline` at white 10% and card borders always on (in light the border is quiet; in dark it is essential).
- Sticky dark tints (3.1) with light text — never pastel stickies on dark (current yellow/pink glare).
- Images: overlay a pixel `hairline` border and no dimming.
- Accent shifts to `#FF6A4D` to keep perceived weight; `onAccent` becomes near-black.
- Dot grid opacity slightly higher (11%) because dots on dark lose visibility.
- Shadows: only Level 2/3, black 50%, plus border — shadows alone don't read on dark.
- PencilKit: keep strokes stored as dark ink; PencilKit's automatic inversion handles display. Our default pen colour must be `.black` (not dynamic) so stored data is stable.

---

## 7. Implementation plan (ordered by impact)

1. **Tokens** — `App/Sources/DesignSystem/Theme.swift`: add `Palette` (dynamic colours), `Typo` + `.typed(_:)` modifier with per-device table, extend `Metrics` with the spacing/height/radius table (3.3), `Motion` constants, pixel-hairline helper (`Hairline` shape using `displayScale`). Replace `BoardCategory.tint` with `index`; keep `symbol` (update areas/worries symbols). Set `AccentColor` in the asset catalog. *Everything else depends on this.*
2. **Canvas cards** — `Canvas/CardContent.swift`: new `CardSurface` (no shadow, pixel border, radius 6, padding 14), per-kind layouts (4.5), sticky display mapping (`StickyColor.displayColor(for:scheme)` in `Canvas/CanvasViewport.swift`, keeping raw values), `MarkdownText` heading scale (NY 20 / 15 / 13). `Canvas/CardLayer.swift`: remove rest shadow, new selection outline/handle, hover state, lift animation, open-chevron arrowheads, `DotGrid` minor/major/origin marks.
3. **Board header & chrome** — `Canvas/BoardCanvasScreen.swift`: canvas title block (4.3) replacing the capsule breadcrumb; toolbar reduced to `+`, panel, `ellipsis`; iPhone bottom bar; text-only tray; default fit zoom clamp (also `Canvas/CanvasViewport.swift`).
4. **Sidebar** — `Views/Sidebar.swift`: icon-free board rows, indexed category headers, hover-only "+", selection fill, empty-category handling, sync line. `Views/RootView.swift`: `.tint(Palette.ink)` for sidebar, iPhone plain list, Mac window toolbar style, keyboard shortcuts.
5. **Side panel** — `Panel/BoardPanel.swift`, `Panel/ScheduleRow.swift`, `Panel/ScheduleInspector.swift`: plain list, section rules, quick-add field, merged sub-board section, inspector grid, shared `Checkbox` component (put in `DesignSystem/`).
6. **Task list** — `Collections/TaskListView.swift`: fix blank render, header with summary, collapsed path rows, date column, overdue gutter dot, max-width column.
7. **Calendar** — `Collections/CalendarView.swift`: Swiss grid, top-left numerals, today rule, line-style chips, compact bars, agenda header.
8. **Graph** — `Graph/GraphView.swift`: monochrome node forms, accent focus, label placement/background, legend, detail card, pre-settled layout.
9. **Search & empty states & sheets** — `Search/SearchResultsView.swift`, `Views/MoveSheet.swift`, `Canvas/DocumentEditor.swift` (NY H1, text-field underline), replace `ContentUnavailableView` usages.
10. **Pencil defaults** — `Canvas/DrawingSurface.swift`: default `PKInkingTool(.pen, color: .black, width: 2)`, pencil-only drawing policy after first Pencil touch.
11. **QA pass** per device × light/dark × Dynamic Type (xSmall, Large, AX3): verify card zoom clamp, sidebar truncation, calendar chip legibility, and that no `tint`/`Color.red`/`.orange`/`.green` literals remain (`grep -rn "tint\|Color\.\(red\|green\|orange\|blue\|indigo\)" App/Sources`).
