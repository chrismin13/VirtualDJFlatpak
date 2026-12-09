#!/bin/bash
# VirtualDJ Flatpak launcher: prepares the Wine prefix, installs VirtualDJ on
# first run and starts it.
#
#   virtualdj [args...]        start VirtualDJ (installing it first if needed)
#   virtualdj --install [msi]  (re)install from the given .msi, or download the latest
#   virtualdj --winecfg | --regedit | --shell
#
# To force-quit everything: flatpak kill com.virtualdj.VirtualDJ
# (each `flatpak run` has its own PID namespace, so `wineserver -k` can't reach
# processes started by another instance)
#
# Environment:
#   VDJ_WINE_DRIVER=wayland|x11   Wine graphics driver (default: wayland; under X11
#                                 VirtualDJ's popups flicker and it can hold on to input)
#   VDJ_NO_DXVK=1                 use Wine's own D3D11/D3D12 instead of DXVK/VKD3D-Proton
#   PIPEWIRE_QUANTUM              PipeWire buffer size for WineASIO (default: 256/48000)
set -euo pipefail

DATA=/app/share/virtualdj-flatpak
# Bump when wine-fixes.reg or the bundled DLLs change, so existing prefixes get updated
FIXES_VERSION=5
VDJ_DL_URL=https://virtualdj.com/download/pc

export WINEPREFIX="${WINEPREFIX:-$XDG_DATA_HOME/wine}"
export WINEDEBUG="${WINEDEBUG:--all}"
export PIPEWIRE_QUANTUM="${PIPEWIRE_QUANTUM:-256/48000}"
# VirtualDJ needs neither Mono nor Gecko; stop wineboot from offering to download them
export WINEDLLOVERRIDES="mscoree=;mshtml=${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}"

LOGDIR="$XDG_CACHE_HOME/logs"
mkdir -p "$LOGDIR"

notify() {
    echo "virtualdj: $1${2:+: $2}" >&2
    gdbus call --session --dest org.freedesktop.Notifications \
        --object-path /org/freedesktop/Notifications \
        --method org.freedesktop.Notifications.Notify \
        VirtualDJ 0 com.virtualdj.VirtualDJ "$1" "${2:-}" '[]' '{}' 10000 \
        >/dev/null 2>&1 || true
}

find_vdj() {
    find "$WINEPREFIX/drive_c/Program Files" -maxdepth 2 -iname virtualdj.exe -print -quit 2>/dev/null
}

setup_prefix() {
    if [ ! -f "$WINEPREFIX/system.reg" ]; then
        notify "Setting up VirtualDJ" "Creating the Wine environment…"
        wineboot -i
        wineserver -w
    fi

    if [ "$(cat "$WINEPREFIX/.flatpak-fixes" 2>/dev/null)" != "$FIXES_VERSION" ]; then
        cp -f "$DATA"/dxvk/*.dll "$DATA"/vkd3d-proton/*.dll "$WINEPREFIX/drive_c/windows/system32/"
        wine reg import "$DATA/wine-fixes.reg"
        # Builtins added after the prefix was created need their stub in system32
        cp -f /app/lib/wine/x86_64-windows/wineasio64.dll "$WINEPREFIX/drive_c/windows/system32/"
        wine regsvr32 /s wineasio64.dll || echo "virtualdj: WineASIO registration failed" >&2
        wineserver -w
        echo "$FIXES_VERSION" > "$WINEPREFIX/.flatpak-fixes"
    fi
}

# VirtualDJ's experimental skin engine flickers and drops clicks under Wine.
# Only the default ("auto") is changed, so choosing "yes" in settings sticks.
apply_vdj_defaults() {
    local settings="$WINEPREFIX/drive_c/users/$(id -un)/AppData/Local/VirtualDJ/settings.xml"
    if [ -f "$settings" ]; then
        sed -i 's|<experimentalSkinEngine>auto</experimentalSkinEngine>|<experimentalSkinEngine>no</experimentalSkinEngine>|' "$settings"
    else
        mkdir -p "$(dirname "$settings")"
        printf '<?xml version="1.0" encoding="UTF-8"?>\n<settings>\n\t<experimentalSkinEngine>no</experimentalSkinEngine>\n</settings>\n' > "$settings"
    fi
}

install_vdj() {
    local msi="${1:-}" downloaded=
    if [ -z "$msi" ]; then
        msi="$XDG_CACHE_HOME/virtualdj-installer.msi"
        notify "Downloading VirtualDJ" "Fetching the latest installer from virtualdj.com…"
        if ! curl -fL --retry 3 -o "$msi.part" "$VDJ_DL_URL"; then
            notify "VirtualDJ download failed" "Check your connection, or run: flatpak run com.virtualdj.VirtualDJ --install /path/to/installer.msi"
            exit 1
        fi
        mv "$msi.part" "$msi"
        downloaded=1
    fi
    # Returns when the installer closes; don't wait on wineserver here, since
    # the installer's last page can start VirtualDJ
    # the exit code is not reliable (e.g. a failed "launch" checkbox); callers
    # check whether virtualdj.exe exists instead
    wine msiexec /i "$(winepath -w "$msi")" || true
    [ -n "$downloaded" ] && rm -f "$msi"
    return 0
}

case "${VDJ_WINE_DRIVER:-wayland}" in
    # Wine picks winewayland when there is no X display to connect to
    wayland) unset DISPLAY ;;
    x11) ;;
    *) echo "VDJ_WINE_DRIVER must be x11 or wayland" >&2; exit 1 ;;
esac

if [ -n "${VDJ_NO_DXVK:-}" ]; then
    WINEDLLOVERRIDES="$WINEDLLOVERRIDES;d3d9,d3d10core,d3d11,dxgi,d3d12,d3d12core=b"
fi

setup_prefix

case "${1:-}" in
    --install) shift; install_vdj "${1:-}"; exit 0 ;;
    --winecfg) exec wine winecfg ;;
    --regedit) exec wine regedit ;;
    --shell)   exec bash ;;
esac

apply_vdj_defaults

vdj="$(find_vdj)"
if [ -z "$vdj" ]; then
    install_vdj
    vdj="$(find_vdj)"
    if [ -z "$vdj" ]; then
        notify "VirtualDJ is not installed" "The installer did not finish."
        exit 1
    fi
fi

# Already started from the installer's last page: keep the sandbox alive until
# it quits instead of starting a second copy
if pgrep -f '[v]irtualdj\.exe' >/dev/null; then
    wineserver -w
    exit 0
fi

cd "$(dirname "$vdj")"
wine "$vdj" "$@" 2>&1 | tee "$LOGDIR/virtualdj.log"
