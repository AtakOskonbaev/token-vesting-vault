#!/usr/bin/env bash
# One-time setup: turns this folder into a git repo, installs forge-std + OpenZeppelin v5 as submodules,
# then builds and runs the tests. Requires Foundry (https://getfoundry.sh) and git.
set -e
if [ ! -d .git ]; then
  git init -q
  git add -A
  git commit -qm "initial commit"
fi
forge install foundry-rs/forge-std OpenZeppelin/openzeppelin-contracts@v5.1.0
forge build
forge test
