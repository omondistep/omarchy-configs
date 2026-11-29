#!/usr/bin/env bash
# Copy the current machine's Omarchy settings back into this repo.
set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="$REPO_DIR/manifest.tsv"

while IFS=$'\t' read -r type repo target || [[ -n ${type:-} ]]; do
  [[ -z ${type:-} || $type == \#* ]] && continue

  src="$HOME/$target"
  dest="$REPO_DIR/$repo"

  if [[ ! -e $src && ! -L $src ]]; then
    echo "Skipping missing $target"
    continue
  fi

  case $type in
    file)
      mkdir -p -- "$(dirname -- "$dest")"
      cp -a -- "$src" "$dest"
      ;;
    dir)
      mkdir -p -- "$dest"
      find "$dest" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
      cp -a -- "$src/." "$dest/"
      ;;
    link)
      [[ ! -e $dest && ! -L $dest ]] || rm -rf -- "$dest"
      mkdir -p -- "$(dirname -- "$dest")"
      cp -a -- "$src" "$dest"
      ;;
    *)
      echo "Unknown manifest type '$type' for $repo" >&2
      exit 1
      ;;
  esac
done < "$MANIFEST"

echo "Synced from this machine. Review with: git status && git diff"
