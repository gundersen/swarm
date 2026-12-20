#!/bin/bash
# Clones or updates Swarm on your Mac and runs the interactive setup script.
#
# Usage:
#   bash <(curl -fsSL https://raw.githubusercontent.com/Desert-Ant-Labs/swarm/main/install.sh)
#   ./install.sh
set -eu

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  bold=$'\e[1m' dim=$'\e[2m' reset=$'\e[0m'
  green=$'\e[32m' red=$'\e[31m'
else
  bold='' dim='' reset='' green='' red=''
fi

note() { printf '   %s%s%s\n' "$dim" "$1" "$reset"; }
ok()   { printf '   %s✓%s %s\n' "$green" "$reset" "$1"; }
die()  { printf '\n   %s✗ %s%s\n\n' "$red" "$1" "$reset" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] || die "Swarm builds on macOS. Run this on your Mac."

# If run from inside a Swarm clone, use that folder directly.
script_dir=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
fi

if [ -n "$script_dir" ] && [ -f "$script_dir/project.yml" ] && [ -x "$script_dir/scripts/configure.sh" ]; then
  exec "$script_dir/scripts/configure.sh" "$@"
fi

printf '\n   %sSwarm%s\n' "$bold" "$reset"
note "Downloading Swarm on this Mac."
printf '   %s───────────────────────────────────────────────────────%s\n\n' "$dim" "$reset"

# git is needed to clone the repository. On a fresh Mac, git comes with Xcode or Command Line Tools.
if ! command -v git >/dev/null 2>&1; then
  die "git isn't installed yet. Install Xcode 27 or later from the Mac App Store, open Xcode once, then run this command again."
fi

target=${SWARM_DIR:-"$HOME/Developer/swarm"}
repo="https://github.com/Desert-Ant-Labs/swarm.git"

if [ -d "$target/.git" ]; then
  ok "Found Swarm in $target"
  if git -C "$target" diff --quiet 2>/dev/null && git -C "$target" diff --cached --quiet 2>/dev/null; then
    if git -C "$target" pull --ff-only -q 2>/dev/null; then
      ok "Updated to latest"
    else
      note "Skipped update; continuing with local copy"
    fi
  else
    note "Local changes present; continuing without pulling"
  fi
elif [ -e "$target" ]; then
  die "$target already exists and isn't a Swarm git repository. Move it aside or set SWARM_DIR to another folder."
else
  note "Cloning Swarm into $target..."
  mkdir -p "$(dirname "$target")"
  git clone -q "$repo" "$target"
  ok "Cloned into $target"
fi

SWARM_FROM_INSTALLER=1 exec "$target/scripts/configure.sh" "$@"
