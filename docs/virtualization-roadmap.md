# PocketVM virtualization roadmap

**Research checked:** 2026-11-26  
**Status:** Architecture research plus a UI-facing engine contract. PocketVM does not currently boot a guest OS.

## Executive decision

Build the first real engine around **QEMU system emulation for an AArch64 Linux guest**, with a deliberately small virtual machine (serial console first, then display and networking). Keep the React Native/Expo app as the management UI and put all native execution behind a platform-specific engine interface.

For iOS, the realistic baseline is a **JIT-less interpreter/emulation mode**, not hardware virtualization. A faster JIT-enabled mode may be explored only as an optional, device- and signing-dependent path; it must never be required for the normal signed build.

## Platform constraints

### iOS

- Apple's public Virtualization framework is a Mac API, not an iOS VM API. It supports Linux guests on Apple silicon and Intel Macs; Apple's documented macOS-guest path is specifically for Apple silicon Macs: https://developer.apple.com/documentation/virtualization and https://developer.apple.com/documentation/virtualization/virtualize-macos-on-a-mac.
- UTM's architecture notes explicitly say that Apple's Hypervisor.framework is not available on iOS. UTM uses QEMU for iOS and has a custom ARM64 TCTI path for JIT-less execution: https://github.com/utmapp/UTM/blob/main/Documentation/Architecture.md.
- UTM's iOS installation guide distinguishes its JIT-enabled sideloaded build from UTM SE, which uses a slower interpreter and does not require JIT. It also notes that JIT availability depends on the device, iOS version, and JIT-enabling/signing method: https://docs.getutm.app/installation/ios/.
- Apple's platform security documentation explains that writable-and-executable memory is tightly controlled on iOS/iPadOS and uses an Apple-only dynamic-code-signing entitlement: https://support.apple.com/en-ae/guide/security/sec15bfe098e/1/web.
- Therefore, an ordinary App Store-compatible IPA must not assume it can generate executable code at runtime. A profile saying "ARM64" does not mean the guest can run at native speed.

**PocketVM decision:** first target an interpreter-backed QEMU ARM64 system emulator, and benchmark it before promising usable desktop performance. Do not design the app around a private entitlement or a JIT workaround.

### QEMU execution model

QEMU's TCG is a dynamic translator that translates guest instruction blocks to host instructions. That is the fast JIT-style path; it is not automatically available in every sandbox. QEMU's documentation describes the translator and generated translation blocks: https://www.qemu.org/docs/master/devel/tcg.html.

UTM is a useful implementation reference because its iOS architecture uses a custom ARM64 TCTI/JIT-less path, while its macOS architecture can use QEMU with Hypervisor.framework. UTM's notes also describe an iOS-specific process model: QEMU runs its main loop on a pthread, rather than assuming it can spawn arbitrary child processes. PocketVM should study the current upstream and UTM fork diffs before choosing code to reuse.

### JIT-less QEMU choices: TCI versus TCTI

These are related but distinct backends, and PocketVM must not treat them as interchangeable:

- **TCI (Tiny Code Interpreter)** is QEMU's generic interpreter for TCG operations. QEMU documents enabling it at configure time with `--enable-tcg-interpreter`. It is a useful portable correctness baseline, but QEMU's own notes warn that it is slow and not widely tested for every host/guest combination: https://github.com/qemu/qemu/blob/master/tcg/tci/README.
- **TCTI** is a separate threaded-code approach. UTM's architecture documentation identifies its custom ARM64 TCTI backend as a JIT-less iOS feature. A QEMU developer RFC dated 2025-07-22 describes the AArch64 TCTI backend as precompiled gadgets threaded together at runtime and says the patch was ported from QEMU 5.2 to 10.0, with a possible future rebase to mainline: https://github.com/utmapp/UTM/blob/main/Documentation/Architecture.md and https://lists.nongnu.org/archive/html/qemu-devel/2025-07/msg05392.html.
- UTM's iOS development guide exposes separate `ios-arm64` and `ios-tci-arm64` dependency targets and builds the SE scheme separately. This confirms that its JIT-less distribution is a distinct native build configuration, not a runtime toggle: https://github.com/utmapp/UTM/blob/main/Documentation/iOSDevelopment.md.

**PocketVM consequence:** validate the guest/device model with ordinary QEMU TCG on Fedora/Linux, but do not make generic TCI the intended iOS performance path. For iOS, the stronger target is a pinned TCTI-capable QEMU fork with the required in-process/shared-library iOS patches. Keep generic TCI as a portable correctness fallback. Pin the exact QEMU revision and patchset; do not assume TCTI or the iOS shared-library options exist in arbitrary upstream QEMU releases.

### Shipping iOS ARM64 reference checked 2026-11-27

A current published implementation removes much of the guesswork: Handset's technical documentation describes a shipping iOS app running an **AArch64 Linux 6.19.8 guest** on QEMU's `virt` machine using a UTM QEMU fork tagged `v10.0.2-utm` and its TCTI backend. The documented design uses one Cortex-A53 vCPU, virtio block/network/9p, a PL011 serial console, and a separate QMP control socket. QEMU runs in-process on a dedicated pthread; the UI communicates over Unix socketpairs. The fork adds `--enable-shared-lib` and `--enable-tcg-threaded-interpreter`; ordinary upstream QEMU is not a drop-in replacement for that iOS build. See [Handset's published emulation architecture](https://www.gedpk3.com/software/handset/docs/architecture/).

The same reference reports substantial trade-offs: its device-specific guest RAM ceilings range from 256 MB to 1 GB, and its measured TCTI CPU workload was 5.6x slower than Mac M4 TCG+JIT while boot was 2.8x slower. It reports that additional emulated AArch64 vCPUs can reduce performance because of emulator-side atomic synchronization. These are that product's measurements and limits, not universal iOS guarantees, but they justify starting conservatively with one vCPU and low RAM, then measuring on actual hardware.

[tctiSH](https://github.com/tctiSH/tctiSH) is another useful public implementation reference for the TCTI approach and a forked QEMU build. Its documented build requires Nix, Xcode, an Apple container runtime, and recursive submodules; its app is primarily aimed at x86_64 guests, so it is not a ready-made AArch64 PocketVM module. Treat both projects as architecture/build references, not code to copy without a component-by-component license review. The tctiSH top-level MIT license does not replace the licenses of its QEMU fork and other submodules.

**Revised iOS prototype target:** one AArch64 vCPU, conservative RAM (PocketVM defaults to 256 MB on iOS), QEMU `virt`, qcow2/virtio block, PL011 serial terminal, QMP lifecycle control, and optional libslirp networking after a basic boot succeeds. No graphical desktop, USB passthrough, or background execution in the first proof of concept.

### macOS guests

- Apple's supported macOS VM workflow is provided by Virtualization.framework on a Mac host; Apple documents configuring a macOS guest with the framework's macOS platform configuration.
- UTM's documented macOS path uses Virtualization.framework, while its iOS path uses QEMU. This is a different host capability, not a feature that can be switched on for an iPhone.
- **PocketVM iOS will not promise macOS guests.** Keep macOS guest support out of the initial mobile roadmap. Revisit it only if a separate macOS-hosted PocketVM app is built and tested on Apple hardware.

## Proposed architecture

1. **React Native UI:** VM profiles, image library, console/viewer, and user-facing status.
2. **Persistent VM model:** stable VM ID, guest architecture, RAM, vCPU count, disk capacity, boot media references, and engine-specific configuration. Keep file metadata separate from the engine's runtime state.
3. **Native engine contract:** `src/engine/VMEngine.ts` defines getCapabilities, prepare, start, pause, resume, stop, and dispose. The Machines UI now checks engine availability and AArch64 support, builds a typed Linux ARM64 configuration from the saved VM profile and attached media URIs, then calls prepare before start. The current adapter is deliberately unavailable and reports that no runtime is installed; a real native adapter and structured progress/error events remain future work.
4. **Linux/Android development adapter:** first prove the minimal QEMU system-emulation core in a buildable Linux/Android harness, with one AArch64 guest, serial console, and one virtio block device. Keep GUI acceleration and networking out of the first milestone. This gives the project a testable native core without requiring a Mac.
5. **iOS adapter:** add a separate Swift/Objective-C++ bridge around the same minimal QEMU core. Use the interpreter/JIT-less path as the baseline; do not assume Hypervisor.framework or runtime code generation is available. Validate the native build through EAS/cloud macOS runners and real iPhone testing.
6. **Image store:** the UI now keeps one installer ISO reference separate from one writable-disk reference per VM, copies each into app-private storage, and cleans up replaced/removed files after saving the new profile state. A reusable cross-VM media library, multiple drives, disk creation/resize, and snapshots remain future work.

## Linux-hosted AArch64 guest smoke test (added 2026-11-28)

PocketVM now has a reproducible CI proof-of-boot harness in `.github/workflows/qemu-aarch64-smoke.yml` and `scripts/ci/qemu-aarch64-smoke.sh`.

The workflow pins Buildroot **2026.08.2**, selects its maintained `qemu_aarch64_virt_defconfig`, builds the ARM64 kernel and ext4 root filesystem, and launches them with `qemu-system-aarch64` on an Ubuntu x86_64 runner. The smoke script waits for the Buildroot serial login prompt from the QEMU `virt` machine using one Cortex-A53 vCPU, 512 MiB RAM, a PL011 serial console, and a virtio block device.

This is a useful first integration gate: it exercises a real AArch64 Linux kernel and root filesystem under QEMU system emulation, including the serial and virtio-disk path. It is **not** an iOS build, does not test TCTI, does not establish mobile performance, and does not connect QEMU to the Expo app. The first GitHub Actions result is still pending; do not treat the harness as passed until its run is green.

The Buildroot reference command and expected login prompt are documented in the upstream [AArch64 QEMU board README](https://github.com/buildroot/buildroot/blob/master/board/qemu/aarch64-virt/readme.txt). The selected Buildroot release is listed as stable on the [official downloads page](https://buildroot.org/download.html).

## First guest target

Start with a small AArch64 Linux image on QEMU's generic virt machine, using one vCPU, conservative RAM, a serial console, and virtio storage. Avoid a full graphical desktop initially. The first acceptance test should be: create a profile, import a known ARM64 Linux kernel/rootfs and writable qcow2 disk, boot to a login prompt, send keyboard input, shut down cleanly, and boot again with persistent disk state.

## Milestones

- [x] Keep the UI honest that VM start is not implemented.
- [x] Copy imported media into app-private storage and persist file metadata.
- [x] Separate each VM's installer ISO from its writable virtual-disk attachment, including migration of older single-image profiles.
- [x] Add a typed native engine lifecycle interface and an explicit unavailable adapter; keep it disconnected until a real native build exists.
- [x] Route the Start action through engine capability checks and a complete AArch64 Linux prepare configuration before requesting start.
- [x] Add a Settings media-integrity audit for missing attachments and saved-versus-actual file-size mismatches.
- [ ] Add a reusable cross-VM media library, multiple drive slots, and virtual-disk creation/resize.
- [ ] Get the new Linux-hosted AArch64 QEMU/Buildroot boot smoke test green, then benchmark the interpreter and validate the JIT-less iOS port on a device.
- [ ] Add serial console and lifecycle handling, then storage/network devices.
- [ ] Investigate optional JIT separately, with an explicit compatibility matrix and no dependency on it.
- [ ] Reassess macOS guests only for a future Mac-hosted product.

## Licensing and engineering gate

QEMU and UTM contain components under multiple open-source licenses. Before copying UTM-specific code or distributing a bundled engine, inventory every component, preserve notices, and confirm the exact license obligations. A QEMU integration is a native build project, not a JavaScript-only change.

## Sources

- Apple Virtualization framework: https://developer.apple.com/documentation/virtualization
- Apple macOS guest support: https://developer.apple.com/documentation/virtualization/virtualize-macos-on-a-mac
- Apple platform runtime security: https://support.apple.com/en-ae/guide/security/sec15bfe098e/1/web
- UTM architecture: https://github.com/utmapp/UTM/blob/main/Documentation/Architecture.md
- UTM iOS installation/JIT matrix: https://docs.getutm.app/installation/ios/
- QEMU TCG internals: https://www.qemu.org/docs/master/devel/tcg.html
