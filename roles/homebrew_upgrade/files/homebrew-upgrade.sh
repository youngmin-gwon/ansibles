#!/bin/bash
# Ansible 이 관리한다(roles/homebrew_upgrade). 여기를 고치면 다음 실행 때 덮어쓴다.
#
# 화면 없이 늘 켜져 있는 홈랩 Mac 의 Homebrew formula 를 주마다 올린다. 보안 수정이
# 사람 손을 기다리지 않게.
#
# cask(앱)는 올리지 않는다. UTM 을 올리면 앱이 다시 시작되며 Home Assistant VM 이 꺼지고,
# Tailscale·BlueBubbles 도 잠깐 끊긴다. 대신 올릴 것이 생기면 알린다(목록이 바뀔 때만).
#
# macOS 기본 /bin/bash(3.2)와 /usr/bin 도구만 쓴다.
set -u

brew=${HOMEBREW_UPGRADE_BREW:-/opt/homebrew/bin/brew}
state_dir=${HOMEBREW_UPGRADE_STATE_DIR:?HOMEBREW_UPGRADE_STATE_DIR is required}

log() {
  printf '%s [homebrew-upgrade] %s\n' "$(/bin/date '+%Y-%m-%d %H:%M:%S')" "$*"
}

notify() {
  [ -n "${NOTIFY_COMMAND:-}" ] && [ -x "$NOTIFY_COMMAND" ] && "$NOTIFY_COMMAND" "$@"
  return 0
}

die() {
  log "failed: $*"
  notify "Homebrew 업데이트 실패" "$*"
  exit 1
}

export HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_INSTALL_FROM_API_HINT=1
# sudo 를 부르려 하면 암호를 기다리며 멈추지 말고 실패하게 한다.
export HOMEBREW_NO_SUDO=1

/bin/mkdir -p "$state_dir" || die "cannot create $state_dir"

log "updating Homebrew"
"$brew" update --quiet 2>&1 || die "brew update failed (log: ~/Library/Logs/homebrew-upgrade)"

outdated=$("$brew" outdated --formula --quiet 2>&1) || die "brew outdated failed: $outdated"
if [ -n "$outdated" ]; then
  log "upgrading: $(printf '%s' "$outdated" | /usr/bin/tr '\n' ' ')"
  "$brew" upgrade --formula 2>&1 ||
    die "brew upgrade failed for some of: $(printf '%s' "$outdated" | /usr/bin/tr '\n' ' ')"
  log "upgraded"
else
  log "formulae are up to date"
fi

# 앱은 사람이 때를 골라 올린다. 같은 목록을 매주 다시 알리지 않는다.
casks=$("$brew" outdated --cask --quiet 2>/dev/null | /usr/bin/sort | /usr/bin/tr '\n' ' ')
previous=$(/bin/cat "$state_dir/outdated-casks" 2>/dev/null)
if [ "$casks" != "$previous" ]; then
  printf '%s' "$casks" >"$state_dir/outdated-casks"
  if [ -n "$casks" ]; then
    log "apps with updates (not upgraded): $casks"
    notify "앱 업데이트 있음" "직접 올려 주세요(brew upgrade --cask): $casks"
  fi
fi
exit 0
