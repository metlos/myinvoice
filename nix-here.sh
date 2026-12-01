#!/bin/sh
set -eu

# flake inputs are fetched over ssh from gitlab.com; make sure the agent
# holds a key for it before handing SSH_AUTH_SOCK to the container.
if ! ssh -o BatchMode=yes -o ConnectTimeout=5 -T git@gitlab.com 2>&1 | grep -q "Welcome to GitLab"; then
  identity=$(ssh -G gitlab.com | awk '$1 == "identityfile" { print $2; exit }')
  if [ -n "${identity:-}" ]; then
    ssh-add "$(eval echo "$identity")"
  fi
fi

# Only allocate a pty when actually attached to one: with -t, the
# containerized process writes stdout+stderr (progress, warnings, ANSI
# color codes) to the same pty device, so a caller capturing our stdout via
# $(...) or a pipe gets them merged in — corrupting anything that expects
# clean output (e.g. `nix build --print-out-paths`).
ttyflags=""
[ -t 0 ] && ttyflags="${ttyflags}i"
[ -t 1 ] && ttyflags="${ttyflags}t"
[ -n "$ttyflags" ] && ttyflags="-$ttyflags"

# store = local: 'auto' can transiently resolve to the daemon store when a
# stale socket briefly exists at /nix/var/nix/daemon-socket/socket (races
# from concurrent containers sharing the bind-mounted /nix), causing
# 'cannot connect to socket ...: Connection refused'. We're always root
# here with build-users-group set, so local is always correct anyway.
podman run $ttyflags --rm \
  --security-opt label=disable \
  --pids-limit=-1 \
  -v .:/workspace:Z \
  -v ~/.local/state/nix-store/:/nix:Z \
  -v "$SSH_AUTH_SOCK:/ssh-agent" -e SSH_AUTH_SOCK=/ssh-agent \
  -v ~/.ssh/config:/root/.ssh/config:ro,z \
  -v ~/.ssh/known_hosts:/root/.ssh/known_hosts:ro,z \
  -w /workspace \
  -e NIX_CONFIG="extra-platforms = aarch64-linux
experimental-features = nix-command flakes
store = local" \
  nixos/nix $@
