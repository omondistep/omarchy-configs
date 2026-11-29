#!/bin/bash
# Keep scrolling as the default workspace layout after omarchy update.
state="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/workspace-layouts"
mkdir -p "$state"
printf '%s\n' 'o.workspace_mode({ default = "scrolling" })' > "$state/default.lua"
