#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
TARGET="${1:-host}"

build_host() {
    echo "[build] Building host test library clipbridge_lua_host.so..."
    gcc -O2 -Wall -Wextra -Werror -std=gnu11 -shared -fPIC -fvisibility=hidden -pthread \
        -o clipbridge_lua_host.so clipbridge_lua.c -ldl -lpthread
    ls -lh clipbridge_lua_host.so
}

build_armv7() {
    echo "[build] Cross-compiling ARMv7 hard-float clipbridge_lua.so via Docker (debian:bullseye)..."
    docker run --rm -v "$PWD":/src -w /src debian:bullseye bash -euo pipefail -c '
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq >/dev/null
        apt-get install -y -qq --no-install-recommends gcc-arm-linux-gnueabihf libc6-dev-armhf-cross binutils-arm-linux-gnueabihf >/dev/null
        arm-linux-gnueabihf-gcc -O2 -Wall -Wextra -Werror -std=gnu11 -shared -fPIC -fvisibility=hidden \
            -march=armv7-a -mfpu=vfpv3-d16 -mfloat-abi=hard \
            -fno-unwind-tables -fno-asynchronous-unwind-tables -pthread \
            -o clipbridge_lua.so clipbridge_lua.c -ldl -lpthread
        arm-linux-gnueabihf-strip --strip-unneeded clipbridge_lua.so
        echo "[verify] ELF header:"
        arm-linux-gnueabihf-readelf -h clipbridge_lua.so | grep -E "Class:|Machine:|Flags:"
        echo "[verify] Exported symbols:"
        arm-linux-gnueabihf-nm -D --defined-only clipbridge_lua.so | grep fire_cb_
        echo "[verify] Max GLIBC version:"
        arm-linux-gnueabihf-objdump -T clipbridge_lua.so | grep -oE "GLIBC_[0-9.]+" | sort -uV | tail -n 1
        echo "[verify] Non-GLIBC undefined symbols (must be empty):"
        ! arm-linux-gnueabihf-objdump -T clipbridge_lua.so | grep " \*UND\* " | grep -vE "GLIBC|__gmon_start__|_ITM_|__cxa_finalize"
    '
    ls -lh clipbridge_lua.so
}

case "$TARGET" in
    host)
        build_host
        ;;
    armv7)
        build_armv7
        ;;
    all)
        build_host
        build_armv7
        ;;
    *)
        echo "Usage: $0 [host|armv7|all]" >&2
        exit 1
        ;;
esac
