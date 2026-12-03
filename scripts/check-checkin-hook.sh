#!/bin/sh
# Confirm the global machine-checkin hook is installed, or install it.
# Idempotent and fast when already installed. Never uses --force.
# Do not run this against a shared agent box's real git config unless Dan asked.
#
# Exit codes:
#   0  hook is installed (or install was skipped on an agent/CI box)
#   2  core.hooksPath points somewhere else; ask Dan (no --force)
#   3  hook missing and the machine name is unclear; ask Dan
#   1  other error

set -eu

CHECKINS_REPO_HTTPS="${CHECKINS_REPO_HTTPS:-https://github.com/fishdan/checkins.git}"
CHECKINS_DIR="${CHECKINS_DIR:-${HOME}/.checkins}"
HOOKS_DEST="${GITHOOKS_PATH:-${HOME}/.githooks}"
# If CHECKIN_MACHINE is already in the environment, prefer it.

info() { printf '%s\n' "$*"; }
warn() { printf '%s\n' "$*" >&2; }

is_agent_or_ci() {
	# Shared / ephemeral environments where we must not touch global git config
	# unless Dan explicitly asked (CHECKIN_INSTALL_ON_AGENT=1).
	if [ "${CHECKIN_INSTALL_ON_AGENT:-}" = "1" ]; then
		return 1
	fi
	if [ "${CI:-}" = "true" ] || [ -n "${GITHUB_ACTIONS:-}" ]; then
		return 0
	fi
	host=$(hostname -s 2>/dev/null || hostname 2>/dev/null || printf '')
	host=${host%%.*}
	case $host in
	grok-bot-vm-* | codespaces-* | sandbox-* | runner-*)
		return 0
		;;
	esac
	if [ -d /home/box/sand-data ] && [ "$(id -un 2>/dev/null || true)" = "box" ]; then
		return 0
	fi
	return 1
}

hook_installed() {
	path=$(git config --global --get core.hooksPath 2>/dev/null || true)
	machine=$(git config --global --get checkin.machine 2>/dev/null || true)
	[ -n "$path" ] && [ -n "$machine" ] || return 1
	# Compare resolved paths when both exist.
	if [ -d "$path" ] && [ -d "$HOOKS_DEST" ]; then
		abs_path=$(CDPATH='' cd -- "$path" && pwd)
		abs_dest=$(CDPATH='' cd -- "$HOOKS_DEST" && pwd)
		[ "$abs_path" = "$abs_dest" ] || return 1
	else
		[ "$path" = "$HOOKS_DEST" ] || return 1
	fi
	[ -f "$path/commit-msg" ] && [ -f "$path/_lib.sh" ]
}

smoke_check() {
	machine=$(git config --global --get checkin.machine)
	tmp=$(mktemp -d)
	# Isolate only the test repo identity; still use the real global hooksPath
	# (that is what we are smoke-testing). This is safe: the repo lives in $tmp.
	git -C "$tmp" init -q -b main
	git -C "$tmp" config user.name "checkin-smoke"
	git -C "$tmp" config user.email "checkin-smoke@example.invalid"
	git -C "$tmp" commit -q --allow-empty -m "hook smoke test"
	trailer=$(git -C "$tmp" log -1 --format='%(trailers:key=Machine,valueonly)')
	count=$(git -C "$tmp" log -1 --format=%B | grep -c '^Machine: ' || true)
	rm -rf "$tmp"
	if [ "$trailer" != "$machine" ] || [ "$count" != "1" ]; then
		warn "error: smoke test failed (trailer='$trailer', count=$count, expected machine='$machine')"
		return 1
	fi
	info "Smoke test passed: commit trailer is Machine: $machine"
}

machine_name_is_clear() {
	name=$1
	[ -n "$name" ] || return 1
	case $name in
	bubuntu | della | plato) return 0 ;;
	DESKTOP-* | TRA-* | EC2AMAZ-* | grok-bot-vm-* | codespaces-* | sandbox-* | runner-*)
		return 1
		;;
	esac
	# A short, mostly alphabetic hostname is acceptable (e.g. a named Windows machine).
	case $name in
	*[!A-Za-z0-9._-]*) return 1 ;;
	esac
	# All-digit or very generic names are unclear.
	case $name in
	localhost | ubuntu | fedora | debian | windows | laptop | desktop)
		return 1
		;;
	esac
	return 0
}

if ! command -v git >/dev/null 2>&1; then
	warn "error: git is not on PATH"
	exit 1
fi

if hook_installed; then
	info "Check-in hook already installed."
	info "  core.hooksPath  = $(git config --global --get core.hooksPath)"
	info "  checkin.machine = $(git config --global --get checkin.machine)"
	exit 0
fi

existing=$(git config --global --get core.hooksPath 2>/dev/null || true)
if [ -n "$existing" ]; then
	warn "check-in hook is not fully installed, and core.hooksPath is already set to:"
	warn "  $existing"
	warn "Refusing to run install.sh --force. Ask Dan whether to replace that hooks path."
	exit 2
fi

if is_agent_or_ci; then
	info "Check-in hook is not installed. This looks like a shared agent or CI environment;"
	info "not installing into the real global git config. Ask Dan if this machine should be hooked."
	exit 0
fi

# Resolve a machine name: explicit env, existing config, or a clear hostname.
MACHINE=${CHECKIN_MACHINE:-$(git config --global --get checkin.machine 2>/dev/null || true)}
if [ -z "$MACHINE" ]; then
	MACHINE=$(hostname -s 2>/dev/null || hostname 2>/dev/null || printf '%s' "${COMPUTERNAME-}")
	MACHINE=${MACHINE%%.*}
fi
if ! machine_name_is_clear "$MACHINE"; then
	warn "check-in hook is not installed, and the machine name '$MACHINE' is unclear."
	warn "Ask Dan for a short stable name (bubuntu, della, plato, or a short Windows name),"
	warn "then re-run: CHECKIN_MACHINE=<name> $0"
	exit 3
fi

info "Installing check-in hook for machine '$MACHINE'..."
if [ -d "$CHECKINS_DIR/.git" ]; then
	git -C "$CHECKINS_DIR" fetch -q origin
	# Stay on the default branch if possible; do not force-push anything.
	if git -C "$CHECKINS_DIR" rev-parse --abbrev-ref HEAD >/dev/null 2>&1; then
		git -C "$CHECKINS_DIR" pull -q --ff-only origin "$(git -C "$CHECKINS_DIR" rev-parse --abbrev-ref HEAD)" || \
			git -C "$CHECKINS_DIR" pull -q --ff-only origin main || true
	fi
elif [ -x "$CHECKINS_DIR/install.sh" ]; then
	# A local checkout or copy is already present (for example a draft tree).
	info "Using existing checkins tree at $CHECKINS_DIR"
else
	mkdir -p "$(dirname -- "$CHECKINS_DIR")"
	git clone -q "$CHECKINS_REPO_HTTPS" "$CHECKINS_DIR"
fi

if [ ! -x "$CHECKINS_DIR/install.sh" ]; then
	warn "error: $CHECKINS_DIR/install.sh is missing or not executable."
	warn "If fishdan/checkins PR #1 is not merged yet, the installer is not on main."
	exit 1
fi

# Never pass --force.
"$CHECKINS_DIR/install.sh" --machine "$MACHINE" --dest "$HOOKS_DEST"
smoke_check
info "Check-in hook installed for machine '$MACHINE'."
exit 0
