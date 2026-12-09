#!/bin/sh
# Uninstalls the user-installed VirtualDJ flatpak and deletes its app data
# (~/.var/app/com.virtualdj.VirtualDJ, including the Wine prefix, VirtualDJ
# installation, settings, and logs) so you can reinstall from scratch.
#
# Leaves .flatpak-builder/ (module cache and ccache) intact so ./build.sh
# rebuilds stay fast, and does not touch ~/Music or ~/Documents.
set -eu

APP_ID=com.virtualdj.VirtualDJ

case "${1:-}" in
    -h|--help)
        cat <<EOF
Usage: $(basename "$0") [flatpak-uninstall-options...]

Uninstalls the user-installed $APP_ID flatpak and deletes its app data
(~/.var/app/$APP_ID, including the Wine prefix and VirtualDJ settings/logs).
Preserves .flatpak-builder/ (ccache) and ~/Music / ~/Documents.
EOF
        exit 0
        ;;
esac

DATA_DIR="${HOME:?HOME is not set}/.var/app/$APP_ID"

flatpak kill "$APP_ID" 2>/dev/null || true

installed=$(flatpak list --user --all --columns=ref)
refs=$(printf '%s\n' "$installed" | awk -v id="$APP_ID" '
    index($0, id "/") == 1 || index($0, id ".") == 1
')

if [ -n "$refs" ]; then
    # shellcheck disable=SC2086
    flatpak uninstall --user --delete-data -y "$@" $refs
else
    echo "No user-installed $APP_ID flatpak found."
fi

# Clean up any leftover auto-pin (e.g. .Debug from flatpak-builder --install)
pins=$(flatpak pin --user 2>/dev/null | awk -v id="$APP_ID" '
    index($1, "runtime/" id ".") == 1 || index($1, id ".") == 1 { print $1 }
' || true)
for pin in $pins; do
    flatpak pin --user --remove "$pin" >/dev/null 2>&1 || true
done

# flatpak uninstall --delete-data only removes ~/.var/app/<id> while the app is
# installed; remove any leftover data directory too so this script is idempotent.
if [ -d "$DATA_DIR" ]; then
    rm -rf "$DATA_DIR"
    echo "Removed $DATA_DIR"
fi
