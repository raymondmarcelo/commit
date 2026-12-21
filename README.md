# Commit

A local, native macOS weekly planner built with Swift, SwiftUI, and SwiftData. The schedule is the main surface: soft event colors, a quiet calendar grid, fixed day headers, and a compact Time Debt sidebar.

![Commit's weekly view with sample data](docs/week.png)

## Run

Requires macOS 14+ and Swift 6.0+ (tested here with Swift 6.1.2, Apple Silicon). No third-party packages, network services, or Xcode project generator.

```sh
./scripts/build-app.sh
open dist/Commit.app
```

For an optimized build, run `./scripts/build-app.sh release`. Open `Package.swift` in Xcode to work on the app there, or use the included scripts with Command Line Tools. The generated `.app` is locally ad-hoc signed; distribution would require your Developer ID and notarization.

Normal launches contain **no example schedule**. For UI review, quit Commit and use:

```sh
open dist/Commit.app --args --preview
```

Preview mode uses a separate temporary `CommitPreview` store with fictional fixtures. Quit and launch without `--preview` to return to your own planner. `COMMIT_DATA_DIR` also overrides the storage directory for development.

## The daily loop

1. Click empty calendar space to add a block, or drag out a time range. Choose Work or any category with tracking enabled.
2. Start from the **timer bar** across the top, Toggl-style. Click it to type what you're working on or pick from **Scheduled now**, **Time debt**, **Previously tracked**, or a **Category** (and subgoal). Press ▶ with nothing typed to use the defaults: the block scheduled right now, or a new entry in the default category (the first category that tracks time).
3. Pause, resume, or stop from the same bar. Clicking the running entry switches straight to something else. Actual recorded work drains the block's fill.
4. After a planned work placement ends, its unfinished commitment appears in **Time Debt**, including blocks with zero recorded time.
5. Drag debt into a free future slot. Green-tinted space is available; occupied events dim and invalid previews turn red. Start times snap to 15 minutes; the debt's exact remaining duration is preserved.
6. Right-click debt and choose **Split & Schedule** to reserve only part. All segments share the original commitment. Reservations remain visibly outstanding until actual work completes them.

Click blocks to edit title, subtitle, category, date, start/end, notes, and location. Drag the body to move across times/days; drag its bottom handle to resize. Right-click for duplication, deletion, timer start, or ending a recurring series. Deleting a block removes its recorded sessions and accounting data; other linked placements retain their recorded work. Once a commitment has recorded work, skipped time, or rescheduled segments, placement edits preserve its original budget.

The right sidebar includes a per-project to-do list. Add tasks for today, check them off, or right-click to delete. **Today** shows only today’s tasks; **All** includes every date. Today follows the current day across midnight without deleting older tasks. The filter is saved and is also available in the More menu. Categories now live in a collapsible section beneath Projects.

The categories editor supports creation, renaming, arbitrary colors, deletion, and tracking behavior. Tracking changes apply to newly created blocks; existing work records survive category changes. Search dims unmatched blocks without hiding occupied time.

**Goals:** each project can have one active goal per category. Use **＋** in the sidebar's Goals section (above Time Debt) to choose a category, total hours, deadline, and workdays; click a goal to edit it. The recommended pace is remaining hours ÷ remaining workdays. An optional planned pace changes only the projected finish, with an explicit “Move deadline to …” action. New blocks in that category are assigned to the goal automatically (no picker), and only recorded timer work advances it: normal, recurring, unscheduled timer-bar entries, rescheduled, debt payments, and overtime all count because they share the block's commitment. Scheduling alone never reduces a goal. A goal completes automatically at its target, stays in history, and stops receiving new blocks. **Progress → Goals** shows the selected goal's board, pace, projected finish, scheduled hours, hours still to schedule, related Time Debt, and status (on pace, behind, overdue, completed). **Progress → Activity** keeps the scheduled-time analytics.

Keyboard shortcuts: **⌘N** new block, **⌘T** this week, **⇧⌘S** open the timer bar's chooser (↑/↓ and ↩ inside it), **⇧⌘P** pause/resume, **Esc** cancel debt placement. Native start reminders are opt-in under the toolbar's More menu.

For fast visual testing, open the toolbar's More menu and enable **Developer Mode**, then open **Developer Controls**. It can create a 2-hour drain-test block, run new sessions at 60×, 300×, or 900× speed, credit an active session instantly, complete it, release its remainder into Time Debt, and remove completed drain-test data afterward. At 60× the demo drains in about two minutes; at 300× it drains in about 24 seconds. Simulated speed is stored on the individual test session and is clearly labeled in the active timer; ordinary sessions remain at 1×.

## Data and accounting

- `ScheduleEvent`: visual placement, category ID, optional color override, notes, location, recurrence identity, and optional commitment ID.
- `WorkCommitment`: original budget, skipped time, title, original deadline, and explicit release to debt when a placement is deleted.
- `WorkSession`: commitment/event IDs, start, current running segment start, pause, end, and accumulated active seconds.
- `Category`: editable name, color, order, and tracking flag.
- `RecurrenceRule`: calendar-based frequency, end date, template fields, and occurrence keys that prevent deleted/edited instances from reappearing.
- `PlannerSettings`: per-store initialization state, so deleting every category doesn't reseed them on restart.

Time Debt is a derived view of **persisted** commitments, sessions, and placements. There is no duplicate debt counter to drift out of sync. Exact seconds are retained internally; UI summaries round up to minutes.

```
planned = completed toward commitment + remaining + skipped
extra = max(0, actual tracked - completed toward commitment)
```

Only one session may be active. Elapsed time comes from persisted timestamps, not UI ticks. Paused intervals are excluded. Running time includes sleep and time while the app is closed until the session is paused or stopped. A running timer continues past its scheduled end, extending the same task through following blocks. Only blocks with the same category and name are trimmed by elapsed overlap; the untouched portion stays scheduled and displaced tracked time becomes Time Debt. Blocks with a different category or name remain intact in side-by-side calendar lanes. Only the selected block records work. The same matching rule applies when placing debt blocks. Continued work pays down the active commitment’s original budget, then counts as extra time. Pausing or stopping ends the extension. Work History retains completed, extra, and explicitly skipped time.

The timer bar's ▶ with no description starts a sole eligible current block directly (limited to the chosen category, if one was picked). When several current blocks qualify, the chooser opens on **Scheduled now** and nothing starts until one is selected. With nothing scheduled, it starts a new entry named after the category. A typed description that matches a block scheduled right now tracks that block rather than overlaying a copy; otherwise it overlays a live block that grows until stopped, and pays down matching Time Debt when the name, category, and subgoal match. With no category picked, a typed entry uses the category it's scheduled in now, else the one it was last tracked in, else the default. Starting from a specific block’s context menu is already an explicit selection.

Recurrence supports daily, weekdays, or weekly through an explicit end date (default 12 weeks; editor supports up to two years). Occurrences are materialized through the viewed horizon and caught up on launch, each with a separate work budget. Editing changes one occurrence. “End Series After This Block” removes later unworked occurrences while preserving any recorded work.

Local data lives in `~/Library/Application Support/Commit/Commit.store` with its SQLite sidecars. There is no authentication, backend, API, cloud sync, or network dependency. A storage failure displays an error; the app does not replace the user's store with an empty one.

## SwiftData and Command Line Tools

Apple's Command Line Tools can include SwiftData without the `SwiftDataMacros` plugin used by `@Model`. To keep this app buildable without Xcode, `Models.swift` uses SwiftData's public `PersistentModel`, `BackingData`, schema metadata, and Observation APIs directly. It is **real SwiftData persistence**, verified by disk-close/reopen tests.

The compact canonical declarations live in `Schema/Models.swift.template`. After editing those models, run:

```sh
python3 scripts/generate-models.py
```

General time/accounting helpers live separately in `WorkAccounting.swift`. No private APIs or downloaded compiler plugins are used. UUID links intentionally keep historical commitments independent of schedule/category deletion; mutations and integrity checks are centralized in `PlannerStore`.

## Focus analytics

Progress → Activity uses completed calendar blocks in the current project. Selected Week filters by block date; All Time includes all completed blocks and charts the last 28 days. Unfinished, skipped, missed, running, and deleted blocks are excluded. “Blocks included” identifies each source. Recorded totals include manual corrections; the separate scheduled-progress board still includes work on unfinished blocks.

Average and longest focus use measured timer intervals linked to those completed blocks. Intervals separated by at most 180 seconds are joined, including Pause/Resume and Stop/Start. Break time never counts as work: 10 minutes + a 3-minute break + 40 minutes is one 50-minute session. Longer breaks separate sessions; a session enters the average after that waiting window. Short work intervals themselves are retained.

New timers persist exact active intervals. Manual corrections, accelerated developer timers, and legacy sessions with unknown pause history cannot supply focus intervals, so no average is invented for them. These are read-only analytics rules; timer, completion, debt, and goal accounting remain unchanged.

## Validation

```sh
./scripts/test.sh
```

76 Swift Testing tests cover accounting conservation, overtime, pause/sleep behavior, late starts, exact time snapping, missed/deleted work, the full tracking/rescheduling/completion loop, partial reservations, overlapping-slot rejection, one active timer, picker priority, budget preservation, skipped time, recurrence idempotence, deleted occurrence tombstones, category deletion, overlap layout, and disk reopening of both paused and running sessions.

The calendar, editor, picker, active timer, and debt tray have also been launched and visually inspected as native macOS windows. UI automation is not part of the test suite. Notifications depend on macOS permission and have not been delivery-tested here.

## Source layout

- `CommitApp.swift`: native scene, commands, container, and startup errors
- `PlannerView.swift`, `WeekCalendarView.swift`: shell, weekly grid, gestures, overlap layout, draining, and debt drop preview
- `EventEditor.swift`, `CategoryEditor.swift`: native editing sheets
- `TimerViews.swift`: timer bar and its chooser, developer controls, and work history
- `DebtSidebar.swift`: debt tray, details, split/rescheduling sheets
- `PlannerStore.swift`, `WorkAccounting.swift`: persistence mutations and accounting
- `Models.swift`, `Schema/Models.swift.template`: SwiftData models
- `PlannerNotifications.swift`: opt-in local reminders
- `PreviewFixtures.swift`: isolated, opt-in UI fixtures
- `scripts/`: build, tests, model generation, and icon source
