# Original daemon and RootHide static compatibility audit

2026-12-08. Inspected uploaded original 0.6.4 DEB and guide again without running package code. Compared package metadata and Mach-O load commands to the existing frozen read-only diagnostic. No original binary, private offsets, privileged implementation or user data distributed.

## Source identity
- Original DEB: SHA-256 3c62124853ee3631e701f674acca3a961cc8e04ee4d5251c30d14de1eef5636d.
- Guide: SHA-256 fc84e60fed3a7d3b9a1233cbec44f04ef7372c7feb10667fc9db0a3824a5afc8. Identical to previous copy.
- Original daemon: 73584 bytes, SHA-256 5cd4dc0ac211f180a50e5964aef296da70511670b7cac67d6a23777fa21d95e3; panel: 97920 bytes, SHA-256 5f7dc3509e813e32be86a337343ad5b29bfdf4d4f9d321586c20c72c77b099c2.
- Both ARM64e Mach-O, iOS platform, min OS 16.0, SDK 16.4; signed load command present (not verification of signature authorization). Original daemon links Foundation, CoreFoundation, Objective-C runtime, libSystem. Runtime dynamic loading and system-specific privileged interface references present, so ordinary load-command dependencies alone are not a full dependency list. No Python runtime declared in original package. No source or redistribution license found in archive.

## Compatibility findings
- Embedded README and device identifiers in daemon indicate verified reference iPhone14,6 / 20B101; target is iPhone15,3 / 20F66. README makes fallback claims for other devices, but those claims do not constitute target verification. Guide warns of device-specific kernel changes and crash/reboot risks. Do not use original package as a validated target backend.
- Original payload rooted at /var/jb; package declares firmware >=15.0 although executable min OS is 16.0. RootHide developer docs explain randomized jailbreak root and path compatibility; this is a packaging concern distinct from policy capabilities. Existing RC1 RootHide configuration read was verified separately. Neither path support nor successful compile establishes access to privileged policy interfaces.
- Original Root.plist specifies capacity picker, whole-app swap switch, protected-app picker. Binary contains swap_gb, swap_all_apps, protect_bids. RC1 parses that schema; this establishes data compatibility only.
- Original bundle uses UIKit, Foundation, CoreFoundation and Objective-C runtime. Package requires PreferenceLoader. Original service metadata enables automatic startup and restart. Static maintenance-script inspection confirms failure masking, so successful dpkg status cannot prove service health.
- Frozen RC1 DEB SHA-256 a5c148eefa71fefe90969604e7a73e2c1a675295049264de5c25a0a31bd4f1cb, independently reconfirmed; firmware >=16.0, single diagnostic executable, no UI/service payload. No changes.
- Prior target evidence: direct swap statistic access denied, shell statistic separate, historical settings readable, original package/service absent in queried scope. No actual expansion or App protection verified.

## Outcome
No documented supported target policy interface identified by this review. Do not equate a RootHide packaging adaptation, app-local memory notifications or private interface references with validated global policy support. Release NO-GO for complete SwapFix. Retain existing diagnostic and lab evidence; no further duplicate test builds warranted. Remaining external dependencies are source/redistribution authorization, target-supported policy implementation and independently established device lifecycle/rollback evidence. No device operations, permission changes, new DEB or code changes.

Public background references (current docs, not proof of target-specific support):
- https://github.com/RootHide/Developer/blob/main/README.md
- https://github.com/RootHide/Developer/blob/main/roothide.md
- https://developer.apple.com/documentation/uikit/responding-to-memory-warnings
- https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.kernel.increased-memory-limit
