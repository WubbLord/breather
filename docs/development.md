# Developing Breather

[Back to the README](../README.md). Read [AGENTS.md](../AGENTS.md) before making changes; detailed app behavior is in [Usage](usage.md).

## Building and installing

Requires macOS 13 or later and Apple’s Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/WubbLord/breather.git
cd breather
zsh build.sh
open build/Breather.app
```

The build runs the scheduler, priority, break-timing, countdown-persistence, history, and scroll-gesture tests, then creates an ad hoc signed app at `build/Breather.app`. It builds for your Mac’s native architecture. To install, quit an existing copy of Breather and drag the built app into Applications. Distribution builds are not notarized.

## Build and verify

Build and run the optional UI checks from the repository directory:

```sh
zsh build.sh
zsh test-ui.sh --ui-smoke-test
zsh test-ui.sh --activity-appearance-test
zsh test-ui.sh --status-menu-test
zsh test-ui.sh --green-switches-test
zsh test-ui.sh --page-tabs-test
zsh test-ui.sh --priority-ui-test
zsh test-ui.sh --performance-test
```

The UI check launcher uses a separate application bundle ID as well as isolated preferences, keeping test status items separate from the installed app in macOS Control Center. It deletes its temporary bundle when the check finishes. Failed UI checks print `TEST FAILED` with their source location and exit with status 1, rather than deliberately trapping and triggering macOS’s “quit unexpectedly” alerts. The build verifies both synchronous failures and failures in a main-run-loop callback. Use this launcher for development checks; open the installed app normally through Finder or `open /Applications/Breather.app`, and quit it normally when updating.

The build runs deterministic idle-reset, sleep-reset, scheduler, break-timing, countdown-persistence, history, and scroll-gesture checks and ad hoc signs the app. Countdown checks cover elapsed quit time, overdue recovery, both pause types, postponement, changed/disabled/deleted plans, interrupted breaks, and clock changes. History checks cover unlimited retention, multi-year persistence, monthly totals, old hourly detail, daylight-saving transitions, midnight rollover, and migration. Scroll checks cover gesture locking, vertical jitter, momentum, zoom dead zones, ordinary page scrolling, Option-scroll zoom, and Shift-scroll. The UI smoke test runs in the macOS graphical session, briefly displays test windows, verifies controls, persisted activity, automatic break completion, and that real timer callbacks do not rebuild Activity graphs, and writes rendered screenshots to `/private/tmp/Breather-*.png`. Chart screenshots use sample data only in the isolated test preferences domain, so they do not alter normal settings.

The menu-bar dropdown prepares its commands before opening and keeps its commands stable until dismissal; its status-button countdown stays live while either popup level is open. Label changes refresh click-away hit testing without moving the menu windows. Scheduling continues underneath. On macOS 27, the remote status button uses a target/action to open owned, nonactivating AppKit panels. Both the root menu and pause submenu join all Spaces and other applications' fullscreen Spaces. Click-away monitors and workspace observers exist only while open and are removed on every dismissal. Escape, arrow-key navigation, click-away, repeated timer clicks, hiding the timer, and starting a break close the appropriate panels. Earlier macOS versions retain the native NSMenu path. Both presentations use the same command builder and action targets. Each configured break has a direct start item carrying its stable plan ID; there is no upcoming-break start action. The hidden `--break-pause-test` also verifies both default choices, exact selection independently of the next countdown, active-break protection, disabled/paused manual starts, and sleep protection without showing covers or menus.

The upcoming-break forecast uses the same five-minute priority-collision check as delivery. A shorter lower-priority countdown that will be suppressed is excluded from the forecast without changing its stored timer. Priority tests compare predictions with actual one-second scheduler ticks at, inside, and just outside the collision boundary, and cover paused and postponed higher-priority breaks.

The isolated `--status-menu-test` runs with the dashboard hidden. It checks visibility preferences and registrations, stable open commands/windows, a live status-button countdown, live scheduling, popup Space eligibility, an eligible pause submenu, keyboard navigation, click-away, hiding/re-enabling, and unchanged saved history. It briefly displays the menu panels. A separate check through macOS's real MenuBarAgent control is required to verify host-to-app click delivery: invoking `NSStatusBarButton.performClick` alone bypasses that path.

The November 16 fullscreen investigation compared source from 1.8.49 through 1.8.54, including both CPU optimizations, the idle setting, and priority/postponement changes. Status-item creation, menu delegation, and app activation code were identical across those revisions. A rebuilt 1.8.49 also failed the controlled fullscreen menu check on macOS 27.2.1. An isolated presentation probe then received fullscreen button actions and displayed a nonactivating panel on the active Space, while the expanded-interface delegate received no begin callback. This motivates the macOS 27 presentation fallback; it does not establish which macOS release introduced the native-host failure. Saved data and the application identity remain unchanged.

Break enable switches use Breather’s green with a smooth compositor-driven thumb and track transition. Their native click, keyboard, and accessibility behavior is retained. The isolated `--green-switches-test` checks immediate persistence, preserved countdowns, stable animation during timer updates, and rapid toggles, and renders both switch states.

The page tabs use Breather’s green colors and a compositor-driven sliding highlight. Native selection, keyboard handling, and accessibility remain available. Countdown updates do not restart the slide; rapid switches reverse smoothly from the visible position. Reduce Motion uses an immediate selection change. The isolated `--page-tabs-test` verifies animation continuity, stable updates, reversal, and final selection, and renders both pages.

Tab labels use native AppKit text fields rather than rasterized text layers so macOS handles display resolution and text rendering. The hidden `--page-tabs-labels-test` renders both pages and checks persistent labels, click passthrough, selection colors, and the sliding highlight without showing or activating windows.

The hidden `--activity-labels-test` renders shared adaptive labels and selected-day weekday summaries across three-day, seven-day, two-week, monthly, twenty-day, and hourly views without showing windows. It pans the actual seven-day plot into older history, checks nonempty matching labels on both persistent surfaces, and saves `/private/tmp/Breather-activity-panned-week.png`. `ActivityAxisTests` checks every approved example, arbitrary spans/widths, stable pan anchors, old years, midnight/year boundaries, and daylight-saving changes. Axis ticks come from the visible range rather than history buckets. Calendar intervals target roughly five to eight labels, then actual text widths can coarsen the interval to avoid overlap. Per-plot text/width/formatter caches keep pan/zoom on the direct compositor path. Calendar labels align with the relevant bar centers; clock ticks align with round times. Partially clipped labels leave the viewport instead of sticking to its edges.

The hidden `--activity-filter-test` renders all, individual, empty, and hourly break selections and checks that the statistics and graph buckets agree. History tests cover multiple IDs, renamed/deleted plans, duplicate names, cross-midnight completion, legacy summaries and unattributed actions, persistence, and consistent filtering across day/hour/week/month scales. All-break views preserve authoritative daily summaries; specific break selections rebuild daily summaries from attributed events. New future-break actions save their plan ID and name, with optional fields for backward compatibility. The Activity subtree compares current plan IDs/names as well as history and day, so countdown ticks do not rebuild filtered charts.

The isolated `--activity-appearance-test` renders the 7-day, 30-day, and hourly charts with sample history and verifies chart hit testing and mouse input.

`zsh test-ui.sh --overlay-layering-test` builds the production cover configuration for each display without showing it, verifies its final level stays above modal dialogs, floating palettes, and popup menus, and checks that keyboard focus and Space behavior remain passive. The cover level is assigned after enabling floating-panel behavior because that AppKit setting resets the window level.

`zsh test-ui.sh --countdown-pause-test` verifies that automatic and manual breaks (including disabled plans), both fades, completion, skipping, postponing, and previews preserve other countdowns. It also checks resumption and deferred idle resets, without showing windows or covers.

The build also runs `BreakPauseTests` for independent break pauses, exact and delayed expiry, overlapping global pauses, priority release/collision handling, idle/sleep resets, enable/delete changes, persistence, and older saved schedules. `zsh test-ui.sh --break-pause-test` checks the cards in hidden windows, real timer callbacks, model relaunch, global resume independence, active-break protection, automatic expiry, the all-paused menu label, and unchanged history. Pause state is saved as an optional per-plan map in `schedule.v1`, keeping existing preferences intact. Expiry uses wall time; countdown work resumes only after the pause ends and other scheduling restrictions permit it.

`zsh test-ui.sh --idle-reset-test` checks return-from-idle resets, saved countdowns, disabled/custom plans, priority waits, manual pauses, unchanged history, one reset per idle period, the inactivity threshold, Keep counting, and active-break preservation without displaying windows.

`zsh test-ui.sh --sleep-countdown-test` checks timer and priority preservation, sleep/wake, normal inactivity thresholds, overlapping notifications, manual pauses, partial-sleep progress, repeated sleeps, long-sleep completion, exact-duration boundaries, cross-midnight completion history, previews, and full-duration countdown resets for active and inactive schedules without displaying windows or actually sleeping the Mac.

`zsh test-ui.sh --background-startup-test` checks a hidden startup without activating a window, while verifying that automatic countdowns still advance. Updates can relaunch the installed app without bringing it forward using `open -g /Applications/Breather.app --args --background`.

Background drag-geometry checks cover return-to-origin cancellation, grab offsets, deliberate midpoint crossings, threshold stability, multiple-card reversal, and clipped/outside drops. Priority checks cover waiting through the entire higher break, user-defined order, dependent breaks, idle/pause, skip/postpone, settings changes, migration, and persistence. The isolated `--priority-ui-test` exercises the native grip mouse handlers in both directions, persistence, cancellation outside cards, first-mouse acceptance, stable hover/grabbing cursors, a full card following the pointer in both axes, preview cleanup on drop/cancellation, stability through dashboard updates, and the reorder operations used by the context menu, saved priority, unchanged countdowns/history, and the waiting indicator; it writes `/private/tmp/Breather-priority.png` and `/private/tmp/Breather-priority-drag.png`.

The isolated `--performance-test` samples actual compositor frames to verify smooth breathing in both directions, reversal, original scale ranges, and animations surviving updates. It also verifies the continuous ring and both fades, then measures process CPU time across both pages, repeated tab switching, closing/reopening the window, sleep/wake, and an animated preview break. It checks that steady-state CPU stays below the layout-loop regression threshold, animated-break CPU stays under its tighter budget, the native tab control and selection remain stable, and real scheduler callbacks and countdowns continue. It does not change production settings or history.

The source deliberately aliases SwiftUI’s State property wrapper to `ViewState` because this Mac’s SDK also exports a State macro whose implementation is absent from its command line tools.

## Performance constraints

The Breaks/Activity tabs use one native segmented control with plain text labels and a fixed size. This avoids a SwiftUI segmented-picker sizing loop that could keep one CPU core busy, even with the window closed. Countdown updates preserve its selection without reconfiguring the control.

Activity graphs refresh when history changes or you interact with the time range. Ordinary countdown ticks do not rebuild charts. `ActivityAggregation` builds sorted prefix totals and day lookups once per history/filter change; zoom and pan query that index without filtering/scanning every saved session. The Activity controller sends both plots a shared projection directly, keeping gesture updates off the page's SwiftUI publisher. Range and selection labels subscribe only to their own changed values, and the persistent native scale menu receives its caption directly. Metric tiles refresh only when their totals change.

The plots reuse compositor shape layers, clipped bar paths, pixel-aligned grid lines, and cached axis-label textures rasterized at the current display's backing scale. Gestures update geometry without constructing a Charts layout or repainting all text. Backing-scale and appearance changes invalidate the text cache. Native input surfaces preserve Option-wheel/pinch zoom, ordinary vertical page scrolling, horizontal/Shift-wheel/drag panning, pointer anchoring, and selection. Accessible bar elements expose dates, totals, and selection actions. The menu bar redraws its countdown only when the displayed text changes; the scheduler retains its quarter-second timing.

`zsh test-ui.sh --activity-gesture-performance-test` replays 180 gestures at 60 events per second for each of six daily/hourly, zoom/pan, and filtered workloads over 7,200 saved events. It uses hidden isolated windows, verifies hit testing, accessibility selection, ordinary wheel forwarding, and refreshes after real history changes. The build also compares the new index with the previous aggregation in 504 cases spanning filters, partial ranges, quarter-hour/hour/day/month bins, legacy summaries, and daylight-saving changes.

The matched 1.8.50/1.8.51 hidden gesture workload measured the following process CPU work per input event (milliseconds). The new renderer completed each 180-event stage in about 3.0 seconds; the old filtered stages took 5.8–6.0 seconds. These are controlled comparisons, not a CPU ceiling for all machines or visible workloads.

| Workload | Before | After |
| --- | ---: | ---: |
| Daily zoom | 11.24 | 4.24 |
| Daily pan | 7.01 | 1.08 |
| Hourly zoom | 10.11 | 4.41 |
| Hourly pan | 9.07 | 2.55 |
| Filtered daily zoom | 22.15 | 3.91 |
| Filtered hourly zoom | 21.52 | 4.34 |

The gesture check enforces a 7 ms CPU/event regression budget, a 4.2-second stage deadline, and at most four page rebuilds per stage. Actual final stages rebuilt the page zero to two times, with smooth range updates remaining on the direct plot stream.

Countdown numbers use a separate `CountdownDisplay` observable object. Fractional scheduler updates do not notify the dashboard or break-screen control trees; only clock labels observe rounded seconds. Structural schedule changes, preferences, history, idle/work-hour transitions, and break phases still refresh the interface immediately. A native dashboard ring subscribes directly to the existing quarter-second tick, so its motion does not require relaying out buttons, switches, or charts. Active-break breathing, progress, and fades keep their original compositor animations.

`zsh test-ui.sh --background-performance-test` runs the same six CPU stages without showing or activating windows: Breaks, Activity, repeated tab switching, closed window, sleep/wake, and an offscreen active-break view. It checks unchanged scheduler cadence, live clock values and label updates, independent dashboard-ring ticks, no dashboard/Activity reconstruction from ordinary ticks, stable native controls, and a 6% process-CPU ceiling. Before this optimization, the same hidden workload used 2.4–4.2% CPU and rebuilt the dashboard 12–13 times per three seconds. The final optimized run used 0.8–1.2% with no dashboard rebuilds; these are controlled test measurements, not a maximum for every machine or interaction. The visible `--performance-test` remains available for inspecting actual compositor frames and active covers; do not run it unexpectedly while the user is working.

## Application identity and migration

Version 1.8.22 uses application identity `local.breather.desktop` to leave behind a stale macOS menu bar association that made Breather follow another application's visibility switch. All saved break data continues using `local.breather.app`; the identity update does not move or reset it. Breather's own macOS menu bar switch controls the new registration. When upgrading from the old identity, preserve the **Open Breather at login** setting by disabling the old registration before replacement and restoring it in the updated app. The installed binary's `--restore-login-after-identity-update` command can restore a previously enabled login registration without starting another timer; use it only when that setting was enabled before the upgrade. Launch the installed app through Finder or its login registration; use the isolated launcher for development UI checks.

## Source layout

- `Sources/Breather.swift` — interface, app lifecycle, break overlays, and UI smoke checks.
- `Sources/StatusMenu.swift` — fullscreen-capable nonactivating menu panels, pause submenus, keyboard navigation, and scoped dismissal monitors.
- `Sources/BreakAnimation.swift` — compositor-driven progress ring, fades, and native animation checks.
- `Sources/BreakSwitch.swift` — native green break enable switches that preserve animation across countdown updates.
- `Sources/PriorityDragTarget.swift` — pointer-to-card geometry and deliberate, reversible drop targeting.
- `Sources/PriorityDragGrip.swift` — native drag handles, stable cursors, card geometry, and compositor-backed drag previews, including inactive windows.
- `Sources/PageTabs.swift` — native page tabs with a green sliding highlight, stable selection, and fixed sizing.
- `Sources/Scheduler.swift` — break schedules, preferences, and countdown persistence.
- `Sources/History.swift` — daily totals, timed outcomes, graph aggregation, and unlimited retention.
- `Sources/ActivityView.swift` — Activity controller, filters, summaries, native scale menu, and range selection.
- `Sources/ActivityAggregation.swift` — immutable history/filter index with prefix totals for interactive range queries.
- `Sources/ActivityAxis.swift` — visible-range calendar ticks, adaptive interval selection, and cached locale-aware labels.
- `Sources/ActivityPlot.swift` — persistent compositor layers, resolution-aware label caches, and accessible chart bars.
- `Sources/ActivityScroll.swift` — scroll direction locking and zoom dead zones.
- `Sources/ActivityMouseView.swift` — native wheel, pinch, drag, and horizontal scroll controls.
- `Sources/Icon.swift` — app icon generation.
- `Tests/` — scheduler, timing, persistence, history, and scroll-gesture checks.
- `build.sh` — build, test, package, and sign the app.
- `test-ui.sh` — run native UI checks under a separate application identity.

Generated apps and build artifacts are excluded from Git.
