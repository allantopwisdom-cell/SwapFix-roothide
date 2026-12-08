# diag2 integration readiness gate

Status: preparation only. diag1 device screenshot confirms dpkg install, version 1.2.0~diag1, executable under /usr/local/bin, 18 isolated checks, iPhone15,3 / 20F66 and sysctl swap total 640 MiB / used 1 MiB. Full probe JSON is not visible. No device configuration communication result can be inferred.

Local recheck: diag1 archive checksum matches CI manifest. Its only regular payload file is usr/local/bin/swapfix-native-probe. Package com.swapfix.nativeprobe has firmware >=16.0 as its only dependency and no maintainer scripts or service. Original 0.6.4, py1 and py2 have identical five preference panel/loader file hashes; executable SHA256 5f7dc3509e813e32be86a337343ad5b29bfdf4d4f9d321586c20c72c77b099c2.

Reference review: weishifashao-cloud/swapfix-ios17, daemon/main.m blob 8ec3687cef9a70cc5385642d59527190f974d580, prefs/SwapFixRoot.m blob cd37f7ff40d13cadcb9709003721d80b09d4ab6b. Reference uses different preference domain, numeric capacity, separate enable marker and home environment handling. No source copied. Do not assume license or iOS 16 compatibility.

Gate: collect existing diag1 report and exit status on device without changing existing SwapFix settings. Require targetMatch true, candidate_found, selectedPreference.preferences.valid true, capacityPresent true and capacityGiB matches the existing UI, protectedAppCount matches the existing UI. candidate_found alone is only a readable file result, not validation. If capacityPresent false the diagnostic defaults to 2 GiB and cannot prove persisted communication. If two distinct candidate files are present, resolve ambiguity before selecting any. If no readable file, inspect errors before any path changes. policyApplied, kernelPrimitiveUsed and kernelWritePerformed must remain false.

Next phase is a separate read-only native integration check, only after the above evidence. No replacement package, kernel policy changes or automatic service installation in this step. Preserve existing working panel and avoid testing by forcing memory pressure or changing active policy. On-device configuration evidence cannot be produced by CI or simulated fixtures.
