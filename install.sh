#!/usr/bin/env bash
# Restore personal Omarchy settings from this repo. Run on a fresh Omarchy install.
set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="$REPO_DIR/manifest.tsv"

if [[ ! -f $MANIFEST ]]; then
  echo "Missing manifest: $MANIFEST" >&2
  exit 1
fi

if ! command -v omarchy >/dev/null 2>&1; then
  echo "This installer is meant to be run on an Omarchy system." >&2
  exit 1
fi

BACKUP_DIR="$HOME/.local/share/omarchy-configs-backup/$(date +%s)"
echo "Existing files will be backed up to: $BACKUP_DIR"

backup() {
  local target=$1 rel=${1#"$HOME/"}
  [[ -e $target || -L $target ]] || return 0
  mkdir -p -- "$BACKUP_DIR/$(dirname -- "$rel")"
  cp -a -- "$target" "$BACKUP_DIR/$rel"
}

install_file() {
  local src=$1 dest=$2
  backup "$dest"
  mkdir -p -- "$(dirname -- "$dest")"
  cp -a -- "$src" "$dest"
}

install_dir() {
  local src=$1 dest=$2
  backup "$dest"
  mkdir -p -- "$dest"
  find "$dest" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
  cp -a -- "$src/." "$dest/"
}

install_link() {
  local src=$1 dest=$2 link_target
  link_target=$(readlink -- "$src" || true)
  if [[ -z $link_target ]]; then
    echo "Skipping ${dest#"$HOME/"}: repo entry is not a symlink" >&2
    return 0
  fi

  # A dangling plugin link can break the shell, so only restore it when its
  # target exists on this machine (Superwhisper installs /opt/superwhisper).
  local check=$link_target
  [[ $check == /* ]] || check="$(dirname -- "$src")/$check"
  if [[ ! -e $check ]]; then
    echo "Skipping ${dest#"$HOME/"}: link target $link_target is not installed"
    return 0
  fi

  backup "$dest"
  mkdir -p -- "$(dirname -- "$dest")"
  [[ ! -e $dest && ! -L $dest ]] || rm -rf -- "$dest"
  cp -a -- "$src" "$dest"
}

while IFS=$'\t' read -r type repo target || [[ -n ${type:-} ]]; do
  [[ -z ${type:-} || $type == \#* ]] && continue

  src="$REPO_DIR/$repo"
  dest="$HOME/$target"

  case $type in
    file)
      [[ -f $src ]] || { echo "Missing repo file: $repo" >&2; exit 1; }
      install_file "$src" "$dest"
      ;;
    dir)
      [[ -d $src ]] || { echo "Missing repo directory: $repo" >&2; exit 1; }
      install_dir "$src" "$dest"
      ;;
    link)
      [[ -L $src ]] || { echo "Missing repo symlink: $repo" >&2; exit 1; }
      install_link "$src" "$dest"
      ;;
    *)
      echo "Unknown manifest type '$type' for $repo" >&2
      exit 1
      ;;
  esac
done < "$MANIFEST"

echo "Applying settings..."
omarchy restart hyprctl >/dev/null 2>&1 || true
hyprctl configerrors || true
omarchy restart shell >/dev/null 2>&1 || true
omarchy restart terminal >/dev/null 2>&1 || true
update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true

# Make the two saved preferences live immediately, not just after the next update.
"$HOME/.config/omarchy/hooks/post-update.d/keep-scrolling-layout.sh" || true
"$HOME/.config/omarchy/hooks/post-update.d/keep-youtube-brave.sh" || true

echo "Done. If the dashboard widget is missing, log out and back in once."
echo "Backup of replaced files: $BACKUP_DIR"
