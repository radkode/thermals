# Thermals architecture assessment

Reviewed the native app at `95a1816`, the 0.6.0 delivery baseline, on 2026-12-01. The scope covers sensor acquisition, scheduling, local recordings, native presentation, tests, and distribution. The website is a static demonstration with its own [parity contract](./website-parity.md). Its Updraft update is tracked in [#112](https://github.com/radkode/thermals/issues/112).

Keep the current single-process architecture. A serial actor isolates private hardware readers, a main-actor monitor coordinates acquisition and commits results, and the popover expresses demand for optional work. The main risk sits where measurements cross those boundaries: counter continuity, when a result still belongs to an open board, and whether a value carries enough information for its consumer. Fix those contracts at their source before splitting `Monitor` or changing the renderer or storage engine.

## Runtime boundaries

| Owner | Contract | Why the boundary matters |
| --- | --- | --- |
| [SensorCollector](../Thermals/Sensors/SensorCollector.swift#L16) | Lazily owns HID, SMC, IOReport and core layout. Returns one `Sendable` `SensorSample` with the collection-start wall date. | Hardware calls stay off the main actor. One batch keeps consumer timestamps coherent without implying that the system calls happen simultaneously. Private APIs must tolerate missing readings and changes across chips and macOS releases. |
| [Monitor](../Thermals/Monitor.swift#L223) | Runs the 3/6/10-second timer, coalesces concurrent refreshes, applies samples without an intervening `await`, and updates source state, bounded histories and recorders. | Timer, startup, Retry and session boundaries share one collection path. CPU needs two tick observations. Failed or discontinuous intervals stay out of history. |
| [BoardSampling](../Thermals/Views/PopoverView.swift#L192) and [optional collectors](../Thermals/Monitor.swift#L357) | HEAT and CPU request `ps` snapshots, RAM requests app footprints. Each board sampler retains its in-flight handle and uses an epoch to discard results when demand changes. | Closing or navigating away invalidates results and stops periodic scans. If reopened mid-scan, its replacement waits for the old scan to exit. A cancelled Swift task cannot forcibly end the detached synchronous `ps` call. |
| [ActivitySampler](../Thermals/HeatActivity.swift#L16) | Coalesces one-off requests for peaks, alerts and hidden-board heat attribution. A recent board result can satisfy them. | The visible process sampler supplies routine attribution while its rows are open. A peak or alert can still need an independent sample, and a fallback already running can finish after the board opens. A process is observed activity, never proof of heat causation. |

`Monitor` is the main integration point. Its boundaries already support deterministic tests for collection, process scans and footprints. Extra protocols or another actor would be justified by another real owner or consumer. At the current scale, the existing value-returning collectors and pure reducers keep ownership clear. If more record types or consumers arrive, extract a sample-to-recordings transition while leaving the refresh and demand coordination in `Monitor`.

### Time and continuity

Process and GPU rates use monotonic `DispatchTime.uptimeNanoseconds`, which excludes time in sleep. Wall dates supply history axes, freshness, local midnight, persistence and the current gap heuristics. Charts break at `max(15 seconds, 2 × sample interval)`. Episodes interrupt after a gap over 30 seconds, while a work session remains open but excludes that interval from coverage and energy. The app infers gaps from measurements. Short sleep and manual clock changes need their own policy. [Apple DispatchTime documentation](https://developer.apple.com/documentation/dispatch/dispatchtime/uptimenanoseconds) · [#126](https://github.com/radkode/thermals/issues/126)

CPU load sums measured busy and elapsed tick deltas after validating each channel on each logical core. A regressing channel can otherwise be hidden in the machine total. The Mach counters are 32-bit and can wrap. A regression drops one interval and uses the new tick set as the next baseline. This avoids guessing how much time elapsed across a reset. GPU power becomes available only after a valid positive interval on the current counter stream. A reset or unit change requires fresh movement before a flat observation can mean idle. [CPULoad](../Thermals/Sensors/CPULoad.swift) · [Apple XNU processor implementation](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/processor.c) · [GPUPower](../Thermals/Sensors/GPUPower.swift)

## Local recording

Keep the reducers separate. A daily peak rolls over by local calendar day and may attach a process name. A heat episode starts and recovers from observed heat or OS pressure and keeps up to eight completed summaries. A work session has user-controlled boundaries, measures coverage separately from estimated watt-hours, and excludes process names from its receipt. The alert trigger has its own sustain, cooldown and rearm rules. Sharing the observation boundary is useful. Sharing their thresholds or lifecycles would change what the records mean. [DailyPeak](../Thermals/DailyPeak.swift) · [HeatEpisode](../Thermals/HeatEpisode.swift) · [ThermalSession](../Thermals/ThermalSession.swift) · [HeatAlerts](../Thermals/HeatAlerts.swift)

`UserDefaults` stores bounded Codable records locally. Relaunch finishes and saves an active episode or session at its last observation. Existing keys and encodings remain compatible. Apple applies changes to the defaults object immediately and flushes to disk asynchronously. If a future feature needs high-volume history, crash-durable transactions or querying, it should define a retention and migration contract before introducing a separate store. [Apple UserDefaults documentation](https://developer.apple.com/documentation/foundation/userdefaults)

## Native presentation

AppKit owns the persistent status item, transient popover, activation and Carbon shortcut. SwiftUI owns the boards, visibility-scoped age display and sampling demand. The menu freshness timer can update accessibility and tooltip text while reusing unchanged image pixels. The field sits behind the layout alternatives, runs at up to 30 fps only while visible, and holds still for Reduce Motion, stale readings and deterministic snapshots. [StatusItemController](../Thermals/StatusItemController.swift) · [PopoverView](../Thermals/Views/PopoverView.swift) · [FieldHost](../Thermals/Updraft/FieldHost.swift)

Retain the SwiftUI shader integration. The 0.6.0 Release measurements on an M3 Pro put the open boards at about 10 to 18% of a core before the final RAM follower change. The plain 30 fps control already consumed 7 to 8%, and closed use was 0.2 to 0.3%. These are one-machine process measurements. They do not establish energy use or hardware coverage. A separately hosted renderer would require equivalent layout, accessibility and pixel verification and should start with an isolated benchmark if a new measured budget warrants it. [Shader feasibility and measurements](./redesign/shader-feasibility.md)

## Build, updates and release

XcodeGen generates the project from `project.yml`, which pins Sparkle and sets the minimum macOS release, signing settings and update verification options. Debug disables update checks. PR CI exercises hosted native tests, licenses and secret-free packaging, with a separate secret scan. Production signing and publication require the maintainer-approved environment. Sparkle checks the signed appcast and verifies the archive before extraction. The Homebrew tap release, cask, source tag and source release are separate writes, so successful signing alone is insufficient evidence that distribution finished. [Project specification](../project.yml) · [Native workflow](../.github/workflows/test.yml) · [Release runbook](./releasing.md) · [Sparkle verification settings](https://sparkle-project.org/documentation/customization/#security-settings)

## Confirmed failure cases

| Finding | Evidence | Status |
| --- | --- | --- |
| Board close and reopen overlapped two process scans. | Controlled `Monitor` test observed a maximum of two in-flight reads before the fix. The replacement now waits for the first read and discards its late result. | Fixed and tested. |
| A hot visible HEAT or CPU board also triggered periodic fallback scans. | At the six-second cadence a visible result can be older than the independent five-second reuse window. The same refresh requested both paths. | Fixed by visibility gating. Peak and alert attribution continue to use their shared fallback. |
| A recovered heat episode stayed active in stored defaults. | The test seeded an active episode and read the stored record after initialization, before collection. The previous path only saved again if another reading changed the recorder. | Fixed and tested. |
| CPU ticks and GPU energy could produce misleading readings after a discontinuity. | The old CPU math returned 150% with falling idle ticks and masked a per-core regression when other counters grew. The old GPU latch returned 0 W after a reset or unit change while the new counter was still flat. | Fixed and tested, including recovery. |

Refresh duplication was checked against `MonitorSamplingTests`, which exercises twenty concurrent requests sharing one active collection. RAM scan overlap was checked against `AppMemorySamplingTests`, which already exercises reopen and late publication. The stale-footer Retry is separate from the Retry in each board's missing-reading notice. [Sampling tests](../ThermalsTests/MonitorSamplingTests.swift) · [Footprint tests](../ThermalsTests/AppMemorySamplingTests.swift) · [Missing-reading notice](../Thermals/Updraft/UpdraftHistory.swift#L134)

## Open decisions and follow-ups

| Area | Decision or next observable check |
| --- | --- |
| Reading identity and freshness | Carry the measured source tier before choosing whether fallback PMU values should share die labels, history, or alert thresholds. Decide how companion values age during a stalled sample. [#124](https://github.com/radkode/thermals/issues/124) · [#125](https://github.com/radkode/thermals/issues/125) |
| Time and heat alerts | Use collection times consistently and define how missing temperature and pressure-only recovery affect alert rearming. Determine which duration contracts need monotonic elapsed time or an explicit sleep signal. [#119](https://github.com/radkode/thermals/issues/119) · [#126](https://github.com/radkode/thermals/issues/126) |
| Accessibility and focus | Use the plotted time window for spoken chart direction. Remove fabricated RAM percentages, activate only after successful popover presentation, and decide whether shortcuts follow the displayed letters or physical keys. [#120](https://github.com/radkode/thermals/issues/120) · [#123](https://github.com/radkode/thermals/issues/123) · [#121](https://github.com/radkode/thermals/issues/121) · [#122](https://github.com/radkode/thermals/issues/122) |
| Release recovery | Resume a partially completed publication with checks that bind the existing assets to the intended source revision. Verify against stubbed failure points first. [#118](https://github.com/radkode/thermals/issues/118) |
| Hardware and performance coverage | Use the existing native capture matrix and representative chips before changing reader or rendering strategy. Minimum-version runtime, GPU energy coverage and energy impact still need measurement. [#67](https://github.com/radkode/thermals/issues/67) · [#45](https://github.com/radkode/thermals/issues/45) |

Verification for this change covers the hosted macOS suites for the monitor, footprint lifecycle, CPU and GPU counters, heat episodes and attribution. It does not establish energy savings, real sleep behavior, older macOS runtime coverage or non-local sensor compatibility.
