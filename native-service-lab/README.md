# Native service laboratory — 2026-12-08

## Device evidence
User screenshots show dpkg -s com.gavin.swapfix reports no installed package; launchctl print system/com.gavin.swapfixd returns service not found, exit 113; dpkg -l filtered by swapfix lists only installed com.swapfix.nativeprobe 1.2.0~native-rc1. This is evidence in the queried package database and service domain, not a complete scan for residual processes/files. The previously readable 2 GiB configuration and one protected app are likely residual settings, not proof of an installed active panel or policy. Existing settings must not be automatically applied. No device identifiers or screenshots reproduced here.

## Design and isolation
Keep native-rc1-frozen at 1e216c256d693ab3b3a6b4b274ca178eb12237c6. This branch contains a host-only native C lifecycle model driven by synthetic stdin events. No actual device access, daemon registration, privilege changes, system writes, panel installation, or policy. States: starting, ready/steady, degraded, recovered, stopping, stopped. JSON records reason, sequence and consecutive failures; no private data; input length and sample count bounded. No standalone idle timeout; controlled test runner owns timeout and termination. Status is stdout only. A simulated uninstall test uses an isolated host temporary directory and checks an unrelated file remains intact. No claim of actual dpkg/launchd uninstall or system restoration.

## Local verification
Linux host compilation with strict warnings: cc -std=c11 -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror. Ten unittest cases passed: normal, recovery, unresolved, restart, invalid event, EOF, no valid sample, sample limit, simulated uninstall, signals (SIGINT/SIGTERM). Test Python is host-only, not an iOS runtime dependency. Source hashes of locally tested files: service_model.c 1515223a193c79589230c64d049a2c4c5b161f5e0076f53c46167212144e1d28; test_service.py 13e0957d203c98073e767c540cc78f00a1aaada1ef2b71e40bd5b01f7a3e596f.

## Remaining release gates
Actual iOS service lifecycle, configuration access in the service context, direct swap EPERM, authorized redistribution of original panel and actual policy are not verified. This is a design/host test deliverable, not a functional SwapFix or device-installable service. No new DEB. Do not remove existing tools or Python, and do not assume old config permission represents current approval.
