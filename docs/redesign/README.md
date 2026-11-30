# Updraft: the popover redesign

Accepted by the owner on 2026-11-29. Tracked in [#90](https://github.com/radkode/thermals/issues/90). Until that work lands, [DESIGN.md](../../DESIGN.md) still describes the shipped split-flap board.

[`updraft.html`](./updraft.html) is the visual spec: an interactive prototype of the whole popover running on sample readings. The Swift build is checked against it. Open it in a browser; the panel on the left switches sample states.

| HEAT | CPU | RAM |
| --- | --- | --- |
| ![HEAT at 97 degrees](./img/heat.png) | ![CPU at 84 percent](./img/cpu.png) | ![RAM at 31.4 of 36 GB](./img/memory.png) |

| HEAT, cool | HEAT, stale | Settings |
| --- | --- | --- |
| ![HEAT at 38 degrees](./img/heat-cool.png) | ![HEAT with a stale reading](./img/heat-stale.png) | ![Settings with notifications denied](./img/settings.png) |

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

## What it needs from the model

- The process list while HEAT is open. Today it is sampled only while CPU is open.
- Nothing else new. Per-core load, memory parts, cached memory, swap and both pressure states already exist.

## Reading the prototype

- The fragment shader in `updraft.html` holds the three figures: the HEAT plume in `main`, the CPU storm and the RAM waterline in `scene`. `calm` is the function that thins the field behind text.
- `?freeze=47` holds the field at a fixed time for a repeatable render. `?audit=1` appends the popover height and the six lowest text contrast ratios, measured from the rendered pixels.
- Other parameters: `board`, `state`, `cores`, `pressure`, `cond`, `unit=f`, `settings`, `session`, `open`, `update`.
- The page script still carries layout branches from explorations that were not chosen. Only the default path is the spec.
- Missing and stale states are drawn for HEAT only. CPU and RAM follow the same pattern.
- All readings are samples. The work-session receipt, version number and episode times are illustrative.

## Out of scope

The menu bar reading, the app icon and thermals.dev keep the split-flap look until their own slices.
