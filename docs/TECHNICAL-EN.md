# LCME Technical Details

[日本語版はこちら → TECHNICAL.md](TECHNICAL.md)

This document explains how the implementation works, for developers. For installation
and usage, see [README-EN.md](../README-EN.md).

## Source layout

| File | Role |
|---|---|
| `Sources/MEMachVM.h` | Manually declares prototypes for `mach_vm_*` functions that the iOS SDK blocks with `#error` |
| `Sources/MemScanner.*` | Core region enumeration, scanning, narrowing, and read/write logic |
| `Sources/FreezeManager.*` | Write-loop freeze implementation |
| `Sources/MEOverlayPresenter.*` | Attaches the overlay to the target app's existing window as a child view controller |
| `Sources/MEOverlayViewController.*` | The toggle button and panel UI |
| `Sources/MEResultCell.*` | One row of the result list (address, value edit, freeze toggle) |
| `Sources/MEConstructor.m` | Auto-starts on dylib load via `__attribute__((constructor))`, several display triggers |
| `Sources/MEDefs.*` | Supported value types and constants (e.g. tolerance) |
| `Sources/MEDebugLog.*` | Lightweight diagnostic log for app-compatibility issues (writes to the target app's Documents/lcme-debug.log) |

## Why this works without a jailbreak

This tweak never uses privileged, cross-process APIs like `task_for_pid` or `ptrace`.
Because LiveContainer's TweakLoader loads the dylib **into the same process as the target
app**, calling `mach_vm_read` / `mach_vm_write` / `mach_vm_region_recurse` against
`mach_task_self()` (its own task port) is enough to read, write, and enumerate memory.
Operating on your own process is an ordinary, sandbox-permitted operation available to any
app — it requires no jailbreak and no special entitlement.

The iOS SDK header (`<mach/mach_vm.h>`) blocks these functions with `#error`, but the
actual symbols still exist in libSystem at runtime, so `Sources/MEMachVM.h` manually
declares just the prototypes, which is enough to compile and link.

## How scanning works

1. Enumerate every memory region of the target task via `mach_vm_region_recurse` (descending recursively through submaps as needed)
2. Only consider writable (`VM_PROT_WRITE`) regions
3. By default, restrict further to **anonymous (malloc-family) regions** — `share_mode == SM_PRIVATE` with no external pager — which keeps the scan fast and heap-focused. Turning on full scan removes this restriction
4. Read each region in 4MB chunks via `mach_vm_read`, scanning at a stride equal to the type's byte size (numeric types) or byte-by-byte (strings). Each chunk overlaps the next by `type size - 1` bytes so matches spanning a chunk boundary aren't missed

Comparison rules differ by type:

- Integers and strings: exact match (`memcmp`)
- Float/double: fuzzy match with a small tolerance (`MEFloatTolerance` = 0.01, `MEDoubleTolerance` = 0.0001), similar to GameGuardian's fuzzy comparison
- Range search (min–max): the candidate bytes are converted to `double` and compared against the range. Int64/UInt64 can lose precision past 2^53, but this is not an issue for typical in-game values

Narrowing re-reads only the addresses already in the candidate list rather than rescanning
memory, so it stays fast even with many candidates.

### Unknown value search

With no target value given, every candidate in the scanned region is captured as-is
(`captureAllValuesOfType:fullScan:`), and the value read at capture time is stored as
`MEMatch.snapshotValue` (`double`). Because this matches every slot regardless of value,
the candidate count can explode (a heap of tens of MB can yield millions of slots), so it's
capped at `MEMaxUnknownScanCandidates` (200,000) as a safety valve.

Narrowing is handled by `narrowMatchesByChange:condition:deltaString:`, which re-reads each
candidate's address and compares the current value against `snapshotValue` (the previous
value) per condition:

| Condition | Check |
|---|---|
| Increased | `current > previous + tolerance` |
| Decreased | `current < previous - tolerance` |
| Changed | `\|current - previous\| > tolerance` |
| Unchanged | `\|current - previous\| <= tolerance` |
| Increased by an amount | `\|(current - previous) - delta\| <= tolerance` |
| Decreased by an amount | `\|(previous - current) - delta\| <= tolerance` |

Candidates that satisfy the condition have their `snapshotValue` updated to the current
value before being returned, so repeated narrowing rounds reproduce GameGuardian's
"unknown value → increased/decreased" workflow. String is out of scope for this whole
feature (returns an empty array).

## How freeze works

`FreezeManager` runs a repeating `dispatch_source` timer (100ms interval) that rewrites
every registered address via `mach_vm_write`. It uses a **write-loop** rather than thread
suspension, because suspending the app's UI thread from an in-process injection would also
freeze the overlay itself, making it impossible to unfreeze. The entry array is accessed
from both the main thread (UI) and the timer thread, so it's protected with `@synchronized`.

## How the overlay attaches (why not an independent UIWindow)

The overlay originally used an independent `UIWindow` (created via `initWithFrame:`)
layered on top at a very high window level. Testing on a real device revealed that apps
declaring `UIApplicationSceneManifest` (common for Unity-based apps) can simply not render
a `UIWindow` that isn't attached to any `UIWindowScene` (reproduced with the Unity game
com.noorgames.timbercraft). Trying to detect scene support via `connectedScenes` wasn't
reliable either: even scene-based apps can have zero connected scenes at the exact moment
`UIApplicationDidFinishLaunchingNotification` fires, so timing-based detection gave false
negatives.

`MEOverlayPresenter` therefore never creates an independent `UIWindow`. Instead it
**attaches to the target app's own existing window as a child view controller** — it finds
the key window via `UIApplication.windows` and calls `addChildViewController:` on that
window's `rootViewController`. `UIApplication.windows` is deprecated as of iOS 15 (in favor
of `UIWindowScene.windows`), but it remains one of the few ways to find the key window
across both scene-based and classic apps, and it still works on iOS 15+ in practice. This
design follows the same pattern used by other floating-UI tweaks, e.g.
[SatellaJailed](https://github.com/Paisseon/SatellaJailed)'s `WindowHook` /
`UIViewController.add(_:)`.

Without an independent `UIWindow`, there's no `windowLevel` to rely on for staying on top,
so `MEOverlayViewController` re-asserts itself as the frontmost sibling in its superview
every second, so it doesn't get buried under views the target app adds later.

## UI implementation notes

- **Pass-through taps**: `MEPassthroughView` (the root view of `MEOverlayViewController`)
  overrides `hitTest:withEvent:` and returns `nil` whenever the hit view is itself (i.e.
  empty space outside the panel/toggle). This tells UIKit to route the touch to the sibling
  view below it in the same parent (the target app's own view), so anything outside the
  panel passes straight through
- **Live-updating candidate list**: while the panel is open, values are refreshed every
  0.5s. Naively calling `UITableView reloadData` triggers cell reuse (dequeue), which broke
  `firstResponder` state (and dismissed the keyboard) even for a cell currently being
  edited. This was fixed by directly rewriting the currently visible cells instead
- **Tap detection**: dragging the toggle button uses a `UIPanGestureRecognizer`, but that
  recognizer never transitions to `Began`/`Ended` (and so never fires its callback) unless
  the touch moves past a minimum distance. So plain taps are detected via the standard
  `UIButton` `touchUpInside` event instead

## Explicitly out of scope

- Pausing/resuming the whole game (in-process injection would also freeze the UI/overlay;
  per-value freeze is used instead by design)
- Advanced features like code patching, pointer-chain scanning, memory dumping, or a Lua
  scripting engine (out of scope in favor of staying "simple, iOS 26, LiveContainer")

## Building from source

```bash
export THEOS=~/.theos
make
```

Output: `.theos/obj/debug/LCMemEditor.dylib`. For a release build, use `make FINALPACKAGE=1`.
