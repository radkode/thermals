# Runtime verification

## Capture setup

Record the app version, build number, source revision or verified release artifact, hardware, macOS build, power source and workload. Confirm the PID belongs to that application path. Record startup separately, then allow at least two sampling intervals for each steady-state condition. Run the [process counter probe](./performance-2026-10-28/README.md#existing-app-counters) for at least 60 seconds per condition. Save raw counters, child CPU separately, and the actual start and end visibility. A process counter window cannot attribute battery watts or establish frame time.

The app emits signposts under subsystem `com.radkode.thermals`, category `Performance`. The Logging template records them. Use Instruments' Allocations or Animation Hitches in separate passes to limit tracing overhead.

```sh
xcrun xctrace record --template Logging --attach "$APP_PID" --time-limit 90s \
  --output build/runtime/thermals.trace
xcrun xctrace export --input build/runtime/thermals.trace \
  --xpath '/trace-toc/run/data/table[@schema="os-signpost"]' \
  --output build/runtime/signposts.xml
```

| State | Evidence to capture |
| --- | --- |
| Cold launch, then menu only | First collection and publication timings, followed by steady-state CPU, footprint and wakeups. Check the menu keeps fresh readings while the popover remains closed. |
| HEAT, CPU, Memory and Settings | Mark each entry. Check footprint intervals are specific to Memory. Report separate cold and warmed entry times and frame measurements for each board. |
| Dismissed and rapidly switched | Alternate 20 open and close cycles, switching among the three boards and Settings. Watch post-warmup footprint trends. An in-flight collection may finish after closing. New footprint intervals should wait for the next Memory entry. |
| 3-, 6- and 10-second rates | Capture at least 10 intervals per rate. Compare collection start times against the configured cadence and check that the freshness message still reacts to a stale reading. |
| Reduce Motion | Run the same open-board captures with Reduce Motion enabled. Verify the field is still and samples continue. Restore the original setting afterward. |
| Active recording | Run an explicit test session and check bounded preferences writes and energy coverage. Avoid using real saved sessions for experiments. |
| Physical sleep and wake | Capture a natural system sleep. Correlate the macOS power log with the app's `Will sleep`, `Did wake` and first new publication. Verify a history discontinuity and check that an active session excludes the sleep interval from coverage. |

## Evidence from 2026-12-01

Apple M3 Pro, Mac15,7, 12 cores, 18 GB, macOS 27.2.1 (26B131), AC power. Ordinary development workloads continued.

- The isolated, instrumented 0.6.1 Debug build used source base `8ce0a85` with the new signposts before the two sleep events were added. It recorded 15 sensor collections and 15 publications over 90 seconds. Sensor collection took 50.7 ms median (48.9 to 55.3 ms). Publication took 0.54 ms median (0.40 to 1.04 ms). Its menu ran and the trace showed no board entries or app-footprint intervals. These intervals measure collection and publication separately from SwiftUI or GPU drawing.
- The installed signed 0.6.0 build 13 used 0.63% of one core over 20.07 s, with zero recorded child CPU and 3.94 interrupt wakeups/s. Physical footprint started at 66.55 MiB and ended at 66.50 MiB, peaking at 175.33 MiB. Panel visibility was unverified, and this window is too short to assess retained memory. The corrected counter measured 7.77 CPU seconds over 8.03 seconds on a single-core calibration, and `ps` reported 7.93 CPU seconds over its slightly longer observation window. See [#114](https://github.com/radkode/thermals/issues/114).
- The installed 0.6.0 build 13 upgraded in place to 0.6.1 build 14 through its published Sparkle feed. Sparkle logged EdDSA verification of the feed and archive, whose SHA-256 matched the published zip. The running replacement matched the official executable and code directory hash, passed recursive signature and stapled-ticket validation, and Gatekeeper reported a notarized Developer ID. Update consent and app settings matched their pre-test values after relaunch. [0.6.1 release](https://github.com/radkode/thermals/releases/tag/v0.6.1)
- A 20.08-second counter window on the relaunched 0.6.1 app used 1.00% of one core and 0.075 seconds of child CPU, with 3.44 interrupt wakeups/s. Physical footprint finished at 30.03 MiB and reached 138.16 MiB at its highest. The two installed-version windows had different startup and workload conditions, so they do not establish a performance change.
- Native UI acquisition timed out. The interactive board, allocation and Reduce Motion matrix needs a successful native session. No natural sleep/wake occurred in this window, and Apple Silicon generations other than M3 Pro and the minimum supported macOS remain unverified. [#67](https://github.com/radkode/thermals/issues/67)

## GPU source check

This M3 Pro exposed `PerformanceStatistics` on `AGXAcceleratorG15X` via `IOAccelerator`. It included `Device Utilization %`, `Renderer Utilization %` and `Tiler Utilization %`. `GPU Activity(%)`, a fallback used in Stats, was absent. Inspect names and values with `ioreg -r -c IOAccelerator -a -d 1`. These keys are observations from the device. Apple documents different occupancy counters in Instruments. [Stats reader](https://github.com/exelban/stats/blob/master/Modules/GPU/reader.swift) · [Apple GPU performance documentation](https://developer.apple.com/documentation/xcode/analyzing-apple-gpu-performance-using-a-visual-timeline)

```sh
mkdir -p build/runtime
xcrun swiftc -O -parse-as-library Thermals/Sensors/{GPUPower,TemperatureSensors,SensorLabels}.swift \
  docs/performance-2026-10-28/GPUProbe.swift -o build/runtime/gpu-probe
build/runtime/gpu-probe > build/runtime/gpu-samples.txt &
probe=$!
sleep 5
build/runtime/gpu-probe --load
wait "$probe"
```

On this already busy machine, sampled device utilization was 89 to 92% before a 14-second Metal compute run, 97 to 99% under load and 66 to 77% after. Thermals' existing IOReport `GPU Energy` reader yielded 9.4 to 11.1 W before, 23.3 to 26.3 W under load and 12.2 to 15.9 W after. The first energy reading was unavailable until the counter advanced. The HID reader returned no usable GPU-labeled temperature across 22 samples. The renderer and tiler fields do not establish media-engine activity. These are system GPU readings under concurrent load. A quiet idle baseline, separate media-engine workload and more chip/OS combinations are still needed before selecting a GPU headline. [#45](https://github.com/radkode/thermals/issues/45)

## Heat history checks for 0.9.0

The [native construction probe](./performance-2026-10-28/README.md#implementation-probes) now measures both ranges on the same synthetic Heat workload. On an M3 Pro running macOS 27.2.1, ten Debug windows per range gave median synchronous construction times of 37.11 ms for three minutes and 41.17 ms for one hour. Offscreen raster medians were 16.08 and 16.30 ms. These measurements cover the test host only. Live frame timing, sustained resource use and battery impact need the capture matrix above.

For a native accessibility check without speech, inspect the running window from a separate accessibility client. In a synthetic Heat window using `PreviewMonitors.recordedHeat()`, the selected trait moved from three minutes to one hour. The chart exposed the peak range and both adjustment actions. Two increments read 47°C at 3:13:29 PM and 50°C at 3:13:59 PM, both from the CPU die. Decrement returned to the first peak. Switching back cleared the selected value. The active episode exposed the one-shot button and its recovery condition. These checks do not verify spoken output.

## VoiceOver in the popover

Use a running app with VoiceOver active. Record the app and macOS versions, the interaction and the words spoken for each step in [#139](https://github.com/radkode/thermals/issues/139). Use test workloads and keep private labels out of the report.

1. Open the popover, then use Command-1, Command-2 and Command-3. On each board, verify the selected tab, the main reading and its unit.
2. After two fresh samples, navigate to the history. Check the spoken trend and range. Use the adjustable actions to move both ways and listen for a time and value. On Heat, check the sensor name too. Pause through a sample interval to confirm the selected time stays put. Check the endpoints and an interruption.
   On Heat, switch from 3 min to 1 hr. Check that selection moves, the summary identifies the range of 30-second peaks and an adjustment moves to a recorded peak. Switch back and check that the old selection clears. Expand Heat now during an episode. Check the one-shot action, the stated recovery condition and the cancel action after arming. With macOS notifications blocked, check the link to System Settings.
3. Open Settings, use Back to readings, then repeat with Escape. Check that both return to the selected board.
4. With two test sessions saved, expand Compare sessions. Listen for the summary or coverage limit, then each metric with its previous value, latest value and change. Move away from the summary and wait for a new reading. Focus should stay where you left it.
5. Open Session history, choose an earlier run and activate Compare with latest. Verify the earlier and latest workload labels and the spoken change. Use All sessions to return to the list. Check that interrupted and missing readings are identifiable.
6. With a disposable clipboard, copy a test receipt. Check that the outcome is announced once and that no workload or process name reaches the clipboard. Start deleting a disposable session, cancel and confirm that it remains in the list.

The hosted arrow-key and scrolling tests exercise input and layout. On macOS 27, the test window's accessibility hit test returned an unlabeled group for the chart. These checks cannot establish what VoiceOver speaks.

## Repeat a session with the same workload

To check the comparison with real sensors, set `TEST_RUNNER_SESSION_COMPARISON_OUTPUT` to an absolute output filename and run the `ThermalsTests/SessionComparisonHardwareTests` suite with the normal Xcode test command. The test records two eight-second observation windows three seconds apart, starts and stops through Monitor, reloads both receipts from an isolated preferences suite and writes the readings and changes. Ordinary work on the Mac continues.

On 2026-12-08 on the M3 Pro, both windows showed eight seconds observed and zero seconds of serious/critical pressure. The first peak was 51°C with 0.02 Wh measured. The second was 52°C with 0.04 Wh. This pair illustrates short-window variation under an unchanged test procedure. Characterizing a particular build or render needs repeated runs of that workload.
