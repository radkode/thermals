# Updraft: the popover redesign

Accepted by the owner on 2026-11-29. Tracked in [#90](https://github.com/radkode/thermals/issues/90). It became the popover in [#111](https://github.com/radkode/thermals/issues/111), and [DESIGN.md](../../DESIGN.md) describes it. This document keeps the prototype, how the popover is built, the rules for changing it and where it differs from the prototype.

[`updraft.html`](./updraft.html) is the visual spec: an interactive prototype of the whole popover running on sample readings. The Swift build was checked against it, and `UpdraftTests.tokensMatchTheSpec` still checks its main colors. Open it in a browser; the panel on the left switches sample states.

| HEAT | CPU | RAM |
| --- | --- | --- |
| ![HEAT at 97 degrees](./img/heat.png) | ![CPU at 84 percent](./img/cpu.png) | ![RAM at 31.4 of 36 GB](./img/memory.png) |

| HEAT, cool | HEAT, stale | Settings |
| --- | --- | --- |
| ![HEAT at 38 degrees](./img/heat-cool.png) | ![HEAT with a stale reading](./img/heat-stale.png) | ![Settings with notifications denied](./img/settings.png) |

## Native UI review, 2026-12-11

The [review in #138](https://github.com/radkode/thermals/issues/138) started from the macOS app at `b11ffa8`. The images above show the prototype. These are native renders from the updated app with the same synthetic workload across the three boards.

| Heat | CPU | Memory |
| --- | --- | --- |
| ![Heat at 93°C with serious pressure](./img/native-heat.png) | ![CPU at 96% across 12 cores](./img/native-cpu.png) | ![Memory at 14.9 GB with critical pressure](./img/native-memory.png) |

### Reading the boards

- **The second glance was the hard one.** A developer checking a build could see 96% load and 298% for Xcode. The explanation required a hover. Both process lists now give the scale in the heading and use the same bar lengths. Xcode is using nearly three cores. The headline covers all twelve. An estimate stays separate from measured processes.
- **Color and quantity answer different questions.** A quiet plume was hard to see at ordinary temperatures. It now has more light at the low end. The CPU branches keep violet around the bright discharge as load rises. Memory keeps its blue waterline and independent pressure reading. The selected tab gets an underline so hover and selection remain distinct.
- **A spike needs a time and a value.** The chart labels its observed range. A pointer stays at a position as the plot advances. Arrow keys and accessibility adjustments stay with a sample by timestamp. Each point carries its original sensor source. The hit test follows continuous runs, with a 3pt allowance at the ends for the dots. It never interpolates a measurement. Empty charts explain what is missing. Heat retains the range controls and Now while waiting for readings. A sensor notice with Retry replaces the whole chart.

### Heat over time

The [hour chart and cooldown action](./img/native-cooldown.png) use the same space as the three-minute chart and the expanded Heat now row. Keep the range selection in `PopoverView` so overflow does not reset it. The two ranges share interruption boundaries. **1 hr** uses the actual peak time within each 30-second interval. The right edge follows the sampling clock, even when the latest peak was earlier.

To check the one-shot action, compare `popover-cooldown.png`, `popover-cooldown-armed-fahrenheit.png` and `popover-cooldown-denied.png`. Also check `narrow-heat-hour.png` at 344pt. These are synthetic ImageRenderer fixtures from `PreviewMonitors.recordedHeat()`. The image above uses the first capture at 400px wide. An active request shows **Alert on** in the closed row and **Cancel notification** inside. Last heat has no notification action.

### Settings and sessions

The gear, Back to readings and Escape return to the selected board. [Settings](./img/native-settings.png) groups the reading preferences, shortcut and login behavior, then alerts. The threshold follows the chosen unit. [Fahrenheit Settings](./img/native-settings-fahrenheit.png) explains why 184°F can qualify when the trigger rounds Celsius first. A declined notification request replaces any earlier request failure.

[Session history](./img/native-session-history.png) replaces Last session after a second recording. Open a row for its receipt. [Compare with latest](./img/native-saved-comparison.png) pairs that earlier run with the most recent one. The separate Compare sessions shortcut always uses the last two. History and comparison share the same space, so opening one closes the other. Keep navigation in `PopoverView` so swapping to the scrolling layout preserves the selected run. The list and comparison examples use synthetic workloads. The saved comparison image comes from a native hosting window at the 344pt content width.

The [session comparison](./img/native-comparison.png) leads with elapsed time and time under pressure. Opening either history or comparison reserves one process row instead of five. This saves 100pt and keeps the comparison still as process samples arrive. The scrolling copy brings it into view once on opening. Both the process and memory bars scale to the space left between the two fixed columns. Copy receipt reports success or offers a retry. The local workload label stays private.

### Regression checks

Use the [snapshot command](../../README.md#design-snapshots). The three images here are the hot fixtures at 400px wide. Check the 344pt content proposal as well as the full panel. The contrast suite measures the field under the large reading and unit, including the edge around them. The native hosting tests exercise arrow keys and receipt editing. Offscreen rendering cannot show the native workload text field, and the test host did not expose the chart to accessibility queries. The [live VoiceOver check](../runtime-verification.md#voiceover-in-the-popover) is tracked in [#139](https://github.com/radkode/thermals/issues/139).

## The idea

Each board shows its reading as the physical thing it is. A near-black field carries one luminous figure that climbs from what causes the reading to the reading itself. Type is SF, set straight on the field, with no cards.

- **HEAT rises.** Warm threads climb from the running processes to the die temperature. Speed, turbulence and colour follow temperature on the existing heat ramp.
- **CPU strikes.** A bolt climbs from every core, they join into one channel and strike the load reading. Each bolt's brightness is its core's load. Electric violet, deep at idle and white-hot at full load.
- **RAM fills.** The popover is a tank holding installed memory, filled to what is in use. Cached memory is mist above the surface. The part of the reading below the waterline is tinted and refracted.

## Rules the build keeps

- **Colour has one owner per board.** Warm amber to red is temperature, violet is CPU load, blue is memory. Pressure states keep their own inks everywhere: amber for serious or warn, red for critical.
- **Pressure on RAM is the boil.** A few clear bubbles at normal, an amber simmer at warn, a red rolling boil at critical. The waterline itself only says how full.
- **The field thins behind text.** Contrast is measured against the rendered field, with 4.5:1 as the floor. The prototype's lowest measured value is 5.5:1.
- **A missing reading is never guessed.** The number becomes a quiet rule, the message stands where the history would be, and the figure is off. A stale reading dims, and its figure stops and drains of colour.
- **Reduce Motion holds one still frame.**
- **Height.** HEAT is 705 pt and CPU 722 pt against the 736 pt laptop ceiling. RAM is 805 pt with ten apps, inside the existing ten-app allowance. Settings is 509 pt.
- **Cores.** Every core is labelled up to 18. Above that, performance and efficiency summaries replace the per-core numbers.
- **CPU order.** The cores sit directly under the reading and the history follows, so nothing lies in the bolt's path. HEAT and RAM keep the history second.

## How the fields are built

SwiftUI shader effects, at 30 frames per second while the popover is visible and none otherwise. The evidence, the cost measurements and the pitfalls are in [shader-feasibility.md](./shader-feasibility.md).

## How it is built

It was built one slice at a time behind a hidden default: the foundation ([#99](https://github.com/radkode/thermals/issues/99)), HEAT ([#101](https://github.com/radkode/thermals/issues/101)), CPU ([#104](https://github.com/radkode/thermals/issues/104)), RAM ([#106](https://github.com/radkode/thermals/issues/106)) and Settings ([#108](https://github.com/radkode/thermals/issues/108)). [#111](https://github.com/radkode/thermals/issues/111) made it the only popover and removed the split-flap one. The `updraftPopover` default no longer does anything.

Everything lives in `Thermals/Updraft/`:

| File | What it holds |
| --- | --- |
| `Updraft.swift` | Tokens: the ground, ink opacities, the heat, volt and water ramps, pressure inks, the type scale and the field's constants. `UpdraftTests.tokensMatchTheSpec` reads `updraft.html` and fails when the two disagree. |
| `Updraft.metal` | The shader source. Shared helpers first (noise, `ramp`, `calm`, `finish`), then one stitchable function per figure. |
| `FieldHost.swift` | `fieldBackground(_:mode:visible:)` draws a figure behind a view, with the clock, Reduce Motion, snapshot and stale handling in one place. |
| `FieldMarks.swift` | `calm(_:)`, `fieldSource(weight:)` and `fieldStrike()`, which tell the field where text sits and where a figure rises from and ends. |
| `UpdraftShell.swift` | Tabs, the Settings toggle, the update row's slot and the footer, with Retry beside a stale reading's age. |
| `UpdraftHeatBoard.swift` | HEAT. The text it shows comes from pure functions on `Updraft`, tested in `UpdraftHeatTests`. |
| `UpdraftCPUBoard.swift` | CPU. Grouping, labels and captions are pure functions on `Updraft`, tested in `UpdraftCPUTests`. |
| `UpdraftRAMBoard.swift` | RAM. The tank, captions and app rows are pure functions on `Updraft`, tested in `UpdraftRAMTests`. |
| `UpdraftReading.swift` | The large number with its unit and how it looks in water, the small readings beside it, and section headings. |
| `UpdraftSettings.swift` | Settings, its segmented control and the update row. `PopoverView` builds the `SettingsModel` it shows. |
| `UpdraftHistory.swift` | Three-minute charts, Heat's hour of 30-second peaks, sample inspection and empty states. `HistoryTrace` maps each point to its original reading and splits the line at gaps and source changes. |
| `UpdraftSessionHistory.swift` | Saved runs, receipt editing, copy and deletion confirmation. |
| `UpdraftSessionComparison.swift` | Both the last-two shortcut and an earlier run compared with the latest. |
| `UpdraftRows.swift` | Rows, rows with a bar, disclosures, notes and the outlined button. |

Rules for changing it:

- **Color text with `ink(_:)`, never `foregroundStyle`.** That is what lets a test hide the text, read the bare field behind each frame and measure contrast the way the prototype's audit does. Pass `\.inkAudit` to collect the frames.
- **Display text stands on a `glyphEdge()`.** The prototype's audit skips the large number, and over the brightest threads it fell to 1.2:1. Thinning the field enough would remove the plume behind it, so a dark edge hugs the glyphs, as it does the chart's line. Place one uncolored copy behind all of the text, never one per glyph. The audit keeps the edge, hides the ink, and measures the pixels the glyphs cover and those within 1.5 points.
- **Mark text with `calm(_:)`.** Views sharing a `CalmZone` are covered by one rectangle, and the shader reads at most 14. HEAT uses 13.
- **Never put a field inside a periodic `TimelineView`.** SwiftUI rechecks everything inside one on every frame of the field, although its value changes once a second. See [shader-feasibility.md](./shader-feasibility.md). `PopoverView` uses `SecondClock`, which also stops while the popover is closed.
- **State that must survive scrolling lives in `PopoverView`.** `ViewThatFits` keeps a natural and a scrolling copy of the board, each with its own `@State`, so a section opened in one would be closed in the other.
- **The live field eases and nothing else does.** `FieldClock` moves level, vigor and sources toward each reading, and speed follows the eased vigor. A field that has just appeared starts at its reading. Bars and rows use `Updraft.settle`; numbers change at once.
- **Ramps reach the shader as arguments.** `ramp` takes any `Updraft.Ramp`, so a color is written once, in the tokens.
- **The field clock only runs while a visible field is drawing.** The values it keeps stay small enough for a shader float.
- **Add speed up over time, and never multiply time by a speed that can change.** The prototype multiplies, so a new reading moves the figure by its whole running time: five minutes in, a 10% change in load would shift the storm's surges by about 210 radians. `FieldPhase` keeps seconds, seconds weighted by vigor (`churn`) and seconds weighted by each source (`travel`). At a fixed moment they equal the prototype's `?freeze` values.
- **The tank is measured from the popover, not from its content.** `Updraft.Field.rim` fixes where it starts, so it stays put when a board scrolls. The field's shader and the number's tint both use it, so they agree on where the surface is. `fieldMoment` gives views in front of the field its clock, so they move with it.
- **The number follows the water only when it can touch it.** Its 30 fps timeline adds about 1 to 2.5% of a core, so it pauses below `Updraft.Field.numberReach`. After a drop it keeps running for 3 seconds, so the tint falls with the surface.
- **The tank sloshes when its share of memory changes, never when the layout does.** The prototype reacts to pixels, so adding a row would shake it.
- **Audit a moving edge across its whole range.** The tank's surface can cross any row, and the single-state checks missed rows where it did. `ramTextKeepsContrastWhereverTheSurfaceIs` fills the tank from empty to full at critical pressure, where contrast was lowest. The surface line nearly disappears behind small text. The number has a darker edge in water, because the tint is dimmer than white.
- **A source's place in the list is its identity.** Randomness is seeded from it and `travel` is kept by it, so a source must never drop out of the list. An idle core keeps a tiny weight. `FieldClock` eases only between shapes of the same kind, so one board's figure never morphs into another's.
- **Level comes from `HeatLevel`.** The plume takes the same band position as the text and the menu bar. The prototype's linear 20 to 110 degree scale was a sample-data shortcut.
- **The field's heat ramp is the spec's.** It shares `HeatLevel`'s six positions with the menu bar's ramp in `Board` and differs from it at the two hottest stops, where the spec is a deeper orange and red.
- **Snapshots hold field time 47,** the spec's `?freeze=47`, and Reduce Motion holds 14. Byte comparisons start from `UpdraftTests.settled`; see the third-render note in [shader-feasibility.md](./shader-feasibility.md).

## What it needs from the model

- The process list while HEAT or CPU is open, and app footprints while RAM is open (`BoardSampling`). Until the first sample arrives, HEAT and CPU show the last process known to be busy if it is under 45 seconds old, or else say they are sampling. On HEAT, the plume rises from that row.
- Per-core load, memory parts, cached memory, swap and both pressure states.

## Reading the prototype

- The fragment shader in `updraft.html` holds the three figures: the HEAT plume in `main`, the CPU storm and the RAM waterline in `scene`. `calm` is the function that thins the field behind text.
- `?freeze=47` holds the field at a fixed time for a repeatable render. `?audit=1` appends the popover height and the six lowest text contrast ratios, measured from the rendered pixels.
- Other parameters: `board`, `state`, `cores`, `pressure`, `cond`, `unit=f`, `settings`, `session`, `open`, `update`.
- The page script still carries layout branches from explorations that were not chosen. Only the default path is the spec.
- Missing and stale states are drawn for HEAT only. CPU and RAM follow the same pattern.
- Where HEAT differs from the prototype: a stale reading offers Retry in the footer and its chart leaves the missing time open at the right. A missing temperature says the Mac "is not reporting" one, because the app cannot tell a Mac without the sensor from a read that failed, and both offer Retry. Sensor bands and colors apply to CPU die sensors only. Episode details and the session receipt keep the shipped text.
- Where CPU differs from the prototype: a core at zero keeps a faint bolt. Macs that do not report core clusters get one group named "cores". The shipped board's notes on what 100% means are now help text.
- Where RAM differs from the prototype: app bars are scaled to installed memory, so a 36 GB Mac matches the prototype and other Macs compare fairly. A stale number loses its tint as well as its color. The surface line thins behind text. Installed memory is rounded to a whole number of GB.
- Where Settings differs from the prototype: it also shows when heat alerts fire, the check for notification permission, a failed permission request, a shortcut that could not be registered, and a login item that could not be changed. The last note keeps what the shipped Settings says about bands, use and pressure.
- All readings are samples. The work-session receipt, version number and episode times are illustrative.

## Not part of this

The menu bar reading and the app icon keep the split-flap look. thermals.dev does too, and still shows the popover from before Updraft ([#112](https://github.com/radkode/thermals/issues/112)).
