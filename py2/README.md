# py1 baseline / py2 candidate

Known-good user-supplied baseline SHA-256: 9cf45bc17857053cc4e7893861fae52b1a2e61cfa5d4d53ac556faf119dcec62.
Original panel SHA-256: 5f7dc3509e813e32be86a337343ad5b29bfdf4d4f9d321586c20c72c77b099c2.
Local candidate SHA-256: a0460d24a3f4a3a4b2724898882cbcb4c9193db3ab982c0c6bd9f3937e1be51c.
Local builder SHA-256: 3e4ace8d6ac451b6e536618589e0eeac216bb8d59e7d0043b708d51eb4ada085.

The supplied DEB and original binary are deliberately not included in this public repository. The patch tool uses the exact local input only. Python does not need an iOS native compiler. No maintainer script or daemon is executed by this tool. Original panel, resources, layout, permissions, launch configuration and all kernel classes are unchanged. Changes: strict plist parsing, atomic file writes, exact device check, recheck of explicit permission, private status output and disabled-mode protection gate. Local package comparison and ten isolated regression tests passed. Runtime compatibility, primitive initialization, PID reuse and full rollback remain unverified. A previous valid enabled setting is retained; do not treat this candidate as a validated stable release. No public CI build artifact has been created; the existing native workflow is unrelated to this patch directory.
