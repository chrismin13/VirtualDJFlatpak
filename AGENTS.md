# AGENTS.md

Unofficial Flatpak wrapper for VirtualDJ on Linux (Wine + DXVK + VKD3D-Proton + WineASIO). Nothing proprietary is bundled.

## Local builds
- Run `./build.sh` to build and install locally (reuses `.flatpak-builder/` ccache).
- Run `./uninstall.sh` to uninstall the local Flatpak and delete its app data (`~/.var/app/com.virtualdj.VirtualDJ`) for a clean reinstall (keeps `.flatpak-builder/` ccache).
- `ref/`, `logs/`, `build-dir/`, and `.flatpak-builder/` are local scratch/build dirs (gitignored).

## CI & releases
- `.github/workflows/release.yml` builds the Flatpak, deploys the signed OSTree repo + `pages/index.html` to GitHub Pages (`vdjflatpak.chrismin13.com`), and attaches `com.virtualdj.VirtualDJ.flatpak` to a GitHub Release.
- Triggers **only** on `v*` tags (`git tag vX.Y.Z && git push origin vX.Y.Z`) or manual `workflow_dispatch`. Normal pushes to `main` do not run CI.
- Do **not** create/push tags or cut releases unless explicitly asked.
- Use plain, descriptive commit messages (no Conventional Commits or release bots).
