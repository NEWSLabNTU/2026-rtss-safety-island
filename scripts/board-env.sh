#!/usr/bin/env bash
# Source me: a Zephyr build environment, resolved from the nros store.
#
#   source scripts/board-env.sh [<zephyr-line>]
#
# <zephyr-line> is 4.4 (default: the MR-CANHUBK344 board) or 3.7 (the LTS line
# native_sim and QEMU build on). Exports ZEPHYR_BASE (through the workspace's
# own zephyr/zephyr-env.sh), ZEPHYR_SDK_INSTALL_DIR and ZEPHYR_TOOLCHAIN_VARIANT,
# puts the workspace's py3.12 venv first on PATH when the line has one (4.4 needs
# python >= 3.12 for find_package(Python3)), and sets ISLAND_ZEPHYR_WS.
#
# `nros build` resolves all of this by itself. This is for the west commands a
# recipe runs on a build `nros build` made (`west flash`, the size reports),
# and for the stock Zephyr sample of board-hello.
#
# nano-ros is the installed SDK this project pins (nros-toolchain.toml); the
# `nros` on PATH runs that release. Every path here is ASKED of it:
#
#   workspace  $NROS_ZEPHYR_WORKSPACE, else the store's workspace for the line,
#              <`nros locate store`>/workspaces/zephyr/<line>. (No `nros` verb
#              names a line's workspace; that path is the store's layout.)
#   SDK        the version the Zephyr tree itself states (zephyr/SDK_VERSION),
#              mapped to its index entry by scripts/zephyr-sdk-tool.sh, and
#              located with `nros locate tool <entry>`.
#
# The workspace's generated env.sh is deliberately NOT sourced: it names the SDK
# by the path setup.sh installed it at, which need not be the store's.

_island_zephyr_env() {
    local line="${1:-4.4}"
    local here ws store tool sdk_ver prefix sdk
    here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

    if ! command -v nros >/dev/null; then
        echo "board-env: no nros CLI on PATH (~/.nros/bin) -- run: just setup-nros" >&2
        return 1
    fi
    store="$(nros locate store 2>/dev/null)"
    ws="${NROS_ZEPHYR_WORKSPACE:-$store/workspaces/zephyr/$line}"
    if [ ! -d "$ws/zephyr" ]; then
        echo "board-env: no Zephyr $line workspace at $ws" >&2
        [ "$line" = 4.4 ] && echo "board-env:   provision it: just board-setup" >&2
        [ "$line" = 3.7 ] && echo "board-env:   provision it: just zephyr-setup" >&2
        return 1
    fi

    # Which index entry: the one whose version the Zephyr tree asks for.
    read -r tool sdk_ver < <("$here/zephyr-sdk-tool.sh" "$ws") || true
    if [ -z "${tool:-}" ]; then
        echo "board-env: no Zephyr SDK entry resolved for $ws (scripts/zephyr-sdk-tool.sh)" >&2
        return 1
    fi
    if ! prefix="$(nros locate tool "$tool" 2>/dev/null)" || [ -z "$prefix" ]; then
        echo "board-env: Zephyr SDK $sdk_ver ($tool) is not in the store" >&2
        echo "board-env:   provision it: just board-setup / just zephyr-setup" >&2
        return 1
    fi
    # The tarball carries a top-level zephyr-sdk-<ver>/; accept the store
    # prefix above it or the SDK root itself.
    sdk="$prefix/zephyr-sdk-$sdk_ver"
    if [ "$(basename "$prefix")" = "zephyr-sdk-$sdk_ver" ]; then
        sdk="$prefix"
    fi
    if ! compgen -G "$sdk/*-zephyr-*" >/dev/null && ! compgen -G "$sdk/gnu/*-zephyr-*" >/dev/null; then
        echo "board-env: $sdk is unpacked but its installer never ran (no toolchains)" >&2
        echo "board-env:   provision it: just board-setup / just zephyr-setup" >&2
        return 1
    fi

    # shellcheck disable=SC1091
    source "$ws/zephyr/zephyr-env.sh"
    export ZEPHYR_SDK_INSTALL_DIR="$sdk"
    export ZEPHYR_TOOLCHAIN_VARIANT=zephyr
    if [ -d "$ws/.venv312/bin" ]; then
        export PATH="$ws/.venv312/bin:$PATH"
    fi
    export ISLAND_ZEPHYR_WS="$ws"
    # ROS 2 Humble, for the message packages the image generates that are not
    # in src/ (builtin_interfaces, std_msgs, geometry_msgs: AMENT_PREFIX_PATH).
    # Sourced HERE because every west command of these recipes can configure
    # (`west flash` and the size reports re-run cmake when an input changed).
    # setup.bash is not `set -u` clean.
    if [ -f /opt/ros/humble/setup.bash ]; then
        local had_u=0
        case $- in *u*) had_u=1; set +u;; esac
        # shellcheck disable=SC1091
        source /opt/ros/humble/setup.bash
        if [ "$had_u" = 1 ]; then set -u; fi
    else
        echo "board-env: no /opt/ros/humble/setup.bash; a configure will refuse the messages src/ does not hold" >&2
    fi
}

_island_zephyr_env "$@"
