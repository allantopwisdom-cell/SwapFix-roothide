# Phase 9 — MemoryBackend feasibility and release decision

Evidence baseline: native-service-lab commit 4c3cc1e41a27be74a946d04e1bdfe7bd4c846bae; CI 48059643108 all five jobs successful (12 C model, 16 native integration, 12 inert package contract, 1 host dpkg lifecycle, 8 object checks). Pinned SDK directory labeled 16.5 reports actual metadata 16.4; modern SDK 18.5. Deployment target 16.0. This does not establish actual device service execution.

## Public API feasibility (reviewed 2026-12-08)
- Memory pressure notifications: notify applications to reduce their own memory use. Not a global swap setter.
- os_proc_available_memory: current app memory headroom, not system swap capacity.
- Jetsam reports: diagnostic evidence of system process termination, not a protection control.
- Increased Memory Limit: supported-device entitlement concerning an app's own memory limit, not arbitrary other apps.
- sysctlbyname: generic system parameter interface. Public documentation of the function is not authorization to access or modify a particular parameter.
- BackgroundTasks: system-selected execution, not a guaranteed persistent service.

Sources:
https://developer.apple.com/documentation/uikit/responding-to-memory-warnings
https://developer.apple.com/documentation/os/os_proc_available_memory
https://developer.apple.com/documentation/xcode/identifying-high-memory-use-with-jetsam-event-reports
https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.kernel.increased-memory-limit
https://developer.apple.com/documentation/kernel/1387446-sysctlbyname/determining_system_capabilities
https://developer.apple.com/documentation/backgroundtasks/choosing-background-strategies-for-your-app

## Target-specific evidence and decision
The RC1 probe could read historical configuration but direct vm.swapusage returned EPERM. Separate shell observations showed allocated swap, not a verified configured ceiling or protection policy. The queried device had no original SwapFix package/service. This is not evidence that the full feature is impossible in every environment; no supported, authorized, target-verified interface establishing equivalence has been identified in this review.

Preserve RC1 and existing laboratory baseline. No production MemoryBackend implementation, no automatic service, no privilege expansion, no system writes, no new device DEB. Full native feature release: NO-GO. Read-only diagnostic baseline: already verified for its limited scope. Any optional supported application-local memory diagnostics must be described as a different product and cannot be represented as SwapFix expansion or App protection. No additional repetitive simulation phases are warranted.

Release blockers: documented supported interface for global swap and other-app protection; authorized panel integration; actual device service lifecycle and rollback; verified real policy behavior. No invented statistics or conflation of stored preferences with applied policy. No actual kernel changes or attempts to circumvent permission errors.
