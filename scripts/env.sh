#!/usr/bin/env bash
# Source me: the environment the island's host-side recipes run in.
#
#   source scripts/env.sh
#
# ONE spelling, read by two consumers: `.envrc` (an interactive shell, through
# direnv) and the recipes that run the island on the host (`trace-native`,
# `scripts/ienv.sh`), which source it themselves. The recipes used to ASSUME direnv had run. A shell it
# never touched -- CI, a script, an agent, or a checkout whose .envrc was not
# `direnv allow`ed -- reached `play_launch launch` with no Autoware on
# AMENT_PREFIX_PATH and died on "Package 'autoware_launch' not found".
#
# Plain bash only: no direnv stdlib (watch_file, PATH_add), so both consumers
# can source it. Not `set -e`/`set -u` safe by design -- the ROS and Autoware
# setup scripts it sources are neither, so source it BEFORE `set -e`.
#
# Prerequisites, checked (not installed) here:
#   * ROS 2 Humble          /opt/ros/humble
#   * Autoware 1.5.0        /opt/autoware/1.5.0        (planning_simulator)
#   * nano-ros              the installed SDK nros-toolchain.toml pins
#                           (~/.nros, `just setup-nros`)
#   * play_launch on PATH   installed by `just setup`  (>= 0.33.0, the CI pin)
# Anything missing is reported; `just doctor` gives the same verdict on demand.

_island_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# nano-ros is an INSTALLED SDK (this project is a nano-ros user project): the
# store's launcher, $NROS_HOME/bin/nros (default ~/.nros), runs the release
# nros-toolchain.toml pins, and every nano-ros path is asked of it (`nros
# locate nano-ros`). A shell that sourced a nano-ros CHECKOUT's activate.sh
# carries that checkout in NANO_ROS_ROOT, NROS_REPO_DIR and cmake's
# nano_ros_ROOT, and its tools first on PATH; all of that is dropped here, so
# nothing this environment runs can pick up a tree nobody named.
unset NANO_ROS_ROOT NROS_REPO_DIR nano_ros_ROOT FREERTOS_CONFIG_DIR NETX_CONFIG_DIR \
      THREADX_CONFIG_DIR NROS_ESP_IDF_ENV_SHIM NROS_ESP_IDF_WORKSPACE
_nros_home="${NROS_HOME:-$HOME/.nros}"
PATH="$(
    printf '%s' "$PATH" | tr ':' '\n' | awk '
        index($0, "/nano-ros/") == 0 { print }   # drop any nano-ros checkout entry
    ' | paste -sd:
)"
case ":$PATH:" in
    *":$_nros_home/bin:"*) ;;
    *) PATH="$_nros_home/bin:$PATH" ;;
esac
export PATH
if ! command -v nros >/dev/null; then
    echo "env: MISSING nano-ros (no nros in $_nros_home/bin) -- run: just setup-nros" >&2
fi
unset _nros_home
# The board package in src/: `nros setup` and `nros setup board` reach a
# workspace board only through this (the justfile exports the same).
export NROS_EXTRA_BOARD_PATH="$_island_root/src"
# RViz has to land somewhere -- the demo box runs TurboVNC on :1 (`vncserver :1`).
export VNC_DISPLAY="${VNC_DISPLAY:-:1}"
export DISPLAY="${DISPLAY:-$VNC_DISPLAY}"

# -- ROS 2 -------------------------------------------------------------------
if [ -f /opt/ros/humble/setup.bash ]; then
    source /opt/ros/humble/setup.bash
else
    echo "env: MISSING ROS 2 Humble (/opt/ros/humble) -- the demo needs it" >&2
fi

# -- Autoware (host install; provides planning_simulator + its msgs) ----------
if [ -f /opt/autoware/1.5.0/setup.bash ]; then
    source /opt/autoware/1.5.0/setup.bash >/dev/null 2>&1
else
    echo 'env: MISSING Autoware 1.5.0 (/opt/autoware/1.5.0) -- the sim recipes will fail' >&2
fi

# -- play_launch (runs Autoware; installed by `just setup`) ------------------
# pip installs land in ~/.local/bin, which is not always on PATH.
case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) [ -d "$HOME/.local/bin" ] && export PATH="$HOME/.local/bin:$PATH" ;;
esac

# The island links the nano-ros SDK CycloneDDS, never the ROS one (a sourced
# ROS env otherwise shadows the SDK lib at runtime -- porting-notes env entry).
export NROS_CYCLONEDDS_HOME="${NROS_CYCLONEDDS_HOME:-$HOME/.nros/sdk/cyclonedds/0.10.5-nros1}"

# -- Graph env (one domain) ---------------------------------------------------
# Autoware's domain and RMW for the native and native_sim islands. The
# ZEPHYR island's Cyclone profile is compiled in (the justfile note on it);
# the shared host profile of the retired legacy demo (demo/cyclonedds.xml,
# phase 14) is gone, so a host participant uses Cyclone's defaults.
export RMW_IMPLEMENTATION=rmw_cyclonedds_cpp
export ROS_DOMAIN_ID=10

unset _island_root
