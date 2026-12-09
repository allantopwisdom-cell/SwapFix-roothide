# py1 source inventory and full reconstruction decision — 2026-12-09

Reopened the actual archived com.gavin.swapfix 1.1.0~py1 iphoneos-arm64e DEB, SHA256 9cf45bc17857053cc4e7893861fae52b1a2e61cfa5d4d53ac556faf119dcec62. The separately uploaded swapfix.deb is 0.6.4, not py1. Extracted archive locally without execution; 9 payload files and 3 control files. Python source parses into an AST, 1214 lines, 61 FunctionDef nodes. This is source availability, not correctness or authorization.

| Component | Bytes | SHA256 | Source availability |
|---|---:|---|---|
| Python daemon | 47973 | f103453088259cc7b93871e5f45b12096c1939fa5a26c46da879e17f31011007 | source present in package |
| Settings panel | 97920 | 5f7dc3509e813e32be86a337343ad5b29bfdf4d4f9d321586c20c72c77b099c2 | compiled binary only |
| Root plist | 1577 | 48eb542fca33aa5ba647543754aaa826ac9084ebc6b322271c0d70d93240a824 | readable data |
| Info plist | 728 | 0cfb126a7f69a14e35133bba2967b95d36ed4707413299a9b39544e86ad8f59a | readable data |
| Launch daemon plist | 642 | dcd13a2e7e00eac4be616113524a33fd1defaf348701e7faa168e947347407e2 | readable data |
| postinst | 1429 | 01e4db3a627654b80a6aafaf772e44cb3b01a1977788b2ffd783b6634fc0ee9f | script present |
| prerm | 394 | 7d86283eef6a885b736eefa2fc815ba85e8ce87ad7b7afd02298ecc3ae35eff6 | script present |
| icon | 4737 | 5e4eb69439a3548638180e95362a5f5207c8c42dae11faaab9350dd0e785f96e | resource present |

Dependencies declared in archive: firmware >=15.0, preferenceloader, python3. This declaration alone does not certify compatibility. No source code or original binaries from the package are uploaded here.

## Existing independent source coverage (README evidence, not equivalence)
- ios-rc1-reproducible-build bac229249b3d3ff2c4be32d92e181f24395ffdf4: independent checker, run 48309227548 passed and rebuilt identical frozen DEB. Not full tweak.
- panel-preview-lab 15e92d18a13e220db92e30ea6bfabf05f973e430: independent synthetic UIKit preview and serializer; real Settings integration unverified.
- native-service-lab 3c109491f7382c322c7dd6029b25c6f944d9af58: host-only synthetic service lifecycle, no system writes or device service.
- memorybackend-readonly dd09cccb02752b689f560c6fc4af26f72567b6ae: permitted read-only observations, no policy setter.

The exact original panel source, authorization for reuse, supported backend and verified recovery are not established. py1 device observations are not proof of policy causation, actual app protection or recovery. Static inspection does not establish a reversible implementation. No full reverse-engineered code or functional replacement build produced. Do not trigger a full privileged backend build or deploy an unverified substitute. Stop redundant diagnostic package generation; obtain supported implementation and independent safety evidence before reconsideration.
