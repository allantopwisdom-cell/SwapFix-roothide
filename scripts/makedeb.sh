#!/bin/sh
# 用 dpkg-deb 的无特权归属规范化直接生成最终 tar（root:root），
# 避免 macOS 无 fakeroot 时归属不一致。
set -eu
exec dpkg-deb --root-owner-group "$@"
