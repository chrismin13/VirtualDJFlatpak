#!/bin/sh
# Builds and installs the flatpak for the current user.
#
# The build state (module cache and ccache) lives in .flatpak-builder/ next to
# this script, so it survives reboots. ccache keeps rebuilds after a Wine patch
# change down to the files the patch touches instead of all of Wine.
# rofiles-fuse is skipped so the build also works where FUSE mounts aren't
# allowed (sandboxed shells, CI).
set -e
cd "$(dirname "$0")"
exec flatpak-builder --user --install --force-clean --ccache --disable-rofiles-fuse --jobs=10 \
    --state-dir=.flatpak-builder build-dir com.virtualdj.VirtualDJ.yml "$@"
