# 1.2.0-native: phase 1 diagnostic only

Original 0.6.4 SHA256: 3c62124853ee3631e701f674acca3a961cc8e04ee4d5251c30d14de1eef5636d.
Known-good py1: 9cf45bc17857053cc4e7893861fae52b1a2e61cfa5d4d53ac556faf119dcec62.
py2: a0460d24a3f4a3a4b2724898882cbcb4c9193db3ab982c0c6bd9f3937e1be51c.
Panel SHA256 in all three: 5f7dc3509e813e32be86a337343ad5b29bfdf4d4f9d321586c20c72c77b099c2.

Original native daemon imports Foundation, CoreFoundation, libobjc, libSystem. Original panel uses NSUserDefaults suite, string capacity, protect_bids array, synchronize; no proof that every app configuration is visible in the daemon context until device validation. Original launch arguments use /var/jb/usr/local/bin/swapfixd.native; py1 uses two bare path arguments. Original backup swapfix.backup.json differs from py1 constant swapfix.protect.backup.json. Original panel metadata principal class differs from exported class; preserve verified original rather than rewrite. Do not include original copyrighted binaries in the public source repository.

This stage builds a separate package com.swapfix.nativeprobe; it coexists with the existing SwapFix. No LaunchDaemon, no auto-start, no maintainer scripts, no configuration writes, no kernel primitives, no memory policy changes. The JSON diagnostic compares two known preference paths, reports ambiguity instead of guessing, validates the five capacity values and boolean/array types, counts app IDs without displaying them, reports public sysctl swap statistics. Legacy enable settings never trigger any action. It is not a complete replacement for the functional SwapFix daemon, nor does it test that the original panel works on the device. No Python on-device dependency; Python in CI is a build verification tool only. Next gate is observed config communication on the user's existing working version. Full native policy migration, on-device runtime and redistribution authorization remain unverified.
