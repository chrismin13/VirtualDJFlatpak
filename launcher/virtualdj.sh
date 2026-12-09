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
FIXES_VERSION=8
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
        # Headless TabTip.exe bridges Windows touch-keyboard show/hide calls to Wayland text-input
        mkdir -p "$WINEPREFIX/drive_c/Program Files/Common Files/Microsoft Shared/ink"
        cp -f "$DATA/TabTip.exe" "$WINEPREFIX/drive_c/Program Files/Common Files/Microsoft Shared/ink/TabTip.exe"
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

download_vdj() {
    local url="$1" dest="$2"
    if [ -z "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] || ! command -v zenity >/dev/null 2>&1; then
        notify "Downloading VirtualDJ" "Fetching the latest installer from virtualdj.com…"
        if ! curl -fL --retry 3 -o "$dest" "$url"; then
            rm -f "$dest"
            return 1
        fi
        return 0
    fi

    echo "virtualdj: Downloading VirtualDJ installer from $url…" >&2

    local dir curl_fifo zenity_fifo
    dir="$(mktemp -d)"
    curl_fifo="$dir/curl"
    zenity_fifo="$dir/zenity"
    mkfifo "$curl_fifo" "$zenity_fifo"

    local zenity_pid="" awk_pid="" curl_pid=""
    trap '
        [ -n "$curl_pid" ] && kill "$curl_pid" 2>/dev/null || true
        [ -n "$awk_pid" ] && kill "$awk_pid" 2>/dev/null || true
        [ -n "$zenity_pid" ] && kill "$zenity_pid" 2>/dev/null || true
        exec 3>&- 4<&- 5>&- 6<&- 2>/dev/null || true
        rm -rf "$dir" "$dest"
        exit 130
    ' INT TERM

    # Open both FIFOs synchronously in the parent so neither child can block
    # or lose buffered data if the other exits immediately.
    exec 3<>"$zenity_fifo"
    exec 4<"$zenity_fifo"
    zenity --progress \
        --class=com.virtualdj.VirtualDJ \
        --window-icon=/app/share/icons/hicolor/scalable/apps/com.virtualdj.VirtualDJ.svg \
        --title="VirtualDJ" \
        --text="Connecting to virtualdj.com…" \
        --percentage=0 \
        --width=460 \
        --auto-close \
        <&4 2>"$dir/zenity.err" 3>&- 4<&- &
    zenity_pid=$!
    exec 4<&-

    exec 5<>"$curl_fifo"
    exec 6<"$curl_fifo"
    gawk -v RS='[\r\n]+' '
        function fmt(s) {
            if (s ~ /[kK]$/) return substr(s, 1, length(s) - 1) " KB"
            if (s ~ /[MGTP]$/) return substr(s, 1, length(s) - 1) " " substr(s, length(s)) "B"
            return s " B"
        }
        /^[[:space:]]*%/ || /^[[:space:]]*Dload[[:space:]]+Upload/ { next }
        /^[[:space:]]*[0-9]+[[:space:]]+[0-9]/ && NF >= 9 {
            pct = $1 + 0
            total = $2
            rcvd = $4
            speed = ($NF != "0") ? $NF : ($7 != "0" ? $7 : "")
            left = (NF >= 12 && $11 ~ /^[0-9]+:[0-9:]+$/ && $11 != "00:00" && $11 != "0:00:00") ? $11 : ""
            if (total == "0") {
                if (rcvd == "0") next
                msg = "# Downloading VirtualDJ installer… " fmt(rcvd)
                if (speed != "") msg = msg " (" fmt(speed) "/s)"
                print msg
                fflush()
                next
            }
            if (pct > 100) next
            # Keep below 100 until curl exits cleanly, so redirects or final flushes
            # cannot trigger --auto-close prematurely.
            if (pct >= 100) pct = 99
            msg = "# Downloading VirtualDJ installer… " fmt(rcvd) " / " fmt(total)
            if (speed != "") {
                msg = msg " (" fmt(speed) "/s" (left != "" ? ", " left " left" : "") ")"
            }
            print msg
            print pct
            fflush()
            next
        }
        /^Warning:.*Will retry/ {
            print > "/dev/stderr"
            print "# Connection interrupted, retrying…"
            fflush()
            next
        }
        /[^[:space:]]/ { print > "/dev/stderr" }
    ' <&6 >&3 3>&- 5>&- 6<&- &
    awk_pid=$!
    exec 6<&-

    curl -fL --retry 3 -o "$dest" "$url" 2>&5 3>&- 5>&- &
    curl_pid=$!
    exec 5>&-

    local finished_pid="" rc=0
    wait -n -p finished_pid "$curl_pid" "$zenity_pid" || rc=$?

    if [ "$finished_pid" = "$zenity_pid" ]; then
        kill "$curl_pid" "$awk_pid" 2>/dev/null || true
        wait "$curl_pid" "$awk_pid" 2>/dev/null || true
        exec 3>&-
        local fallback=0
        grep -q 'cannot open display' "$dir/zenity.err" 2>/dev/null && fallback=1
        rm -rf "$dir" "$dest"
        trap - INT TERM
        if [ "$fallback" -eq 1 ]; then
            notify "Downloading VirtualDJ" "Fetching the latest installer from virtualdj.com…"
            if ! curl -fL --retry 3 -o "$dest" "$url"; then
                rm -f "$dest"
                return 1
            fi
            return 0
        fi
        return 130
    fi

    # curl finished first
    wait "$awk_pid" 2>/dev/null || true

    if [ "$rc" -eq 0 ]; then
        printf '# Download complete.\n100\n' >&3 2>/dev/null || true
        exec 3>&-
        wait "$zenity_pid" 2>/dev/null || true
        rm -rf "$dir"
        trap - INT TERM
        return 0
    fi

    kill "$zenity_pid" 2>/dev/null || true
    exec 3>&-
    wait "$zenity_pid" 2>/dev/null || true
    rm -rf "$dir" "$dest"
    trap - INT TERM
    return "$rc"
}

install_vdj() {
    local msi="${1:-}" downloaded=
    if [ -z "$msi" ]; then
        msi="$XDG_CACHE_HOME/virtualdj-installer.msi"
        local dl_rc=0
        download_vdj "$VDJ_DL_URL" "$msi.part" || dl_rc=$?
        if [ "$dl_rc" -eq 130 ]; then
            echo "virtualdj: Download cancelled" >&2
            exit 0
        elif [ "$dl_rc" -ne 0 ]; then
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
