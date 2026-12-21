# x-cmd release-viz compat CI

Temporary multi-environment compatibility probe for x-cmd `v0.11.1` release visualization (charts 2 & 6).

- Installs x-cmd via `https://get.x-cmd.com` with `___X_CMD_TOINSTALL_VERSION=v0.11.1`.
- Matrix: `ubuntu:24.04`, `debian:bookworm-slim`, `alpine:3.20` (musl + busybox ash), `macos-13` (x86_64), `macos-14` (arm64), `windows-latest` (Git Bash).
- Probe (`run_compat.sh`): 10 core scenarios + 30 cold-start `sh` samples, emits `result-*.json` artifacts.
