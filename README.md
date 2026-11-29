# omarchy-configs

Personal Omarchy settings, ready to restore on a fresh install.

## What is included

- Hyprland config (`~/.config/hypr/*.lua`, `hyprsunset.conf`, `xdph.conf`)
- Omarchy shell layout, menu extension, defaults, and branding
- Custom `sondiek.dashboard` shell plugin
- Terminal configs for foot, Alacritty, Ghostty, and Kitty
- Saved workspace layout default (`scrolling` on every workspace)
- YouTube launcher and `SUPER + SHIFT + Y` hotkey pinned to Brave
- YouTube and Spotify windows open on workspace 9
- Post-update hooks that reassert both of the above after `omarchy update`

Not included: `~/.XCompose` (it contains a personal email address), browser
profiles, theme-generated state, and timestamped backups.

## Restore on a new Omarchy install

1. Install Omarchy and boot into the desktop once.
2. If Brave is not installed, install it without changing your default browser:

   ```bash
   omarchy install browser brave
   ```

3. Clone this repo and run the installer as your normal user:

   ```bash
   git clone https://github.com/omondistep/omarchy-configs.git
   ./omarchy-configs/install.sh
   ```

4. If the dashboard widget does not show up immediately, log out and back in
   once.

The installer backs up anything it replaces to
`~/.local/share/omarchy-configs-backup/<timestamp>/`.

## Hardware note

`config/hypr/monitors.lua` matches the displays on the machine these settings
came from. On different hardware, delete or edit that file before running the
installer, then reload with `omarchy restart hyprctl`.

## Keeping the repo current

After changing settings on this machine:

```bash
cd ~/omarchy-configs
./sync.sh
git add -A
git commit -m "Sync Omarchy configs"
git push
```

`manifest.tsv` is the single source of truth for which files are managed. Add a
line there if you want another file included.

## Persistence after `omarchy update`

`config/omarchy/hooks/post-update.d/keep-scrolling-layout.sh` and
`keep-youtube-brave.sh` run late in every `omarchy update`, so the scrolling
workspace layout and the YouTube-in-Brave launcher survive updates.

## Visibility

This repo is public. Do not add tokens, passwords, API keys, or private keys.
