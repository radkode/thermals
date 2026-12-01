# Shader feasibility for the Updraft fields

Findings of the spike for [#91](https://github.com/radkode/thermals/issues/91), run on 2026-11-29. The code and its CI run are preserved in the closed draft PR [#96](https://github.com/radkode/thermals/pull/96).

## Decision

The fields are built with SwiftUI shader effects (`ShaderLibrary`, `colorEffect`, `layerEffect`, `distortionEffect`), not an `MTKView` or `CAMetalLayer` host.

The deciding fact is the snapshot suite. `ImageRenderer` draws SwiftUI shader output, so `PopoverSnapshotTests` keeps seeing the whole popover. An AppKit-backed view renders there as the placeholder for unsupported content, so a Metal view would vanish from every snapshot.

## Budget

- **30 frames per second while the popover is visible, and no frames otherwise.**
- The schedule must set `minimumInterval` explicitly. Uncapped, it follows the display and ran at about 119 fps on a 120 Hz panel.
- The schedule must be paused from the popover's visibility. A window that is covered or ordered out keeps ticking and costs the same as a visible one.

## What was measured

Machine: M3 Pro, macOS 27.2.1, 2x display, Debug build, under heavy unrelated load, so the ranges are rough. The field was 400 x 780 pt with four octaves of value noise and loops over 32 sources and 14 rectangles per pixel.

| Phase | Frames per second | Process CPU, of one core | Process GPU time |
| --- | --- | --- | --- |
| Paused | 0 | 0.2 to 0.5% | 0% |
| Shader field at 30 fps | 30 | 8.5 to 11.2% | 1.7 to 3.7% |
| Shader field at 60 fps | 60 | 10.6 to 16.1% | 3.8 to 6.6% |
| Plain colour fill at 30 fps, as a control | 30 | 7.6 to 10.6% | 0% |
| Plain colour fill at 60 fps, as a control | 60 | 8.6 to 11.5% | 0% |

The control costs nearly as much CPU as the shader, so the CPU is SwiftUI redrawing each frame and the shader adds little.

## What works

- **Live rendering.** `colorEffect` draws identically in an `NSHostingView`, an `NSHostingController`, and an `NSHostingController` inside a dark `NSPopover`.
- **Text effects.** `layerEffect` and `distortionEffect` apply to `Text`, which is what the refracted reading on RAM needs.
- **Uniform arrays.** `.floatArray` arguments arrive intact up to at least 16,384 floats. The design needs under 200.
- **Snapshots.** `ImageRenderer` draws all three effects, and a fixed `time` gives byte-identical output across repeated renders in one process.
- **CI.** The `macos-26` runner (Xcode 26.6, build 17F113) compiled the `.metal` source, linked `default.metallib` into the app bundle, and drew the probe in `ImageRenderer` with the same pixel values as the local machine.
- **Project setup.** A `.metal` file under `Thermals/` is picked up by `sources: - Thermals`. `project.yml` needs no change.

## What to watch for

- **The Metal Toolchain is a separate Xcode component.** Without it the build stops with `cannot execute tool 'metal' due to missing Metal Toolchain`. Install it with `xcodebuild -downloadComponent MetalToolchain`; no sudo is needed. The runner image installs it today, but its README does not list it, so that is an undocumented property of the image.
- **`cacheDisplay` cannot see shader output.** It returns the unshaded view. The native capture in `RenderingPerformanceTests` is therefore blind to the fields; a window server capture sees them.
- **Antialiased text differs slightly between machines.** The runner and the local machine agreed exactly on the probe's solid pixels and differed by a few pixels in text ink counts. Compare renders within one run, never across machines.
- **An early render shift exists independently of shaders.** See [#97](https://github.com/radkode/thermals/issues/97). Byte comparisons should settle first or allow a small tolerance, and should assert the field is not uniform so a blank render cannot pass.
- **A shader field shifts once more, at its third render.** Found while building the foundation ([#99](https://github.com/radkode/thermals/issues/99)): `ImageRenderer` draws a view with a shader field identically twice, then about two hundred bytes move by one level on the third render and stay there. It follows the render count, not the clock: the bare shell and the whole popover each shifted at their own third render. Views without a shader did not shift. Render a view four times before taking the image a byte comparison starts from; `UpdraftTests.settled` does.
- **A periodic `TimelineView` around a field doubles its cost.** Found while building HEAT ([#101](https://github.com/radkode/thermals/issues/101)). The popover's once-a-second `TimelineView` made each field frame recheck all of its content, although bodies still ran only once a second. A profile showed `AG::Graph::propagate_dirty` and `TimelineView.UpdateFilter`. Giving the field an `NSHostingView` of its own did not help. Replacing the `TimelineView` with a clock that sets `@State` did. Debug build on the machine above, percent of one core: HEAT open fell from 20 to 22 down to 12, against 9 for the shell and field alone, and the closed popover from 1 to 3 down to 0.3.
- **What each open board costs.** Measured in [#104](https://github.com/radkode/thermals/issues/104) on the same M3 Pro, Debug build, while other work was running. CPU is percent of one core. GPU is the app's share, read from `AGXDeviceUserClient` as in the spike; `TASK_POWER_INFO_V2` reports zero here. HEAT: 13 to 14% CPU, 6 to 7% GPU. CPU with 12 cores: 13% CPU, 6 to 7% GPU. CPU with 48 cores: 14% CPU, 10 to 11% GPU. RAM ([#106](https://github.com/radkode/thermals/issues/106)), measured in a later run where HEAT used 13 to 14% CPU and 3% GPU: 14 to 17% CPU and 4 to 6% GPU. Its number has its own 30 fps timeline to follow the water. Compare boards only within one run, because GPU share changes with what else the Mac is doing. Closed: 0.3% CPU, 0% GPU. Any open board also raised the window server's GPU share from about 20 to 23% to 41 to 49%, and how much of that comes from the field has not been separated out. All of this is above the spike's figures for its simpler field, so a Release build was measured on 2026-11-30, with the results [on #90](https://github.com/radkode/thermals/issues/90#issuecomment-7286225992). Release cost 10 to 12% CPU for HEAT and CPU, and 12 to 18% for RAM. A plain color at 30 fps cost 7 to 8% by itself, the closed new popover 0.2 to 0.3%, and the open split-flap popover 1.1 to 1.5%. RAM was measured before its number stopped following water that cannot reach it.
- **Shader conventions.** `position` is in points with y pointing down. Returned colour is treated as sRGB-encoded. Pointer arguments need an address space (`device const float *`). Functions are stateless and single pass, so there is no feedback between frames. An empty array must be guarded in the shader. `Shader.compile(as:)` needs macOS 15, and the app targets macOS 14.

## Not verified

- GPU power and whole-machine energy, which need `sudo powermetrics`.
- Reduce Motion. The system setting was off and was not changed.
- A Release build's cost.
- macOS 14 and 15 at run time. Everything ran on macOS 27.2.1 locally and on the `macos-26` runner.
- 1x displays.
