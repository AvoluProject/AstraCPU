# AstraCPU child-process preflight

**Status: the diagnostic helper is connected to Settings → Engine Center and APK packaging is configured. A real-device run is still pending. No iOS boot is claimed.**

AstraCPU is a PIE executable, not a JNI shared library. It must not be passed to `Native.setEngineLibraryPath()`, `System.loadLibrary()`, or `EngineSlots.activateCandidate()`. Those APIs belong to the existing QEMU iOS Portable ABI runtime.

Android-side implementation:
- `Android/app/src/main/java/org/lighttouch/android/Aarch64EngineProbe.kt`
- `Android/app/src/main/java/org/lighttouch/android/AstraCPUBundle.kt`
- `Android/app/src/main/java/org/lighttouch/android/AstraCPUScreen.kt`
- `Android/app/src/test/java/org/lighttouch/android/Aarch64EngineProbeTest.kt`

The Engine Center verifies the executable against its packaged manifest, checks the ARM64 ABI and SHA-256, stages the declared third-party libraries into app-private storage with per-file SHA-256 verification, then runs three fixed, bounded diagnostics:
1. `--version`
2. `-machine help`
3. `-accel help`

Each command has an 8-second default timeout (15-second hard maximum), merged stdout/stderr and a 32 KiB output cap. A timed-out process is killed and reported as a failure. The process receives an `LD_LIBRARY_PATH` containing the app's native-library directory and app-private dependency directory. No user-provided command or shell is used.

## Packaging contract

- Gradle property `aarch64EngineRoot` points to `build/android/aarch64-tcg/arm64-v8a`.
- The executable is staged as an extracted arm64-v8a native-library file solely so Android installs it with executable permissions. It is still launched with `ProcessBuilder`, never loaded through JNI.
- The manifest and shared-library sidecars are packaged as APK assets. Sidecars are copied to `files/astracore/lib` after filenames, sizes and SHA-256 values are checked against the manifest.
- The standalone engine remains separate from the legacy `EngineSlots` ABI and does not modify existing guest records, firmware or writable guest storage.

## Acceptance gates

1. Build the full APK with the new packaging property and inspect APK entries and ELF metadata.
2. Install it on an ARM64 Android device and run all three Engine Center checks.
3. Run the deterministic generic AArch64 `virt` guest smoke test; capture the UART marker and resource use.
4. Add a supervised QMP lifecycle adapter and prove clean cancellation and shutdown.
5. Only after generic guest execution is repeatable, begin the separate D22/T8015 board model and firmware handoff work.
6. Validate display, touch, storage and iOS milestones independently before making any iPhone X boot claim.

Even all three diagnostics passing proves only that the QEMU process starts and advertises its compiled machine and accelerator options. It does not prove the iPhone X/T8015 machine, the iOS 11 kernel, launchd, SpringBoard, display or touch.

Root and hybrid engine support are intentionally deferred. AstraCPU remains the single active engine for the iPhone X research track; Archive Core is retained only as a legacy compatibility runtime for existing classic-device records.
