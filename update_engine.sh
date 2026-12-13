#!/bin/sh
set -eu

cd "$(dirname "$0")"
git submodule sync engine
git submodule update --init --remote engine

printf 'Engine updated to '
git -C engine rev-parse --short HEAD