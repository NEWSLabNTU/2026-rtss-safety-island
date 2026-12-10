# 2026-rtss-safety-island — task runner.
#
# Environment: `direnv allow` (see .envrc) sources ROS 2 Humble, the Autoware
# install, the nano-ros activate.sh and the play_launch overlay, and checks the
# prerequisites; without direnv, source those four by hand. Every recipe still
# sources what it needs, so it also works from a bare shell.
#
#   just setup        one-time prep (play_launch install, generated inputs)
#   just build        build the island (native)
#   just board-build  build the island for the MR-CANHUBK344
#
# Prerequisites NOT installed here: ROS 2 Humble and Autoware 1.5.0.
# play_launch IS installed by `just setup` (onto PATH). `just doctor` verifies.
#
# nano-ros is an INSTALLED SDK, not a checkout: this repository is a nano-ros
# user project. nros-toolchain.toml pins the release (a dated nightly, never
# the rolling one); any installed `nros` runs that release for this project
# (`nros pin` reports it), and `just setup-nros` installs it when it is
# missing. Every nano-ros path a recipe needs is ASKED of that CLI (`nros
# locate nano-ros`, `nros locate tool <name>`), never spelled, and the images
# are built by `nros build <image>` (src/safety_island_bringup/system.toml
# declares them).
#
# A shell that sourced a nano-ros checkout's activate.sh (or an old direnv)
# can still carry that checkout in NANO_ROS_ROOT, NROS_REPO_DIR or cmake's
# nano_ros_ROOT; none of them reaches a recipe, so no build can pick up a
# tree nobody named.
NROS_HOME := env("NROS_HOME", env("HOME") / ".nros")
export PATH := NROS_HOME / "bin" + ":" + env("PATH")
unexport NANO_ROS_ROOT
unexport NROS_REPO_DIR
unexport nano_ros_ROOT
# The board package in src/ (nano-ros ships no MR-CANHUBK344 descriptor).
# `nros build` and `nros check` find it in the workspace; `nros setup` and
# `nros setup board` do not, and look here.
export NROS_EXTRA_BOARD_PATH := source_directory() / "src"
# Optional: a play_launch SOURCE checkout to build+install from. Unset (the
# default) means `just setup` installs the published package instead.
PLAY_LAUNCH_REPO := env("PLAY_LAUNCH_REPO", "")
BUILD_DIR := "build"
BRINGUP := "safety_island_bringup"
# RViz needs an X display; the demo box runs TurboVNC on :1 (`vncserver :1`).
VNC_DISPLAY := env("VNC_DISPLAY", ":1")
# The nano-ros SDK CycloneDDS the island builds and runs against (NOT the ROS one).
CYCLONEDDS_HOME := env("NROS_CYCLONEDDS_HOME", env("HOME") / ".nros/sdk/cyclonedds/0.10.5-nros1")
# ── Phase 3: the MR-CANHUBK344 board, on Zephyr 4.4 ─────────────────────────
# 4.4 (rolling), NOT the 3.7 LTS native_sim runs on: 4.5 is expected to become
# the next LTS. nano-ros keeps the two lines in separate west workspaces so
# both work at once — see docs/roadmap/phase-3-canhubk344-real-silicon.md.
# The west board id; the gate image names the board package
# (mr-canhubk3-s32k344) in system.toml, whose descriptor states the same id.
BOARD := env("NROS_BOARD", "mr_canhubk3/s32k344")
# Transport snippet of a VARIANT build (board-build's west road). The board
# file states board facts and deliberately names no transport, so SOMETHING
# must select one -- and the board DTS has emac0, mdio0 and ethernet-phy@12
# `status = "okay"`, which means the Ethernet stack arrives by default when
# nothing says otherwise. Leaving this unset does not yield "no transport", it
# yields the Ethernet one, silently, 45 KB over RAM. The gate image states the
# same transport as its os_config in system.toml.
BOARD_LINK := env("NROS_BOARD_LINK", "island-serial")
BOARD_BUILD_DIR := "build-board"
# The Zephyr 4.4 workspace, its py3.12 venv and the Zephyr SDK live in the nros
# store (~/.nros, nano-ros RFC-0095), shared by every project on the host, and
# are RESOLVED at recipe time by scripts/board-env.sh -- never a path literal
# here, which is how this repo came to build against a sibling clone's SDK.
# NROS_ZEPHYR_WORKSPACE still overrides the workspace.
# play_launch comes from PATH (installed by `just setup`); override with
# PLAY_LAUNCH=<path> to point at a specific binary. The minimum is the version
# CI pins (PLAY_LAUNCH_VERSION, .github/workflows/check.yml): older binaries
# reject the island contract's grammar (0.12.0: "unknown key in
# `hazards.<name>`") without naming a version. Kept in step by hand with
# .envrc and scripts/env.sh until phase9-W19 reads the pin.
PLAY_LAUNCH := env("PLAY_LAUNCH", "play_launch")
PLAY_LAUNCH_MIN := "0.44.0"

default:
    @just --list

# Verify the environment is usable (nros CLI, play_launch, cmake, ROS 2).
doctor:
    #!/usr/bin/env bash
    set -u
    ok=1
    # nano-ros: an installed `nros` that runs this project's pin
    # (nros-toolchain.toml), and that release in the store.
    pin="$(sed -n 's/^[[:space:]]*version[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' nros-toolchain.toml | head -1)"
    if ! command -v nros >/dev/null; then
        echo "MISSING: nros (the nano-ros CLI) -- run: just setup-nros"; ok=0
    elif [ ! -x "{{NROS_HOME}}/sdk/nros/$pin/bin/nros" ]; then
        echo "MISSING: nano-ros $pin (nros-toolchain.toml) is not installed -- run: just setup-nros"; ok=0
    else
        echo "nros: $(nros version 2>/dev/null | head -1) -> $(nros locate nano-ros 2>/dev/null)"
    fi
    command -v cmake >/dev/null || { echo "MISSING: cmake"; ok=0; }
    [ -f /opt/ros/humble/setup.bash ] || { echo "MISSING: /opt/ros/humble"; ok=0; }
    [ -f /opt/autoware/1.5.0/setup.bash ] || { echo "MISSING: /opt/autoware/1.5.0 (the host-side Autoware the island runs against)"; ok=0; }
    if ! command -v {{PLAY_LAUNCH}} >/dev/null; then
        echo "MISSING: play_launch — run: just setup   (or PLAY_LAUNCH=<path>)"; ok=0
    else
        ver="$({{PLAY_LAUNCH}} --version 2>/dev/null | awk '{print $2}')"
        echo "play_launch: $(command -v {{PLAY_LAUNCH}}) ($ver)"
        if [ -z "$ver" ] || [ "$(printf '%s\n%s\n' "{{PLAY_LAUNCH_MIN}}" "$ver" | sort -V | head -n1)" != "{{PLAY_LAUNCH_MIN}}" ]; then
            echo "  WARNING: play_launch ${ver:-(no version)} is older than the required {{PLAY_LAUNCH_MIN}} (the CI pin; older ones reject the island contract) -- run: just setup-play-launch force"; ok=0
        fi
    fi
    # The host gate (run-board.sh's RB_GATE, through gate-rt) runs SCHED_FIFO 20
    # only when this shell's rtprio limit allows it, else SCHED_OTHER with a
    # line in gate.stdout. A warning: every measured round so far ran it
    # SCHED_OTHER. The limits.d line is in rtss-work-2026-demo:docs/demo-runbook.md
    # section 4 (phase9-W21).
    rtprio="$(ulimit -r)"
    if [ "$rtprio" = unlimited ] || [ "$rtprio" -ge 20 ] 2>/dev/null; then
        echo "rtprio: ulimit -r $rtprio (the host gate can run SCHED_FIFO 20)"
    else
        echo "  WARNING: ulimit -r is $rtprio -- the host availability gate will run SCHED_OTHER, not SCHED_FIFO 20 (rtss-work-2026-demo:docs/demo-runbook.md, 'Real-time limits')"
    fi
    # The display RViz and the demo UI use: a warning, not a failure (the
    # board and CI paths need no display). A headless shell made the demo UI
    # fail with nothing said (phase9-W22).
    disp="{{VNC_DISPLAY}}"; dn="${disp#*:}"; dn="${dn%%.*}"
    if command -v xset >/dev/null && DISPLAY="$disp" timeout 3 xset q >/dev/null 2>&1; then
        echo "X server: $disp answers (xset q)"
    elif [ -S "/tmp/.X11-unix/X$dn" ]; then
        echo "X server: $disp has a socket (/tmp/.X11-unix/X$dn)$(command -v xset >/dev/null && echo ', but xset q got no answer (auth?)')"
    else
        echo "  WARNING: no X server on DISPLAY=$disp (no /tmp/.X11-unix/X$dn) -- RViz and the demo UI will not open; start one (vncserver $disp) or set VNC_DISPLAY"
    fi
    [ "$ok" = 1 ] && echo "doctor: OK (nano-ros $pin, DISPLAY={{VNC_DISPLAY}})"
    [ "$ok" = 1 ]

# Regenerate the generated inputs the build consumes: the message crates and
# the SystemModel.
#
# WHAT A HUMAN AUTHORS, AND WHAT IS GENERATED
#
# Authored, in src/{{BRINGUP}}/: system.toml, launch/*.launch.xml, and the
# launch file's sidecar (<stem>.contract.yaml naming each node's endpoints,
# paths, services and parameters). Those are the only files anyone edits.
#
# Generated: build/nros/models/{{BRINGUP}}/system_model.yaml. It is a BUILD
# ARTIFACT -- never committed, never hand-edited, and never named by an entry
# (the entries say `BRINGUP <pkg>` and let `nros model-path` locate it).
#
# This recipe used to run `play_launch resolve -o src/.../config/
# system_model.yaml`, writing a resolved model INTO the source tree and
# committing it. That put a generated file under human maintenance, and it
# went stale the moment it stopped being regenerated: the committed model was
# resolved before the contract sidecar existed, so it carried `topics: 0` and
# every pool derived from it was sized for a system with no wiring. `nros
# sync` resolves the same tree, records every input's sha256 in the model's
# `meta.inputs` (the contract INCLUDED, which is what makes staleness
# detectable), and writes it where nobody is tempted to edit it.
sync:
    #!/usr/bin/env bash
    set -e
    source /opt/ros/humble/setup.bash
    # The configure stamps of the layout before the nano-ros pin of
    # 2026-11-10, when each entry package held its own system.toml: an image
    # is now `safety_island_bringup:<id>`, and a stale `<entry>__<id>` stamp
    # beside it makes the bare id the west builds pass (`-DNROS_IMAGE=zephyr`)
    # name two stamps, which `nros locate configured` reads as "not
    # configured". Gone once; a no-op after.
    rm -rf build/nros/configured/zephyr_entry__zephyr \
        build/nros/configured/qemu_entry__qemu \
        build/nros/configured/native_sim_entry__native_sim
    # `nros sync` is a deprecated alias of this (nano-ros phase-530).
    nros configure

# One-time workspace prep, in dependency order:
#   nano-ros (the pinned release, its toolchains and sources) -> play_launch
#   (source build + wheel install) -> env check -> generated inputs.
# Interface codegen runs at cmake-configure time, so `just build` is next.
#
# One-time workspace prep (nano-ros, play_launch, generated inputs).
setup: setup-nros setup-play-launch doctor sync

# The nano-ros this project pins (nros-toolchain.toml), installed the way the
# nano-ros book installs one: that release's own install.sh with --version,
# into the store ({{NROS_HOME}}). Then `nros setup --workspace` provisions the
# toolchains and sources the workspace's images name (the Zephyr SDK, Cyclone
# DDS, zenoh-pico, ...). The Zephyr west workspaces themselves are
# `just zephyr-setup` (3.7, native_sim and QEMU) and `just board-setup` (4.4).
#
# Install the pinned nano-ros release and provision what the images need.
setup-nros:
    #!/usr/bin/env bash
    set -euo pipefail
    pin="$(sed -n 's/^[[:space:]]*version[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' nros-toolchain.toml | head -1)"
    [ -n "$pin" ] || { echo "setup-nros: nros-toolchain.toml pins no version" >&2; exit 1; }
    if [ ! -x "{{NROS_HOME}}/sdk/nros/$pin/bin/nros" ]; then
        echo "setup-nros: installing nano-ros $pin into {{NROS_HOME}}"
        curl -fsSL "https://raw.githubusercontent.com/NEWSLabNTU/nano-ros/nros-$pin/scripts/install.sh" \
            | NROS_HOME="{{NROS_HOME}}" sh -s -- --version "$pin"
    fi
    nros version | head -1
    nros setup --workspace .

# Put play_launch (>= {{PLAY_LAUNCH_MIN}}) on PATH. Two sources:
#   * default          — pip install the published package
#   * PLAY_LAUNCH_REPO — a source checkout: build it (colcon + interception +
#                        wheel) and install THAT wheel, so PATH carries exactly
#                        the binary you built
# No-op when PATH already has a new enough one; `just setup-play-launch force`
# reinstalls regardless.
#
# Install play_launch onto PATH.
setup-play-launch force="":
    #!/usr/bin/env bash
    set -e
    if [ -z "{{force}}" ] && command -v {{PLAY_LAUNCH}} >/dev/null; then
        ver="$({{PLAY_LAUNCH}} --version 2>/dev/null | awk '{print $2}')"
        if [ -n "$ver" ] && [ "$(printf '%s\n%s\n' "{{PLAY_LAUNCH_MIN}}" "$ver" | sort -V | head -n1)" = "{{PLAY_LAUNCH_MIN}}" ]; then
            echo "play_launch $ver already on PATH ($(command -v {{PLAY_LAUNCH}}))"; exit 0
        fi
    fi
    if [ -n "{{PLAY_LAUNCH_REPO}}" ]; then
        [ -d "{{PLAY_LAUNCH_REPO}}" ] || { echo "PLAY_LAUNCH_REPO={{PLAY_LAUNCH_REPO}} does not exist"; exit 1; }
        echo "-- building play_launch from source: {{PLAY_LAUNCH_REPO}}"
        source /opt/ros/humble/setup.bash
        ( cd "{{PLAY_LAUNCH_REPO}}" && just build )
        pip install --force-reinstall --no-deps "{{PLAY_LAUNCH_REPO}}"/dist/*.whl
    else
        echo "-- installing play_launch (>= {{PLAY_LAUNCH_MIN}}) from the package index"
        pip install --upgrade "play_launch>={{PLAY_LAUNCH_MIN}}"
    fi
    command -v play_launch >/dev/null || { echo "play_launch still not on PATH — is ~/.local/bin in PATH?"; exit 1; }
    echo "play_launch: $(command -v play_launch) ($(play_launch --version 2>/dev/null))"

# Install play_launch's own build deps (colcon-cargo-ros2, rosdep packages) —
# only needed when building it from a source checkout. Interactive.
#
# Install play_launch's build dependencies (source builds only).
setup-deps:
    #!/usr/bin/env bash
    set -e
    [ -n "{{PLAY_LAUNCH_REPO}}" ] || { echo "set PLAY_LAUNCH_REPO=<play_launch checkout> first (only needed for source builds)"; exit 1; }
    cd "{{PLAY_LAUNCH_REPO}}" && just install-deps

# Native build (fast dev loop).
# NROS_EXECUTOR_MAX_CBS: compile-time executor callback-slot count (nros-node
# build.rs env knob, default 4); NROS_CYCLONEDDS_MAX_TYPES: cyclone type-registry
# capacity (default 32 — the island vendors ~35+ msg types). Both compile-time;
# clean-rebuild after changing. The island registers ~9 entries
# (subs + services + timers) + the handler ~10 more; 32 gives headroom.
# CycloneDDS_DIR is PINNED to the nano-ros SDK build: with a ROS env sourced
# (which .envrc does) find_package would otherwise pick /opt/ros/humble's
# Cyclone, and the island links against the SDK one at runtime anyway.
#
# Build the island for the native board.
#
# ROS is sourced HERE, the way `sync` does it, not left to .envrc: the Cyclone
# typesupport step runs ROS's rosidl_adapter from inside the nested cmake
# build, and a shell direnv never touched (CI, a script, an agent) reached it
# with no ROS site-packages on PYTHONPATH and failed with "rosidl_adapter is not
# importable by this build's interpreter". The CycloneDDS_DIR pin above is what
# keeps a sourced ROS from also supplying the wrong Cyclone.
#
# NROS_BRINGUP_DIR names the bringup this build is for (nano-ros issue 1827:
# `nros build` passes the same variable; `nros ws board-facts` refuses to
# guess). The bringup is the workspace's one system.toml since the nano-ros
# pin of 2026-11-10 (RFC-0121 D2); its images are all Zephyr ones, so the
# posix build has no board facts to carry, as before.
build: sync
    #!/usr/bin/env bash
    set -e
    source /opt/ros/humble/setup.bash
    env NROS_EXECUTOR_MAX_CBS=32 cmake -S . -B {{BUILD_DIR}} -Dnano_ros_ROOT="$(nros locate nano-ros)" \
        -DNROS_BRINGUP_DIR=$PWD/src/{{BRINGUP}} \
        -DCycloneDDS_DIR={{CYCLONEDDS_HOME}}/lib/cmake/CycloneDDS
    env NROS_EXECUTOR_MAX_CBS=32 cmake --build {{BUILD_DIR}} -j

# Boot the island on the native board (demo domain, pinned cyclonedds — a
# sourced ROS env otherwise shadows the SDK lib → SIGSEGV; porting-notes env).
#
# Build and boot the island on the native board (foreground).
run: build
    env LD_LIBRARY_PATH="{{CYCLONEDDS_HOME}}/lib" \
        ROS_DOMAIN_ID="${ROS_DOMAIN_ID:-10}" \
        ./{{BUILD_DIR}}/src/native_entry/native_entry

# Build the island's msg pkgs (the vendored Autoware subsets and
# safety_island_msgs) as a host colcon overlay: ros2 CLI tools can then echo
# the island's typed topics, `contract-check` resolves every contract field
# against it, and it proves the pkgs build verbatim under rosidl.
#
# Build the island's msg pkgs as a host colcon overlay.
host-msgs:
    #!/usr/bin/env bash
    set -e
    source /opt/ros/humble/setup.bash
    scripts/build-host-msgs.sh tmp/host_msgs_ws
    echo "source tmp/host_msgs_ws/install/setup.bash + RMW_IMPLEMENTATION=rmw_cyclonedds_cpp ROS_DOMAIN_ID=$ROS_DOMAIN_ID"

# The L4 messages through nano-ros's own codegen (island #16): Rust, C and C++
# bindings for safety_island_msgs and the Autoware 2.0.0 additions to the
# vendored subsets, every type's derived size bound, and a `cargo check` of
# the generated Rust crate. No image carries these messages yet (no L4 node
# is built), so this is what shows that nano-ros generates them and that
# every one is bounded.
#
# Generate and compile the L4 messages' nano-ros bindings.
l4-msgs:
    #!/usr/bin/env bash
    set -e
    source /opt/ros/humble/setup.bash
    export NROS_INTERFACE_SEARCH_PATH=$PWD/src
    out=$PWD/build/l4-msgs
    mkdir -p "$out"
    cat > "$out/package.xml" <<'XML'
    <?xml version="1.0"?>
    <package format="3">
      <name>l4_msgs_probe</name>
      <version>0.0.0</version>
      <description>Codegen probe for the L4 messages (just l4-msgs).</description>
      <maintainer email="noreply@example.com">island</maintainer>
      <license>Apache-2.0</license>
      <depend>safety_island_msgs</depend>
      <depend>tier4_system_msgs</depend>
      <depend>autoware_planning_msgs</depend>
      <depend>autoware_control_msgs</depend>
      <depend>autoware_vehicle_msgs</depend>
    </package>
    XML
    nros interface generate all \
        --manifest "$out/package.xml" -o "$out/gen" \
        --codegen-config "$PWD/nros-codegen.toml" --force
    python3 - "$out/gen" <<'PY'
    import json, pathlib, sys
    bad = []
    for f in sorted(pathlib.Path(sys.argv[1]).glob("*/nros_message_bounds.json")):
        for t in json.loads(f.read_text())["types"]:
            if t["state"] != "bounded":
                bad.append(t["type_name"])
    print("l4-msgs: every generated type is bounded" if not bad else "l4-msgs: UNBOUNDED: " + " ".join(bad))
    sys.exit(1 if bad else 0)
    PY
    (cd "$out/gen/safety_island_msgs" && CARGO_TARGET_DIR="$out/target" cargo check --quiet)
    (cd "$out/gen/tier4_system_msgs" && CARGO_TARGET_DIR="$out/target" cargo check --quiet)
    echo "l4-msgs: safety_island_msgs and tier4_system_msgs bindings compile"

# Remove the native build tree.
clean:
    rm -rf {{BUILD_DIR}}

# ── Zephyr (phase 4) ────────────────────────────────────────────────────────
# native_sim first; QEMU board bring-up is a follow-up item.

# Build the island as a Zephyr native_sim image.
#
# `nros build native_sim`: the image is [image.native_sim] in the bringup's
# system.toml (board `zephyr` = native_sim/native/64 on the 3.7 LTS line,
# rmw cyclonedds, its os_config prj-cyclonedds.conf). nano-ros resolves the
# workspace, the SDK, its own CMake package and Zephyr module, the
# capabilities and the knobs; nothing here names a nano-ros path. ROS is
# sourced for the Cyclone typesupport step (it runs ROS's rosidl_adapter).
# The build dir is nano-ros's (build/zephyr-cyclonedds/...); build-zephyr is
# a link to it, the path zephyr-run, the trace recipes and the demo read.
zephyr-build: sync
    #!/usr/bin/env bash
    set -e
    source /opt/ros/humble/setup.bash
    nros build native_sim
    ln -sfn build/zephyr-cyclonedds/{{BRINGUP}}__native_sim_west build-zephyr
    echo "zephyr-build: build-zephyr -> $(readlink build-zephyr)"

# Run the Zephyr island (domain 2 baked; host side: `just host-env`).
# One line on purpose: each recipe line is its own shell, and the SNTP responder
# exits once its parent is gone, so it must share the island's line and the
# island must be that shell (exec) -- phase8-W18's epoch (prj.conf).
zephyr-run:
    python3 scripts/sntp-server.py >> tmp_sntp.log 2>&1 & exec ./build-zephyr/zephyr/zephyr.exe

# ── The board: NXP MR-CANHUBK344 (S32K344) on Zephyr 4.4 ────────────────────
# Separate recipes rather than parameters on zephyr-build, because all three of
# its LTS-isms differ: the workspace, the board, and the RMW-selection form.
# native_sim uses -DCONF_FILE=, which SUPPRESSES boards/<board>.conf; the board
# uses a 4.x snippet (-S), which leaves the board file in play. Mixing them
# would silently drop the hardware config.


# Provisions into the nros store (~/.nros), the user-workflow layout of nano-ros
# RFC-0095: the Zephyr 4.4 west workspace (`nros setup board --init`, from the
# 4.4 manifest nano-ros ships) with nano-ros's patch set, the Zephyr SDK that
# tree asks for, then what nano-ros does not provision for this board: its
# vendor HAL (hal_nxp) and this island's own Zephyr patch. Every step is
# idempotent, so re-run it after a `west update` drops the patch.
#
# One-time: provision the Zephyr 4.4 workspace, venv and SDK into ~/.nros (large).
board-setup: (_zephyr-provision "4.4" "mr-canhubk3-s32k344")
    #!/usr/bin/env bash
    set -e
    source scripts/board-env.sh 4.4
    # patches/zephyr/0001 (DTCM relocation), board-only. See board-doctor for
    # what its absence looks like.
    if ! grep -q 'trailing_match' "$ISLAND_ZEPHYR_WS/zephyr/scripts/build/gen_relocate_app.py"; then
        git -C "$ISLAND_ZEPHYR_WS/zephyr" apply {{source_directory()}}/patches/zephyr/*.patch
    fi
    # hal_nxp -- this board's vendor HAL. nano-ros's 4.4 manifest omits it on
    # purpose and names this tree as the downstream that needs it; the board
    # package (src/nros_board_mr_canhubk3_s32k344) names it as a module, and
    # `nros build` passes it to west. Nothing in nano-ros fetches it, so fetch
    # it here, pinned to what THIS Zephyr asks for (its own west.yml entry).
    hal_nxp="$ISLAND_ZEPHYR_WS/modules/hal/nxp"
    rev="$(awk '/^    - name: hal_nxp$/{f=1;next} f&&/revision:/{print $2;exit}' \
        "$ISLAND_ZEPHYR_WS/zephyr/west.yml")"
    if [ -z "$rev" ]; then
        echo "board-setup: no hal_nxp revision in $ISLAND_ZEPHYR_WS/zephyr/west.yml" >&2
        exit 1
    fi
    if [ ! -d "$hal_nxp/.git" ]; then
        echo "[board-setup] fetching hal_nxp @ $rev (~1.3 GB, the index's approx_mb)"
        git clone --filter=blob:none https://github.com/zephyrproject-rtos/hal_nxp "$hal_nxp"
    fi
    if [ "$(git -C "$hal_nxp" rev-parse HEAD)" != "$rev" ]; then
        git -C "$hal_nxp" fetch origin "$rev"
        git -C "$hal_nxp" checkout --detach "$rev"
    fi
    echo "workspace: $ISLAND_ZEPHYR_WS"
    echo "hal_nxp:   $hal_nxp @ $rev"
    echo "sdk:       $ZEPHYR_SDK_INSTALL_DIR"

# One-time: provision the Zephyr 3.7 LTS workspace and SDK (native_sim) into ~/.nros.
zephyr-setup: (_zephyr-provision "3.7" "zephyr")
    #!/usr/bin/env bash
    set -e
    source scripts/board-env.sh 3.7
    echo "workspace: $ISLAND_ZEPHYR_WS"
    echo "sdk:       $ZEPHYR_SDK_INSTALL_DIR"

# One Zephyr line into the store: the west workspace with nano-ros's patch set
# for a board on that line, then the SDK that tree asks for. Idempotent.
[private]
_zephyr-provision line board:
    #!/usr/bin/env bash
    set -e
    ws="${NROS_ZEPHYR_WORKSPACE:-$(nros locate store)/workspaces/zephyr/{{line}}}"
    # 1. The west workspace: `nros setup board --init` creates it from the
    #    line's manifest nano-ros ships (west init + west update) when it does
    #    not exist, completes one never updated, and applies nano-ros's patch
    #    set for the board either way.
    init=(); [ -d "$ws/zephyr" ] || init=(--init)
    nros setup board {{board}} --zephyr-workspace "$ws" "${init[@]}"
    # 2. The SDK the tree asks for, into the store. `nros setup --tool` unpacks
    #    the bundle only (nano-ros issue 1259). The SDK's own installer does the
    #    rest -- the toolchains when the bundle is `_minimal` (1.x), the host
    #    tools (-h) and the CMake package registration (-c) always. Run it
    #    every time: it skips a toolchain already present.
    read -r tool ver < <(scripts/zephyr-sdk-tool.sh "$ws")
    [ -n "$tool" ] || exit 1
    nros setup --tool "$tool"
    sdk="$(nros locate tool "$tool")"
    [ "$(basename "$sdk")" = "zephyr-sdk-$ver" ] || sdk="$sdk/zephyr-sdk-$ver"
    (cd "$sdk" && ./setup.sh -t x86_64-zephyr-elf -t arm-zephyr-eabi -h -c)

# Report whether the board toolchain is ready. Read-only.
board-doctor:
    #!/usr/bin/env bash
    set +e
    fail=0
    # Resolve exactly what board-build will use; on a miss board-env.sh names
    # what is missing and the remedy.
    if source scripts/board-env.sh 4.4; then
        echo "  [OK]      zephyr 4.4 workspace: $ISLAND_ZEPHYR_WS"
        echo "  [OK]      zephyr sdk: $ZEPHYR_SDK_INSTALL_DIR"
        echo "  [OK]      west (py3.12 venv): $(python --version 2>&1)"
    else
        fail=1
    fi
    if [ -d "$ISLAND_ZEPHYR_WS/zephyr/boards/nxp/mr_canhubk3" ]; then
        echo "  [OK]      board mr_canhubk3 present upstream"
    else
        echo "  [MISSING] boards/nxp/mr_canhubk3 in the workspace"; fail=1
    fi
    if command -v pyocd >/dev/null; then
        echo "  [OK]      pyocd $(pyocd --version 2>/dev/null)"
        pyocd list 2>/dev/null | grep -qiE 'cmsis|mcu-link' \
            && echo "  [OK]      a CMSIS-DAP probe is connected" \
            || echo "  [note]    no probe connected (MCU-Link needed to flash)"
    else
        echo "  [MISSING] pyocd"; fail=1
    fi
    [ -f src/zephyr_entry/boards/mr_canhubk3_s32k344.conf ] \
        && echo "  [OK]      board conf present" \
        || { echo "  [MISSING] src/zephyr_entry/boards/mr_canhubk3_s32k344.conf"; fail=1; }
    # patches/zephyr/0001 must be applied for the entry's .bss to reach DTCM.
    # `west update` resets the Zephyr tree and silently drops it. Without it
    # zephyr_code_relocate() emits an empty fragment, prints nothing, exits 0 --
    # and the build then fails with "region RAM overflowed by ~39000 bytes",
    # which does not name the real cause. Check for the fix, not the patch file.
    if grep -q 'trailing_match' "$ISLAND_ZEPHYR_WS/zephyr/scripts/build/gen_relocate_app.py" 2>/dev/null; then
        echo "  [OK]      zephyr patch 0001 (gen_relocate_app) applied"
    else
        echo "  [MISSING] zephyr patch 0001 — DTCM relocation will silently no-op"
        echo "            and the build will overflow RAM. Re-apply:"
        echo "            cd $ISLAND_ZEPHYR_WS/zephyr && git apply {{source_directory()}}/patches/zephyr/*.patch"
        fail=1
    fi
    # The ROS domain, from every place that states it (nano-ros issue 1550;
    # docs/boot-through.md F6). The image bakes CONFIG_NROS_DOMAIN_ID and
    # nothing else reaches it; the transport snippet is where it is stated;
    # system.toml is a check, not a writer; ROS_DOMAIN_ID is what every host
    # ros2 / rmw_zenoh_cpp process in THIS shell joins. A mismatch is silent at
    # run time -- the session opens and the graph is simply empty -- so all of
    # them must say the same number.
    conf_dom() { sed -n 's/^CONFIG_NROS_DOMAIN_ID=\([0-9]*\).*/\1/p' "$@" 2>/dev/null | tail -1; }
    doms=()
    # The board image's own block, [image.zephyr] in the bringup (nano-ros
    # RFC-0121 D2) states its domain_id.
    sys_dom="$(awk '/^\[/{s=($0=="[image.zephyr]")} s&&/^domain_id *=/{sub(/^domain_id *= */,"");sub(/[^0-9].*/,"");print;exit}' src/{{BRINGUP}}/system.toml)"
    printf '  %-9s %-44s %s\n' domain "system.toml ([image.zephyr])" "${sys_dom:-not stated}"
    [ -n "$sys_dom" ] && doms+=("$sys_dom")
    board_dom="$(conf_dom src/zephyr_entry/boards/mr_canhubk3_s32k344.conf)"
    printf '  %-9s %-44s %s\n' domain "board conf" "${board_dom:-not stated}"
    for snip in src/zephyr_entry/snippets/*/; do
        name="$(basename "$snip")"
        d="$(conf_dom "$snip"*.conf)"
        if [ -n "$d" ]; then
            printf '  %-9s %-44s %s\n' domain "snippet $name" "$d"
            doms+=("$d")
        else
            eff="${board_dom:-0}"
            printf '  %-9s %-44s %s\n' domain "snippet $name" \
                "not stated -> the image falls to $eff${board_dom:+ (the board conf)}${board_dom:- (Kconfig default)}"
            doms+=("$eff")
        fi
    done
    cfg="{{BOARD_BUILD_DIR}}/zephyr/.config"
    if [ -f "$cfg" ]; then
        link=ethernet; grep -q '^CONFIG_NROS_TRANSPORT_SERIAL=y' "$cfg" && link=serial
        img_dom="$(conf_dom "$cfg")"
        printf '  %-9s %-44s %s\n' domain "image {{BOARD_BUILD_DIR}} ($link)" "${img_dom:-0 (Kconfig default)}"
        doms+=("${img_dom:-0}")
    else
        printf '  %-9s %-44s %s\n' domain "image {{BOARD_BUILD_DIR}}" "not built"
    fi
    printf '  %-9s %-44s %s\n' domain "ROS_DOMAIN_ID in this shell" "${ROS_DOMAIN_ID:-unset (ros2 joins 0)}"
    doms+=("${ROS_DOMAIN_ID:-0}")
    uniq_doms="$(printf '%s\n' "${doms[@]}" | sort -u | tr '\n' ' ')"
    if [ "$(printf '%s\n' "${doms[@]}" | sort -u | wc -l)" -eq 1 ]; then
        echo "  [OK]      one ROS domain everywhere: ${doms[0]}"
    else
        echo "  [MISMATCH] the image, a snippet, system.toml and the shell name different"
        echo "            domains ($uniq_doms). State CONFIG_NROS_DOMAIN_ID once per transport"
        echo "            snippet and export ROS_DOMAIN_ID to match (source scripts/env.sh)."
        fail=1
    fi
    exit $fail

# Exercises the IVT header, the FS26 watchdog and the flash chain, so a failure
# here is unambiguously board-or-probe rather than ours.
#
# Z0 — stock Zephyr hello_world on the board. NO nano-ros. Run this FIRST.
board-hello:
    #!/usr/bin/env bash
    set -e
    source scripts/board-env.sh 4.4
    # Build output stays with this project, never inside the shared store
    # workspace (nano-ros RFC-0095 D2).
    # hal_nxp is not in nano-ros's west-4.4 allowlist (see board-build); the
    # board's pinctrl headers live there, so the sample needs it named too.
    # Without it: `fatal error: nxp/s32/S32K344-172MQFP-pinctrl.h`.
    hal_nxp="$ISLAND_ZEPHYR_WS/modules/hal/nxp"
    if [ ! -d "$hal_nxp" ]; then
        echo "board-hello: hal_nxp is not in the workspace ($hal_nxp); run just board-setup" >&2
        exit 1
    fi
    west build -b {{BOARD}} -d build-hello "$ZEPHYR_BASE/samples/hello_world" --pristine=auto \
        -- -DZEPHYR_EXTRA_MODULES="$hal_nxp"
    # -r pyocd explicitly: the board lists jlink FIRST in board.cmake, so west
    # picks it by default and dies on `JLinkExe not found`. We flash with an
    # MCU-Link (CMSIS-DAP), which is pyocd's job.
    west flash -d build-hello -r pyocd
    echo "Now attach the console: just board-console"

# The gate image is `nros build zephyr`: [image.zephyr] in the bringup's
# system.toml names the board package (src/nros_board_mr_canhubk3_s32k344:
# west board mr_canhubk3/s32k344, Zephyr 4.4, the hal_nxp module), the RMW
# (zenoh) and the transport (os_config: snippets/island-serial's conf and
# overlay). nano-ros resolves the workspace, the SDK, its CMake package and
# Zephyr module, the capabilities and the knobs. Zephyr still reads
# src/zephyr_entry/boards/mr_canhubk3_s32k344.conf (the board conf) from the
# application. build-board is a link to nano-ros's build dir for the image.
#
# A VARIANT -- extra snippets (ISLAND_BOARD_SNIPPETS: booth, floor-inject),
# Kconfig overrides (ISLAND_BOARD_KCONFIG, the CONFIG_* triage env vars) --
# goes into its own BOARD_BUILD_DIR and is the same image driven by west
# directly (nano-ros book, "Drive west yourself"): `nros build` keeps one
# build dir per image and refuses a -DCONFIG_ on its command line.
#
# Build the island for the board.
board-build: sync
    #!/usr/bin/env bash
    set -e
    # The 4.4 workspace and its py3.12 venv (west needs python >= 3.12 on this
    # line, and `nros build` does not put the venv on PATH), the SDK and ROS.
    source scripts/board-env.sh 4.4
    hal_nxp="$ISLAND_ZEPHYR_WS/modules/hal/nxp"
    if [ ! -d "$hal_nxp" ]; then
        echo "board-build: hal_nxp is not in the workspace ($hal_nxp)" >&2
        echo "board-build:   provision it: just board-setup" >&2
        exit 1
    fi
    # Triage levers: an env var named like a Kconfig symbol overrides the board
    # conf for ONE build without editing a tracked file. Unset ones are not
    # passed.
    EXTRA=()
    for k in CONFIG_MAIN_STACK_SIZE CONFIG_HEAP_MEM_POOL_SIZE \
             CONFIG_SYSTEM_WORKQUEUE_STACK_SIZE \
             CONFIG_NET_PKT_RX_COUNT CONFIG_NET_PKT_TX_COUNT \
             CONFIG_NET_BUF_RX_COUNT CONFIG_NET_BUF_TX_COUNT \
             CONFIG_COMMON_LIBC_MALLOC_ARENA_SIZE; do
        [ -n "${!k:-}" ] && EXTRA+=("-D${k}=${!k}")
    done
    # ISLAND_BOARD_KCONFIG="CONFIG_A=y CONFIG_B=2": any Kconfig symbol, as -D.
    # `just board-build-diag` sets it (with its own build dir).
    for kv in ${ISLAND_BOARD_KCONFIG:-}; do
        case "$kv" in CONFIG_*=*) EXTRA+=("-D$kv");;
            *) echo "board-build: ISLAND_BOARD_KCONFIG entry '$kv' is not CONFIG_<name>=<value>" >&2; exit 2;; esac
    done
    [ ${#EXTRA[@]} -gt 0 ] && echo "board-build: env overrides -> ${EXTRA[*]}"
    # ISLAND_BOARD_SNIPPETS="island-booth": more snippets (src/zephyr_entry/
    # snippets), after the link; `just board-build-booth` sets it.
    SNIP=()
    for sn in ${ISLAND_BOARD_SNIPPETS:-}; do SNIP+=(-S "$sn"); done
    [ ${#SNIP[@]} -gt 0 ] && echo "board-build: extra snippets -> ${SNIP[*]}"

    if [ ${#EXTRA[@]} -eq 0 ] && [ ${#SNIP[@]} -eq 0 ]; then
        if [ "{{BOARD_BUILD_DIR}}" != build-board ]; then
            echo "board-build: the gate image builds in nano-ros's build dir, linked as build-board;" >&2
            echo "board-build:   BOARD_BUILD_DIR={{BOARD_BUILD_DIR}} names a variant, which needs a snippet or an override" >&2
            exit 2
        fi
        nros build zephyr --zephyr-workspace "$ISLAND_ZEPHYR_WS"
        ln -sfn build/zephyr-zenoh/{{BRINGUP}}__zephyr_west build-board
        echo "board-build: build-board -> $(readlink build-board)"
    else
        if [ "{{BOARD_BUILD_DIR}}" = build-board ]; then
            echo "board-build: a variant needs its own BOARD_BUILD_DIR (build-board is the gate image)" >&2
            exit 2
        fi
        # The bare west road: the island's link snippet (the gate image states
        # it as os_config, which only `nros build` reads), the image's
        # capabilities through `nros config show`, and nano-ros's CMake package
        # and Zephyr module from the installed SDK, beside hal_nxp.
        # ISLAND_NROS_ROOT: a patched nano-ros checkout, the diag image's
        # (tools/diag/build-diag.sh); never set for the booth or floor images.
        nros_sdk="${ISLAND_NROS_ROOT:-$(nros locate nano-ros)}"
        caps="$PWD/build/nros/nros_capabilities.cmake"
        mkdir -p "$(dirname "$caps")"
        nros config show --workspace "$PWD" --system {{BRINGUP}} --format cmake > "$caps"
        west build -b {{BOARD}} -S {{BOARD_LINK}} "${SNIP[@]}" -d {{BOARD_BUILD_DIR}} $PWD/src/zephyr_entry -- \
            -C "$caps" \
            -Dnano_ros_ROOT="$nros_sdk" \
            -DNROS_IMAGE_SYSTEM_DIR=$PWD/src/{{BRINGUP}} -DNROS_IMAGE=zephyr \
            -DNROS_INTERFACE_SEARCH_PATH=$PWD/src \
            -DZEPHYR_EXTRA_MODULES="$nros_sdk;$hal_nxp" "${EXTRA[@]}"
    fi

    # A DERIVED value being right is not the question; whether it ARRIVED is.
    #
    # The knob chain here is two producers deep -- the entity inventory feeds
    # the message-bound sizes, which the knob resolver reads FIRST, inside
    # find_package(Zephyr) -- so the value delivered to the compiler settles
    # only on the third configure. nano-ros arms those re-configures and states
    # that ninja runs all three inside one `west build`. Measured on this board
    # 2026-09-06, it does not: a clean build dir gets 2 configures against 3
    # arming requests, and the image links with the pass-2 value.
    #
    # That is not cosmetic. The subscriber payload class arrives as the whole
    # linked CLOSURE (1496 B) instead of the SUBSCRIBED set (880 B), the arena
    # model bills three receive buffers per subscription at the wrong one, and
    # the image ships a 70296-byte arena where 46272 is correct -- 24 KB, on a
    # part with 320 KB of RAM. It is silent because over-sized always is.
    #
    # So the build refuses instead of flashing it. A stale pass converges when
    # `just board-build` runs again; the recipe does not loop by itself, since
    # a build that quietly re-runs hides how many passes the chain needs, and
    # that number is the bug. One refusal cannot tell a stale pass from a real
    # mismatch (a Kconfig or -D value that differs from the derived one never
    # converges), so the recipe keeps the refused lines and compares them with
    # the previous refusal in the same build dir: the same lines twice is a
    # real mismatch, and the message says so instead of asking for a rerun.
    #
    # ONE line is tolerated, by name: NROS_DERIVED_SUBSCRIBED_TYPE_BOUNDS. It
    # is red on every build of this pin (phase6-W8b: "red only on the
    # upstream NROS_DERIVED_SUBSCRIBED_TYPE_BOUNDS line (phase-412 W4)"), a
    # second pass does not converge it, and until phase7-W1 it made this
    # recipe exit 1 on an image that had in fact linked. Same tolerance as
    # qemu-build (just/emulation.just). Any OTHER undelivered knob refuses.
    knob_log={{BOARD_BUILD_DIR}}/check-knob-delivery.log
    # nano-ros's checker, from the installed SDK (no `nros` verb runs it).
    if ! python3 "$(nros locate nano-ros)/scripts/check-knob-delivery.py" {{BOARD_BUILD_DIR}} > "$knob_log" 2>&1; then
        cat "$knob_log"
        if grep '^  - ' "$knob_log" \
                | grep -qv '^  - NROS_DERIVED_SUBSCRIBED_TYPE_BOUNDS='; then
            echo ""
            echo "board-build: REFUSING this image -- a resolved knob did not reach the compile."
            refused="$knob_log.refused"
            grep '^  - ' "$knob_log" | sort > "$refused.new"
            # (single quotes below: inside a double-quoted string the backticks
            # were a command substitution, so every refusal RAN another full
            # board build to print the line, recursively, until killed; found
            # 2026-09-25)
            if [ -f "$refused" ] && cmp -s "$refused" "$refused.new"; then
                echo "  The same knobs were refused on the previous pass in this build dir, so a"
                echo "  rerun will not converge them: the delivered value differs from the derived"
                echo "  one for another reason (for example a Kconfig or -D value that overrides it)."
            else
                echo "  This may be a stale pass (the delivered value one configure behind) or a"
                echo "  real mismatch; one pass cannot tell them apart."
                echo '  Run `just board-build` again: a stale pass converges; if the same knobs are'
                echo '  refused again, the next run reports a real mismatch.'
            fi
            mv "$refused.new" "$refused"
            exit 1
        fi
        echo "board-build: tolerating the known upstream SUBSCRIBED_TYPE_BOUNDS line (phase-412 W4); nothing else is red."
    else
        cat "$knob_log"
    fi
    rm -f "$knob_log.refused"
    # Pass the build dir through: a nested `just` starts a FRESH invocation and
    # does NOT inherit a `BOARD_BUILD_DIR=` override from the outer one, so a
    # bare `just board-size` here reported on `build-board` no matter which
    # directory was actually built. With `BOARD_BUILD_DIR=build-cyclone` and no
    # build-board present that surfaced as `ninja: error: unknown target
    # 'rom_report'` -- an error about the report, from a directory nobody built.
    just BOARD_BUILD_DIR={{BOARD_BUILD_DIR}} board-size
    # phase13-D5: the image against the priority plan it was derived from.
    just BOARD_BUILD_DIR={{BOARD_BUILD_DIR}} priority-check

# phase13-D5: hold the board image to the priority plan nano-ros derived for
# it (nano-ros RFC-0079): `nros codegen entry` records the plan and the task
# priorities in <build>/nros_priority_plan.json; nano-ros's checker resolves
# the band again from the image's .config and compares, and compares the
# generated entry's task table. With board=1 it also reads the supervisor
# record of the running board over SWD (the priorities the kernel gave the
# spin thread, the reaction thread and zenoh-pico's tasks at the first spin)
# and fails unless they agree with the plan.
#
# Check the board image (and with board=1 the running board) against its derived priority plan.
priority-check board="0":
    #!/usr/bin/env bash
    set -euo pipefail
    b="{{BOARD_BUILD_DIR}}"
    echo "priority-check: $b"
    # nano-ros's checker, from the installed SDK (no `nros` verb runs it).
    python3 "$(nros locate nano-ros)/scripts/check-sched-task-priority-plan-image.py" --derived-plan \
        "$b/nros_priority_plan.json" "$b/zephyr/.config" "$b/zephyr_entry_nros_main_generated.cpp"
    python3 - "$b/nros_priority_plan.json" <<'PY'
    import json, sys
    r = json.load(open(sys.argv[1]))
    p = r["plan"]
    print(f"  plan: transport {p['reserved'].get('transport')}, pool.app {p['app']} ({p['source']})")
    for t in r["sched_tasks"]:
        print(f"  task {t['name']}: {t['priority']} ({t['origin']}; spin period {t['spin_period_us']} us)")
    for n in r["ranks"]:
        print(f"  rank {n['node']}: {n['priority']} (period {n['period_us']} us, deadline {n['deadline_us']} us)")
    PY
    if [ "{{board}}" = "1" ]; then
        source scripts/board-env.sh 4.4 >/dev/null
        out="$(python3 tools/board/violations.py supervisor --elf "$b/zephyr/zephyr.elf")"
        printf '%s\n' "$out" | grep -E "priorit" || true
        printf '%s\n' "$out" | grep -q "priorities: AGREE with the plan" \
            || { echo "priority-check: the board's priorities do not agree with the plan" >&2; exit 1; }
    fi

# CARLA demo C5: the booth image, the gate image plus snippet island-booth
# (src/zephyr_entry/snippets/island-booth: CONFIG_ISLAND_LED=y, the MRM state on
# the board's RGB LED and a heartbeat on CAN LED0; C6: CONFIG_ISLAND_BUTTONS=y,
# SW1/SW2 recorded for the act; rtss-work-2026-demo:docs/design/carla-island-demo.md
# section 3),
# into build-board-booth. build-board, the gate image, is not touched.
#
# Build the booth image (LEDs and buttons on) into build-board-booth.
board-build-booth:
    ISLAND_BOARD_SNIPPETS="island-booth ${ISLAND_BOARD_SNIPPETS:-}" just BOARD_BUILD_DIR=build-board-booth board-build

# phase15-S4: the floor's fault-injection image, the gate image plus snippet
# island-floor-inject (src/zephyr_entry/snippets/island-floor-inject:
# CONFIG_ISLAND_DEBUG_FLOOR_INJECT=y, the three SWD words of
# violations.py floor-inject), into build-board-floor-inject. Test only:
# build-board, the gate image, carries none of the words.
#
# Build the floor fault-injection image into build-board-floor-inject.
board-build-floor-inject:
    ISLAND_BOARD_SNIPPETS="island-floor-inject ${ISLAND_BOARD_SNIPPETS:-}" just BOARD_BUILD_DIR=build-board-floor-inject board-build

# CARLA demo C6: the on-site check of SW1/SW2 on a running booth image. Attaches
# over SWD (no halt, no reflash) and prints every pad edge (PGPDI, no firmware
# in between) and every press the island records (island_button_record, with
# accepted/ignored and the handler's state), live, until Ctrl-C. Nothing else
# may hold the probe (no act running).
#
# Watch SW1/SW2 live on the board running the booth image (Ctrl-C to stop).
board-buttons elf="build-board-booth/zephyr/zephyr.elf":
    python3 tools/board/board_buttons.py watch --elf {{elf}}

# phase9-U3: the spin-latency diagnostic image (docs/tracing.md section 9,
# tools/diag/README.md). Applies the two diag patches to a nano-ros
# checkout at the pinned release's commit, named by ISLAND_NROS_ROOT (the
# installed SDK is shared and never patched), builds into build-board-diag (BOARD_DIAG_BUILD_DIR) with
# CONFIG_ISLAND_SPIN_DIAG and CONFIG_NROS_ZENOH_SERIAL_ISR_STATS (plus any
# CONFIG_X=value given here), and reverts the patches on any exit. build-board
# is not touched; never flash this image for a gate run.
#
# Build the spin-diag board image into build-board-diag (patches reverted after).
board-build-diag *conf:
    tools/diag/build-diag.sh {{conf}}

# Issue #6: a Python venv for the board tooling (pyocd, pyelftools), in this
# checkout, so the SWD tools import from this disk and not from ~/.local. On
# the development host /home is a seek-bound HDD: under other jobs' I/O,
# `pyocd list` took over 30 s and the re-arm helper's imports blocked 38 s
# (once over 6 min). The venv keeps the system site-packages (ROS, numpy and
# the rest still resolve as before); pyocd, pyelftools and their dependencies
# are installed into it even where ~/.local has them (--ignore-installed).
# rtss-work-2026-demo:tools/eval/run-board.sh puts <venv>/bin first on PATH
# when <venv>/bin/pyocd exists (RB_VENV, default this checkout's
# .venv-board). Versions match the host's: pyocd 0.44.0, pyelftools 0.32.
board-venv venv=".venv-board":
    #!/usr/bin/env bash
    set -eu
    python3 -m venv --system-site-packages "{{venv}}"
    "{{venv}}/bin/python" -m pip install -q --disable-pip-version-check --ignore-installed "pyocd==0.44.0" "pyelftools==0.32"
    "{{venv}}/bin/python" -c 'import pyocd, elftools; print("board-venv: pyocd", pyocd.__version__, "from", pyocd.__file__)'

# Flash the island. pyocd via MCU-Link; the runner comes from the board itself.
#
# WARNING: never `pyocd erase --chip` on this part. pyocd's pflash region spans
# 0x00400000-0x007FFFFF, which INCLUDES the 176 KB reserved for sBAF and HSE
# firmware. `west flash` sector-erases only what it writes, which is safe.
#
# It flashes the image the last `just board-build` produced and checked, and
# never rebuilds (`--no-rebuild`). A plain `west flash` first runs
# `cmake --build` on the build dir, and that rebuild is not board-build: it
# skips board-build's `sync`, its forced configure and its checks (the knob
# delivery refusal, priority-check, the size report). Measured 2026-11-07
# (tools/diag/README.md, "board-flash after a diag build"): after a diag
# build the rebuild re-ran cmake against metadata-probe sidecars keyed to the
# patched nano-ros tree, the sizing descriptor priced every subscription at
# the closure buffer, the levels backing grew 33,128 -> 64,544 B and the link
# failed with "region `DTCM' overflowed by 18336 bytes". A failed link is the
# lucky case; a smaller drift links and flashes an image nothing checked.
# So: edit, `just board-build`, then this.
#
# Flash the island to the board (MCU-Link + pyocd), without rebuilding.
board-flash:
    #!/usr/bin/env bash
    set -e
    elf="{{BOARD_BUILD_DIR}}/zephyr/zephyr.elf"
    if [ ! -f "$elf" ]; then
        echo "board-flash: no image at $elf -- run: just board-build" >&2
        exit 1
    fi
    echo "board-flash: $elf (sha256 $(sha256sum "$elf" | cut -c1-16)..., built $(date -r "$elf" '+%F %T'))"
    source scripts/board-env.sh 4.4
    west flash -d {{BOARD_BUILD_DIR}} -r pyocd --no-rebuild

# 320 KiB SRAM total for .data + .bss + heap + every stack.
#
# RAM/flash footprint — the number that decides whether this fits at all.
board-size:
    #!/usr/bin/env bash
    set -e
    source scripts/board-env.sh 4.4
    # A missing or unconfigured build dir makes ninja complain that `rom_report`
    # is an unknown target, which reads as "this build cannot produce a report"
    # rather than "there is no build here". Say the true thing.
    if [ ! -f "{{BOARD_BUILD_DIR}}/build.ninja" ]; then
        echo "board-size: no configured build at {{BOARD_BUILD_DIR}}" >&2
        echo "board-size: run 'just board-build' first (or pass BOARD_BUILD_DIR=<dir>)" >&2
        exit 1
    fi
    # The image first, and fatally: the report targets depend on zephyr.elf and
    # relink it (the cargo step is always out of date), so a link error must
    # not hide behind the advisory reports below.
    west build -d {{BOARD_BUILD_DIR}} > "{{BOARD_BUILD_DIR}}/board-size-link.log" 2>&1 \
        || { tail -40 "{{BOARD_BUILD_DIR}}/board-size-link.log"; echo "board-size: the image does not link" >&2; exit 1; }
    # The reports are ADVISORY (phase9-U2). Zephyr's size_report needs
    # `anytree`, which the workspace venv this repo provisions does not carry
    # (requirements-base.txt lists it; the nros provisioning installs a
    # subset; nano-ros issue 1870, after the pin: `--create` installs it and
    # setup warns), so both reports fail with ModuleNotFoundError until it is
    # installed by hand (docs/demo-runbook.md section 5).
    # The `| tail -20` this used to end in hid that (no pipefail), so the
    # traceback scrolled past and the recipe exited 0. A report failure is
    # printed, named, and does not fail board-build; the linker's own
    # "Memory region" table above is the footprint of record.
    for rep in rom_report ram_report; do
        echo "-- $rep --"
        log="{{BOARD_BUILD_DIR}}/board-size-$rep.log"
        if west build -d {{BOARD_BUILD_DIR}} -t "$rep" > "$log" 2>&1; then
            tail -20 "$log"
        else
            why="$(grep -E 'Error|error:' "$log" | grep -v '^FATAL ERROR' | tail -1)"
            echo "board-size: $rep failed (advisory, the image is fine): ${why:-see $log}"
            echo "board-size:   the full output is in $log"
        fi
    done

# Board DTS puts zephyr,console on lpuart2. Ctrl-A k to quit screen.
#
# Console over the DCD-LZ adapter's FTDI header.
board-console port="/dev/ttyUSB0" baud="115200":
    screen {{port}} {{baud}}

# Wipe the board build tree.
board-clean:
    rm -rf {{BOARD_BUILD_DIR}}

# ── Run guards (trace-native) ───────────────────────────────────────────────
# Refuse to double-start the island: a second copy collides with the first
# one's ports and participant. Stale pgid files are cleaned up.
[private]
_not-running file label:
    #!/usr/bin/env bash
    pg=$(cat {{file}} 2>/dev/null) || exit 0
    if kill -0 -- -"$pg" 2>/dev/null; then
        echo "{{label}} already running (pgid $pg) -- stop it first"; exit 1
    fi
    rm -f {{file}}

[private]
_island-image-check target:
    #!/usr/bin/env bash
    if [ "{{target}}" = "zephyr" ]; then
        [ -x ./build-zephyr/zephyr/zephyr.exe ] || { echo "no zephyr image — run: just zephyr-build"; exit 1; }
    else
        [ -x ./{{BUILD_DIR}}/src/native_entry/native_entry ] || { echo "no native image — run: just build"; exit 1; }
    fi

# The zephyr island's cyclone profile is COMPILE-TIME: env CYCLONEDDS_URI
# never reaches zephyr.exe (native_sim getenv sees no host environment —
# nano-ros issue 0367). It is baked via CONFIG_NROS_CYCLONE_CONFIG_XML in
# src/native_sim_entry/prj-cyclonedds.conf; edit there + `just zephyr-build`.

# The CI job locally (.github/check-contracts.sh): `play_launch check` on every
# contract with check.yml's pinned wheel, in build/l3-ci, under env -i.
# Was `l3-check` before phase 14; the alias stays.
#
# play_launch check on every contract with the CI's pinned wheel (build/l3-ci). phase8-W3
contract-check:
    #!/usr/bin/env bash
    set -eo pipefail
    ver="$(sed -n 's/^ *PLAY_LAUNCH_VERSION: *"\(.*\)"/\1/p' .github/workflows/check.yml)"
    venv=build/l3-ci/play_launch-$ver
    # play_launch[humble] from the GitHub release's assets until PyPI has the
    # per-distribution projects (check.yml says why); a local wheelhouse
    # (PLAY_LAUNCH_WHEELHOUSE/play_launch-<ver>) wins.
    links="https://github.com/NEWSLabNTU/play_launch/releases/expanded_assets/v$ver"
    wh="${PLAY_LAUNCH_WHEELHOUSE:-}"
    [ -n "$wh" ] && [ -d "$wh/play_launch-$ver" ] && links="$wh/play_launch-$ver"
    [ -x $venv/bin/play_launch ] || { python3 -m venv $venv && $venv/bin/pip install -q "play_launch[humble]==$ver" --find-links "$links"; }
    # The msg pkgs on the ament index (island #16), as CI builds them: every
    # contract field is then resolved, and check-contracts.sh fails one that
    # is not. colcon may live outside /usr/bin (a pip install).
    colcon_dir="$(dirname "$(command -v colcon)")"
    env -i HOME="$HOME" USER="$USER" PATH="/usr/bin:/bin:$colcon_dir" PLAY_LAUNCH="$PWD/$venv/bin/play_launch" \
        bash -c 'source /opt/ros/humble/setup.bash && scripts/build-host-msgs.sh build/msgs_ws >/dev/null \
            && source build/msgs_ws/install/setup.bash && exec .github/check-contracts.sh'

alias l3-check := contract-check

# phase15-S3: the supervisor's standstill verdicts on the host (route 2 and
# route 3: met, missed, stale sample; src/zephyr_entry/src/
# island_supervisor_judge.h) and the record decoder against its layout;
# island #14: the spin diag's recorder on the host (per-level lateness against
# each interval's park bound) and spin_diag.py against the blob it writes.
supervisor-test:
    mkdir -p build/tests
    cc -std=c11 -Wall -Wextra -Werror -o build/tests/supervisor_judge tests/supervisor/test_judge.c
    build/tests/supervisor_judge
    python3 tools/board/violations.py selftest
    cc -std=c11 -Wall -Wextra -Werror -Itests/spin_diag -o build/tests/spin_diag tests/spin_diag/test_spin_diag.c
    build/tests/spin_diag build/tests/spin_diag.bin
    python3 tools/board/spin_diag.py selftest build/tests/spin_diag.bin

import 'just/emulation.just'
import 'just/tracing.just'
import 'just/board-peer.just'
