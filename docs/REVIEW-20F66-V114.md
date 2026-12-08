# 20F66 1.1.4 RC1 review

Base: f53d20bb71a53166848de630819c9c145d10f4c8. Target: iPhone15,3 / iOS 16.5 (20F66) / RootHide Dopamine 3.0.13-30. This is an unvalidated candidate, not a device-tested release.

- Exact device/build gate; a new preference key prevents inheritance of the old enable setting.
- Require located and verified mandatory parameters; recheck 32-bit sysctl values before mutation; report verification errors; stop subsequent steps on failure.
- Budget, value-only demotions and experimental vm_config are observational only. Minimum visible capacity 640 MiB.
- Settings switches read/write the same preference file explicitly.
- Remaining concerns: primitive initialization lifetime, concurrent daemon/CLI operations, PID reuse and original priority restoration, path/permissions consistency and independent proof of swap variable identity. A CI success is not a runtime validation. Do not treat an old device log as current evidence.
