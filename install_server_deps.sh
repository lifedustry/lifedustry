#!/bin/sh
set -eu

usage() {
	cat <<'EOF'
Usage: ./install_server_deps.sh [--check]

Install LuaJIT, LuaRocks, compiler prerequisites, and LuaSocket for the
standalone multiplayer server. Supported package managers: apt, pacman, dnf,
zypper, apk, and emerge. System packages may require sudo privileges.

  --check  Only verify that the server can load its LuaSocket transport.
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
	usage
	exit 0
fi

repo_dir=$(CDPATH= cd "$(dirname "$0")" && pwd)
cd "$repo_dir"

check_transport() {
	command -v luajit >/dev/null 2>&1 || return 1
	luajit -e 'require("src.net.transport")' >/dev/null 2>&1
}

if [ "${1:-}" = "--check" ]; then
	if check_transport; then
		printf 'Server dependencies are ready.\n'
		exit 0
	fi
	printf 'LuaJIT or LuaSocket is missing. Run ./install_server_deps.sh\n' >&2
	exit 1
fi

if [ "$#" -gt 0 ]; then
	usage >&2
	exit 2
fi

if [ "$(id -u)" = 0 ]; then
	privilege=""
elif command -v sudo >/dev/null 2>&1; then
	privilege="sudo"
else
	printf 'Install needs root privileges; install sudo or run this script as root.\n' >&2
	exit 1
fi

if [ -f /etc/os-release ]; then
	. /etc/os-release
else
	ID=unknown
	ID_LIKE=
fi

install_packages() {
	if [ -n "$privilege" ]; then
		"$privilege" "$@"
	else
		"$@"
	fi
}

case "$ID:$ID_LIKE" in
	debian:*|ubuntu:*|linuxmint:*|pop:*|*:debian*)
		install_packages apt-get update
		install_packages apt-get install -y luajit luarocks lua5.1 liblua5.1-0-dev build-essential
		;;
	arch:*|manjaro:*|endeavouros:*|*:arch*)
		install_packages pacman -S --needed --noconfirm luajit luarocks base-devel
		;;
	fedora:*|*:fedora*)
		install_packages dnf install -y luajit luajit-devel luarocks gcc make
		;;
	opensuse*:*)
		install_packages zypper --non-interactive install luajit luajit-devel luarocks gcc make
		;;
	alpine:*)
		install_packages apk add --no-cache luajit luajit-dev luarocks build-base
		;;
	gentoo:*|*:gentoo*)
		install_packages emerge --ask=n dev-lang/luajit dev-lua/luarocks sys-devel/gcc sys-devel/make
		;;
	*)
		printf 'Unsupported distro: %s. Install LuaJIT, LuaRocks and LuaJIT development headers manually.\n' "$ID" >&2
		exit 1
		;;
esac

if ! command -v luarocks >/dev/null 2>&1; then
	printf 'LuaRocks was not found after installing system packages.\n' >&2
	exit 1
fi

luarocks --lua-version=5.1 --local install luasocket

if ! check_transport; then
	printf 'LuaSocket installed, but LuaJIT still cannot load src/net/transport.lua. Check your LuaRocks Lua 5.1 paths.\n' >&2
	exit 1
fi

printf '\nServer dependencies are ready. Start the server with:\n  luajit src/net/server.lua\n'