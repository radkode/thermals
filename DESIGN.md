---
name: Thermals
description: A near-black optical field with one luminous figure per reading, opened from the menu bar.
colors:
  ground: "#06080B"
  ink: "#F4F5F6"
  on-fill: "#0B0C0E"
  unlit: "#5B5E63"
  heat-cool: "#6F9CC8"
  heat-warm: "#DCE6EE"
  heat-warm-high: "#FFE3A3"
  heat-hot: "#FFB000"
  heat-burn-edge: "#FF7030"
  heat-max: "#FF4038"
  volt-idle: "#968CFF"
  volt-mid: "#C8BEFF"
  volt-full: "#F5F2FF"
  volt-field-idle: "#5C4DF2"
  volt-field-mid: "#B8A8FF"
  volt-field-full: "#F2EDFF"
  water-low: "#78AAEB"
  water-high: "#CDE4FF"
  water-reading: "#A9CDF5"
  water-deep: "#0A1C40"
  water-lit: "#5494EB"
  pressure-warn: "#FFB000"
  pressure-critical: "#FF7073"
  menubar-dark-cool: "#6F9CC8"
  menubar-dark-warm: "#DCE6EE"
  menubar-dark-warm-high: "#FFE3A3"
  menubar-dark-hot: "#FFB000"
  menubar-dark-burn-edge: "#FF8355"
  menubar-dark-max: "#FF7073"
  menubar-light-cool: "#2E6299"
  menubar-light-warm: "#4A5560"
  menubar-light-warm-high: "#8A6400"
  menubar-light-hot: "#A04A00"
  menubar-light-burn-edge: "#B8360F"
  menubar-light-max: "#B3141A"
typography:
  hero:
    fontFamily: "SF Pro Display"
    fontSize: "138pt"
    fontWeight: 100
    letterSpacing: "-4.83pt"
    fontFeature: "tnum"
  title:
    fontFamily: "SF Pro Display"
    fontSize: "30pt"
    fontWeight: 300
    letterSpacing: "-0.6pt"
  body:
    fontFamily: "SF Pro Text"
    fontSize: "13pt"
    fontWeight: 500
    letterSpacing: "normal"
    fontFeature: "tnum"
  caption:
    fontFamily: "SF Pro Text"
    fontSize: "12pt"
    fontWeight: 400
    letterSpacing: "normal"
    fontFeature: "tnum"
  label:
    fontFamily: "SF Pro Text"
    fontSize: "11pt"
    fontWeight: 600
    letterSpacing: "normal"
    fontFeature: "tnum"
  micro:
    fontFamily: "SF Pro Text"
    fontSize: "10pt"
    fontWeight: 400
    letterSpacing: "normal"
    fontFeature: "tnum"
  tiny:
    fontFamily: "SF Pro Text"
    fontSize: "9pt"
    fontWeight: 400
    letterSpacing: "-0.3pt"
    fontFeature: "tnum"
  menubar:
    fontFamily: "Barlow Condensed SemiBold"
    fontSize: "15pt"
    fontWeight: 600
    letterSpacing: "0.4pt"
    fontFeature: "tnum"
rounded:
  option: "6pt"
  track: "8pt"
  bar: "2.5pt"
  pill: "999pt"
spacing:
  frame-vertical: "14pt"
  frame-horizontal: "20pt"
  section: "22pt"
  heading: "6pt"
  row: "23pt"
  bar-row: "25pt"
  setting-row: "40pt"
components:
  popover:
    backgroundColor: "{colors.ground}"
    padding: "14pt 20pt"
    width: "400pt"
  reading:
    textColor: "{colors.ink}"
    typography: "{typography.hero}"
  tab:
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    padding: "5pt 8pt"
  row:
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    height: "23pt"
  bar-row:
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    height: "25pt"
  pill:
    textColor: "{colors.ink}"
    typography: "{typography.caption}"
    rounded: "{rounded.pill}"
    padding: "2pt 12pt"
  segmented-control:
    textColor: "{colors.ink}"
    typography: "{typography.caption}"
    rounded: "{rounded.track}"
    padding: "2pt"
  segmented-control-selected:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.on-fill}"
    rounded: "{rounded.option}"
    padding: "4pt 0"
---

# Design System: Thermals

## Overview

**Creative North Star: "Updraft"**

A thermal is a column of rising warm air, and the popover is one. Each board shows its reading as the physical thing it is: heat rises, current strikes, memory fills. A near-black optical field carries one luminous figure that climbs from what causes the reading to the reading itself. Type is SF, set straight on the field, with hairlines and no cards. Calm means low, violent means high, and names and numbers stay exact.

The popover is always dark and 400pt wide. Each board uses its natural height, up to the screen's visible height minus 32pt. The menu bar reading, the app icon and thermals.dev keep the split-flap look they had before this popover. The owner chose this direction on 2026-11-28 and 2026-11-29. [docs/redesign](./docs/redesign/README.md) holds the interactive prototype, the rules found while building it and where the app differs from it.

**Key Characteristics:**
- One figure per board: a plume on HEAT, a storm on CPU, a tank on RAM. Settings has none.
- The figure is the reading. Its light, speed or level follows the number, and its sources are the real causes.
- Each board has its own color: the heat ramp for temperature, violet for load, blue for memory. Pressure has its own inks everywhere.
- Text contrast is at least 4.5:1 against the rendered field, measured from pixels in tests.
- Missing readings show a quiet rule and words, never a guess.

## Colors

A near-black ground, one ink at several opacities, and a color family for each board. Popover colors live only in `Updraft` (`Thermals/Updraft/Updraft.swift`), and the shaders receive them as arguments. Menu bar and icon colors live only in `Board` (`Thermals/Board/Board.swift`).

### Primary
- **The Heat Ramp** (`heat-*`): blue, frost, pale sodium, amber, orange and red, at 0, 1/3, 0.55, 2/3, 0.85 and 1. `HeatLevel` places a temperature on it. It colors the plume, the degree mark, the history line and CPU die temperatures. Process and app values use only its cool part.
- **The Menu Bar Ramps** (`menubar-dark-*`, `menubar-light-*`): the same six positions, with their own colors for dark and light menu bars. The dark ramp differs from the popover's at its two hottest stops.

### Secondary
- **Volt** (`volt-*`): violet to white for load. The storm's light is the deeper `volt-field-*`.
- **Water** (`water-*`): pale blue for the memory history, `water-reading` for the number underwater, and `water-deep` and `water-lit` for the tank.
- **Pressure** (`pressure-warn`, `pressure-critical`): amber for serious or warn, and red for critical. Other pressure states use primary ink. The bubbles in the tank have their own amber and red.

### Neutral
- **Ground** (`ground`): the field's background.
- **Ink** (`ink`): primary at 100%, secondary at 86%, tertiary at 64%, hairlines at 12%, and the track behind a segmented control at 8%.
- **On Fill** (`on-fill`): dark text on a selected option.
- **Unlit** (`unlit`): process bars while there is no temperature.

### Named Rules
**The Figure Is The Reading Rule.** Nothing in the field is decoration. The plume rises from the process rows, every bolt starts at a core, and the surface stands at the memory in use. A stale figure stops and loses its color. A missing reading turns the figure off.

**The One Color Per Board Rule.** A color family belongs to one kind of reading. High load is brighter violet, never amber or red.

**The Pressure Is A State Rule.** Thermal and memory pressure come from macOS, so they use fixed inks and never a ramp. On RAM, pressure is also the boil. The level only says how full the memory is.

**The Derived Is Neutral Rule.** A value the app derives, such as unmeasured CPU work, uses tertiary ink and disappears with the sample it came from.

**The Unscaled Is Neutral Rule.** Power and GPU watts use primary ink, because the same watts mean different heat on different chips.

**The Always Colored Rule.** Menu bar values stay colored in both appearances. Serious or critical pressure adds a warning in every menu bar mode and raises the color of the temperature there, even when the temperature is missing. A stale reading is withheld and marked with a question mark.

## Typography

**Popover Font:** SF, the system font, with tabular digits
**Menu Bar Font:** Barlow Condensed SemiBold (bundled), 15pt with tabular digits

**Character:** A very large, thin number and small, exact text. The number is light enough for the figure to show through it.

### Hierarchy
- **Hero** (Thin, 138pt, -3.5% tracking, 92% line height): the board's reading. All four units (°C, °F, % and GB) are Medium at 20% of that size.
- **Title** (Light, 30pt, -2% tracking): the Settings title.
- **Body** (Medium and SemiBold, 13pt): tabs, row names, values and side readings.
- **Caption** (Regular to SemiBold, 12pt): section titles, the caption by the number, notes, the footer, segmented controls and outlined buttons.
- **Label** (Regular and SemiBold, 11pt): the chart's axis, scale notes, core loads, and the session receipt in SF Mono.
- **Micro** (Regular and SemiBold, 10pt): core names, and core loads above 14 cores. Names then drop to 9pt. Above 18 cores, group summaries replace both.

### Named Rules
**The Legible Over Light Rule.** Text is at least 4.5:1 against the rendered field behind it. The field thins behind text (`calm`), small text near the field gets a soft dark shadow, and the large number stands on a tight dark edge (`glyphEdge`). Color text with `ink`, because the contrast tests measure only that text.

**The Sentence Case Rule.** Popover text uses sentence case. Long process and sensor names lose their middle rather than their end, so apps with the same first words stay distinct.

## Layout

The insets are 14pt at the top and bottom and 20pt at the sides. From the top: the tabs and the Settings button, the board, an update row when there is one, and the footer under a hairline. A board starts with its number, then its side readings. HEAT's caption is centered between them.

- **HEAT:** history, then fans, power source and today's peak. Next are the five busiest processes with their bars and a link to CPU. While a receipt, session history or comparison is open, only the busiest process appears. Last come all sensors, heat episodes and the work session, which open in place.
- **CPU:** the cores sit directly under the reading, so nothing else is in the bolt's path. History follows, then the five busiest processes and the unmeasured estimate.
- **RAM:** history, the five kinds of memory, and up to ten apps.
- **Settings:** replaces the board. It has the title and version, then one 40pt row per setting, with its notes underneath.

Rows are 23pt tall, or 25pt with a bar. Section titles have 22pt above and 6pt below.

### Named Rules
**The Fits A Laptop Rule.** HEAT, CPU and Settings fit within 736pt, even with 48 cores or every Settings note showing. HEAT's sections start closed. RAM fits 736pt with six apps and 836pt with ten. When content is too tall, only the middle scrolls, and the tabs, update row and footer stay put. Open sections stay open.

**The Steady Height Rule.** Process lists, and RAM's app list during its first scan, keep room for every row while their first sample is taken. This keeps the popover from growing a moment after it opens.

**The Fixed Order Rule.** Sensors, cores and kinds of memory never sort by value. Processes and apps do, and their rows slide to their new places.

## Elevation & Depth

Depth comes from light in the field, not from surfaces. There are no cards, materials or drop shadows behind panels. Dark shadows and edges only keep text and the history line readable.

### Named Rules
**The Field Behind Everything Rule.** The field fills the whole popover behind the content. No control covers it except the segmented controls' tracks and the active Settings button's fill.

## Shapes

Bars scale to the space between the name and value columns, including when a scrollbar narrows the board. Bars are 5pt capsules, and cores are capsules 5pt tall and 6pt wide, or 4pt wide above 18 cores. Outlined buttons are capsules with a 28% ink border, or 60% on hover. A segmented control has an 8pt outer radius and 6pt options. The active Settings button has a 6pt radius. The history line is 1.6pt over a 5pt dark edge.

## Components

### Field
Three Metal shaders in `Updraft.metal`, hosted by `fieldBackground`. They draw at 30 frames per second while the popover is open and its reading is live. They draw no frames while it is closed or stale, and one still frame under Reduce Motion. A live figure eases to each new reading in about a second. Motion is added up over time, so a change in speed never makes a figure jump, and figures never morph into each other.

- **Plume (HEAT):** warm threads rise from the process bars, wider and stronger from busier processes. Temperature sets their color, speed and turbulence. Until processes are sampled, the plume rises from a single point.
- **Storm (CPU):** a bolt climbs from each core, as bright as its load. The bolts join 100pt up and strike the number. An idle core keeps a faint bolt. The joined channel is equally bright whatever the number of cores.
- **Tank (RAM):** the popover is the installed memory, with a mark on the wall every tenth. Cached memory is mist above the surface. Pressure is the boil: a few clear bubbles, then an amber simmer, then a red rolling boil. The surface sloshes when the memory in use changes. The number is tinted and bent below the surface, and animates only when the water can reach it.

### Reading
The large number and its unit. Below it are small readings: power, GPU, load and pressure on HEAT, CPU die, core count and pressure on CPU, and the share of installed memory, swap and pressure on RAM. The caption identifies the reading and its state. A long sensor name and trend can share two lines between the side readings. HEAT's adds the trend. A stale reading is dimmed and says how old it is. A missing reading is an 88 by 3pt rule.

### History
Every chart starts with three minutes of readings, placed by time in the board's ramp. The vertical range follows the readings but never zooms in beyond a minimum: 22°C, 30% load, or 5 GB of every 36 GB of memory. Gaps stay open. A live chart ends at its newest reading. A stale one ends now, so the missing time shows. Without a chart, its space says why: collecting, waiting, no recent readings, or a notice with Retry. VoiceOver hears the direction, minimum and maximum, and what a gap means. A later spike never recolors earlier readings. The axis shows the observed range between the time labels. Pointer movement, arrow keys and VoiceOver adjustments reveal the time, value and recorded source of a sample. Heat puts **3 min** and **1 hr** at the left of this same row. An underline and a heavier label mark the selection. The hour view labels the range of 30-second peaks. The right edge follows the latest sample even when the peak happened earlier. The time choice stays visible while collecting. A missing-sensor notice with Retry takes over the whole chart area.

### Rows
A name on the left and a value on the right. Bar rows have a centered bar between them: HEAT and CPU use the same length scale, full at 300% of one core. Only HEAT’s bars start the plume. RAM’s bars show each app’s share of installed memory. Expandable rows have a chevron and open in place. Numbers change at once and never fade. Rows and bars move over 0.9 seconds, or at once under Reduce Motion.

### Live Activity
Running now lists the five busiest processes, as a percentage of one core. Until a sample arrives, it shows the last process known to be busy if that is under 45 seconds old, or else says Sampling. Process samples over 45 seconds old are hidden. Activity never claims to be the cause of the heat.

### Records
In **Heat now**, the first action requests a single cooldown notification. The condition follows the temperature unit. Once armed, the row says **Alert on** and its action becomes **Cancel notification**. When macOS blocks delivery, **Open Notifications** takes the user to System Settings. Completed episodes stay read-only.

All sensors, heat episodes and work sessions open in place. Only CPU die sensors use heat bands. After the second recording, Session history replaces Last session. Each row pairs the workload and start time with its peak and duration. Choosing a row opens the receipt, with a comparison against the latest run available for earlier sessions. A receipt is selectable plain text without process names, and is copied only on request. Copy feedback is visible and announced. The comparison opens in view and summarizes the elapsed and pressure times above the two runs. When coverage is insufficient, show the limitation in place of the summary. While recording, a dot breathes with the popover's one-second clock. It stays still under Reduce Motion or while the popover is closed.

### Tabs, Footer and Update Row
The tabs are Heat, CPU and Memory (Cmd-1 to Cmd-3). Each has an SF Symbol. A 2pt underline marks the active board, even when another tab is hovered. The gear opens and closes Settings (Cmd-comma). Back to readings returns to the same board. Escape leaves Settings first, then closes the popover. The footer shows how old the reading is, adds Retry when it is stale, and has Quit (Cmd-Q). When an update is ready, a row above the footer names its version and offers Install. The install itself uses Sparkle's own window.

### Segmented Control
Equal-width segments share a 170pt track. The selected option is filled with ink. Settings uses it for the menu bar, units, update interval, shortcut key, launch at login and heat alerts. Notes and their buttons sit under the row they explain. That includes notification permission, a pending or failed login item, and a shortcut that could not be registered.

### Website (thermals.dev)
The website keeps the split-flap wordmark and menu bar preview and shows the current Updraft popover in native HEAT, CPU and Memory captures. The older interactive boards sit under a labeled disclosure. The [website parity contract](./docs/website-parity.md) records how to refresh the captures. Keep the rendering constraints in [website performance](./docs/website-performance.md). Changing site files deploys to production.

### App Icon
The lamp bank from the split-flap popover is the mark: 7 columns by 8 rows of lenses in a flap-black housing. The columns climb from cool to burn, each lens tinted by its row's heat, with unlit HOT and BURN lenses at 16%. It sits on an 824pt continuous squircle (185.4pt radius) in a steel gradient, on the 1024pt macOS grid. The owner chose it over a single flap cell with a degree sign, which read as an O and blurred to a ring at 16px. Source: `AppIcon` in `ThermalsTests/AppIconTests.swift`.

### Menu Bar Reading
An AppKit status item shows the reading and opens a transient dark popover. Control + Option + T also opens it by default. Settings can change the key to H or turn it off, and explains conflicts.

The reading is the CPU die temperature, the whole-system load, or both, in Barlow Condensed at 15pt. It is drawn as a colored, non-template image for the current appearance. Missing readings keep an accessible description. Pressure warnings stay visible without a temperature and in load-only mode. While the temperature rises or falls, an arrow follows the degree sign in the same color. Barlow has no arrows, so it is the SF Symbol `arrow.up` or `arrow.down` at 10pt bold, which matches the cap height. A steady temperature has no arrow. Freshness is checked by a timer, because `TimelineView` caused a status item update loop on macOS 27 in hosted tests.

## Do's and Don'ts

### Do:
- **Do** take popover colors, type sizes and field constants from `Updraft`, and menu bar and icon colors from `Board`.
- **Do** color popover text with `ink`, and mark text the field passes behind with `calm`.
- **Do** keep each figure tied to its reading, its causes and that reading's age.
- **Do** add speed up over time, and never multiply time by a speed that can change.
- **Do** keep heat words for CPU die reference bands, and use low, mod and high for load and memory.
- **Do** honor Reduce Motion: one still frame, with no sliding rows or stretching bars.
- **Do** say what is missing in words, and never fill it with an old or guessed value.

### Don't:
- **Don't** use gauges, rings, cards, tiles or system-gray list rows.
- **Don't** use gamer RGB: no rainbow cycling, and no color that is not a reading or its state.
- **Don't** put a field inside a periodic `TimelineView`. It roughly doubled the cost of the open popover.
- **Don't** draw field frames while the popover is closed, or raise the 30 frames per second cap without measuring the cost.
- **Don't** sort measured rows by value, or let ranked rows jump.
- **Don't** give derived values, or watts, a ramp color.
- **Don't** let the menu bar reading become a monochrome template image.
