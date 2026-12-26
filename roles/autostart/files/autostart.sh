#!/bin/bash
# Ansible 이 관리한다(roles/autostart). 여기를 고치면 다음 실행 때 덮어쓴다.
#
# 로그인 때(그리고 interval 이 있으면 주기적으로) launchd 가 부른다.
#
#   autostart.sh app <앱 이름> [프로세스 이름]
#   autostart.sh utm_vm <VM 이름 또는 UUID>   (AUTOSTART_USB: 붙일 USB 장치 VID:PID, 공백으로 구분.
#                  AUTOSTART_GUEST_UPTIME·AUTOSTART_GUEST_SHUTDOWN: 아래 needs_cold_start)
#   autostart.sh command <명령> [인자...]
#
# 이미 켜져 있으면 아무것도 하지 않고 조용히 끝난다. 그래서 몇 번을 불러도 안전하다.
# command 는 AUTOSTART_CHECK(있으면)가 성공하면 이미 켜진 것으로 본다.
#
# macOS 기본 /bin/bash(3.2)로 돈다. Homebrew 의 bash·coreutils(timeout 등)에 기대지
# 않는다 — 부팅 직후에는 PATH 에 /opt/homebrew 가 없다.
set -u

name=${AUTOSTART_NAME:-autostart}
attempts=${AUTOSTART_ATTEMPTS:-10}
retry_delay=${AUTOSTART_RETRY_DELAY:-15}
network_timeout=${AUTOSTART_NETWORK_TIMEOUT:-120}
command_timeout=${AUTOSTART_COMMAND_TIMEOUT:-30}
utmctl=${AUTOSTART_UTMCTL:-/Applications/UTM.app/Contents/MacOS/utmctl}

ps=${AUTOSTART_PS:-/bin/ps}
stop_timeout=${AUTOSTART_STOP_TIMEOUT:-180}

pause_file=${AUTOSTART_PAUSE_DIR:+$AUTOSTART_PAUSE_DIR/$name}
# 지난 실행의 결과를 적어 두는 곳(로그를 바뀐 때만 남기려고).
state_dir="${TMPDIR:-/tmp}/autostart-state"
/bin/mkdir -p "$state_dir" 2>/dev/null

log() {
  printf '%s [%s] %s\n' "$(/bin/date '+%Y-%m-%d %H:%M:%S')" "$name" "$*"
}

# 명령 하나를 최대 $1 초만 기다린다. 응답이 없으면 죽이고 142 를 돌려준다.
#
# utmctl 은 Apple Event 로 UTM 과 이야기한다. 자동화 권한을 아직 안 줬으면 macOS 가
# 허락을 묻는 창을 띄우고, 그동안 utmctl 은 대답 없이 기다린다. 끊지 않으면 이
# 스크립트가 영영 끝나지 않고, launchd 는 그 사이 다음 interval 을 건너뛴다.
#
# 감시용 서브셸의 출력을 /dev/null 로 돌린다. 안 그러면 $(...) 로 결과를 받을 때
# 감시자가 sleep 하는 동안 파이프가 안 닫혀서 명령이 끝나도 $(...) 가 기다린다.
with_timeout() {
  local seconds=$1
  shift
  "$@" &
  local pid=$!
  (
    /bin/sleep "$seconds"
    kill "$pid" 2>/dev/null
  ) >/dev/null 2>&1 &
  local watcher=$!
  wait "$pid"
  local rc=$?
  kill "$watcher" 2>/dev/null
  wait "$watcher" 2>/dev/null
  # SIGTERM 으로 죽은 경우(128+15)를 시간 초과로 본다.
  [ "$rc" -eq 143 ] && return 142
  return "$rc"
}

# 자동 로그인 직후에는 네트워크가 아직 없을 수 있다. 네트워크 없이 뜬 서버 앱은
# 터널·푸시 연결을 못 맺고 그대로 멈춰 있는 경우가 있어, 기본 경로가 잡힐 때까지 기다린다.
# 끝내 안 잡혀도 실패로 보지 않는다 — 앱을 아예 안 켜는 것보다는 켜 두는 편이 낫다.
wait_for_network() {
  [ "$network_timeout" -gt 0 ] || return 0
  local waited=0
  until /sbin/route -n get default >/dev/null 2>&1; do
    if [ "$waited" -ge "$network_timeout" ]; then
      log "no default route after ${network_timeout}s; continuing without network"
      return 0
    fi
    /bin/sleep 5
    waited=$((waited + 5))
  done
}

app_is_running() {
  /usr/bin/pgrep -x -u "$(/usr/bin/id -u)" "$1" >/dev/null 2>&1
}

# open -g 는 앱을 띄우되 앞으로 가져오지 않는다. LaunchServices 를 거치므로 Apple
# Event 권한이 필요 없고, 앱은 launchd 가 아니라 LaunchServices 의 자식으로 뜬다.
# 그래서 앱이 스스로 다시 띄우든(--relaunch) 이 스크립트가 끝나든 상관없다.
start_app() {
  local app=${1:?app name required}
  local process=${2:-$1}
  app_is_running "$process" && return 0

  wait_for_network
  local attempt
  for ((attempt = 1; attempt <= attempts; attempt++)); do
    log "starting $app (attempt $attempt/$attempts)"
    /usr/bin/open -g -a "$app" || log "open -a $app failed with $?"
    /bin/sleep "$retry_delay"
    if app_is_running "$process"; then
      log "$app is running"
      return 0
    fi
  done
  log "gave up: $app is still not running after $attempts attempts"
  return 1
}

# VM 에 USB 장치를 붙인다. UTM 은 VM 을 켤 때 장치를 다시 붙이지 않으므로(재부팅·VM 재시작
# 뒤에는 Mac 쪽에 남는다) VM 이 떠 있을 때마다 확인한다. 이미 붙어 있으면 utmctl 이
# "already connected" 를 내고 아무것도 바꾸지 않는다 — 장치가 끊겼다 붙지 않는다.
# 장치가 Mac 에 꽂혀 있지 않으면 로그만 남기고 넘어간다.
#
# 같은 실패를 5분마다 로그에 쌓지 않도록, 결과가 지난번과 달라졌을 때만 남긴다(장치마다
# 마지막 결과를 상태 파일에 적어 둔다).
connect_usb_devices() {
  local vm=$1 device output result state_file previous
  for device in ${AUTOSTART_USB:-}; do
    output=$(with_timeout "$command_timeout" "$utmctl" usb connect "$vm" "$device" 2>&1)
    case "$output" in
      *"already connected"* | "") result=connected ;;
      *) result="failed: $output" ;;
    esac
    state_file="$state_dir/$name.usb.$(printf '%s' "$device" | /usr/bin/tr -c 'A-Za-z0-9' '_')"
    previous=$(/bin/cat "$state_file" 2>/dev/null)
    if [ "$result" != "$previous" ]; then
      case "$result" in
        connected) log "USB $device is connected to $vm" ;;
        *) log "could not connect USB $device to $vm: $output" ;;
      esac
      printf '%s' "$result" >"$state_file"
    fi
  done
}

# VM 을 돌리는 QEMU 프로세스의 "PID 나이(초)". 없으면 아무것도 찍지 않는다.
qemu_process() {
  "$ps" -axww -o pid=,etime=,command= | /usr/bin/awk -v vm="$1" '
    index($0, "QEMULauncher.app/") && (index($0 " ", " -name " vm " ") || index($0 " ", " -uuid " vm " ")) {
      # etime 은 [[일-]시:]분:초
      n = split($2, part, /[-:]/)
      split("1 60 3600 86400", unit, " ")
      for (i = 0; i < n; i++) seconds += part[n - i] * unit[i + 1]
      print $1, seconds
      exit
    }'
}

# VM 이 새로 부팅하지 않고 저장된 상태에서 이어서 켜졌는지. 그랬으면 0.
#
# UTM 은 Mac 이 꺼질 때 VM 을 끄지 않고 상태를 저장하고, 다음에 켤 때 이어서 돌린다. 이어서
# 켜진 게스트는 USB 장치가 그대로 꽂혀 있는 줄 알지만 실제로는 통신이 끊겨 있다. Zigbee
# 동글이 그렇게 죽었고(2026-12-26), 떼었다 붙여도 살아나지 않았다. 새로 부팅해야 한다.
#
# 게스트가 켜져 있던 시간이 QEMU 프로세스의 나이보다 길면 이어서 켜진 것이다. "했다" 는
# 표시가 아니라 지금 상태로 판단하므로, 새로 부팅한 뒤에는 몇 번을 물어도 아니라고 답한다.
# 확인이 끝난 프로세스는 적어 두고 5분마다 게스트에 다시 묻지 않는다.
needs_cold_start() {
  local vm=$1 tries=$2
  local checked="$state_dir/$name.checked" pid="" age="" uptime="" try
  [ -n "${AUTOSTART_GUEST_UPTIME:-}" ] && [ -n "${AUTOSTART_GUEST_SHUTDOWN:-}" ] || return 1
  for ((try = 1; try <= tries; try++)); do
    [ "$try" -gt 1 ] && /bin/sleep "$retry_delay"
    # 나이를 먼저 잰다. 게스트에 묻는 데 걸린 시간은 아래 여유(10초)로 덮는다.
    read -r pid age <<<"$(qemu_process "$vm")"
    [ -n "$pid" ] || continue
    [ "$(/bin/cat "$checked" 2>/dev/null)" = "$pid $(boot_id)" ] && return 1
    uptime=$(with_timeout "$command_timeout" /bin/bash -c "$AUTOSTART_GUEST_UPTIME" 2>/dev/null </dev/null)
    uptime=${uptime%%[. ]*}
    case "$uptime" in
      "" | *[!0-9]*) uptime="" ;;
      *) break ;;
    esac
  done
  # 게스트가 아직 대답하지 않는다. 모르는 채로 끄지 않고 다음 확인 때 다시 본다.
  [ -n "$uptime" ] || return 1
  # 물어보는 데 오래 걸렸을 수 있으니 나이를 다시 잰다.
  read -r pid age <<<"$(qemu_process "$vm")"
  [ -n "$pid" ] || return 1
  if [ "$uptime" -gt $((age + 10)) ]; then
    log "$vm was resumed from a saved state (up ${uptime}s, process ${age}s old)"
    return 0
  fi
  printf '%s %s' "$pid" "$(boot_id)" >"$checked"
  return 1
}

# 재부팅하면 PID 가 겹칠 수 있어 부팅 시각을 함께 적는다.
boot_id() {
  /usr/sbin/sysctl -n kern.bootsessionuuid 2>/dev/null
}

# 게스트에 정상 종료를 시키고 꺼질 때까지 기다린다. 안 꺼져도 강제로 끄지 않는다.
shut_down_guest() {
  local vm=$1 waited=0
  log "shutting $vm down to boot it afresh"
  # 끄는 도중 연결이 끊겨 실패로 끝날 수 있다. 결과는 VM 의 상태로 본다.
  with_timeout "$command_timeout" /bin/bash -c "$AUTOSTART_GUEST_SHUTDOWN" >/dev/null 2>&1 </dev/null
  until [ "$(with_timeout "$command_timeout" "$utmctl" status "$vm" 2>/dev/null)" = stopped ]; do
    if [ "$waited" -ge "$stop_timeout" ]; then
      log "$vm did not shut down within ${stop_timeout}s; leaving it running"
      return 1
    fi
    /bin/sleep 3
    waited=$((waited + 3))
  done
}

# UTM 4.5.1 부터 utm://start 같은 URL 동작이 없어졌다(웹 페이지가 VM 을 몰래 켤 수
# 있어서). 남은 길은 AppleScript 와 그것을 감싼 utmctl 뿐이다. 둘 다 Apple Event 라
# 처음 한 번 "자동화" 권한을 허락해야 한다. 허락 전에는 status 가 시간 초과로 끝나고
# 아래 로그가 그 사실을 알려 준다.
start_utm_vm() {
  local vm=${1:?vm name required}
  local attempt status tries=1 cold_started=""

  wait_for_network
  for ((attempt = 1; attempt <= attempts; attempt++)); do
    # utmctl 은 UTM 이 떠 있어야 대답한다. open 으로 먼저 띄우면 권한 없이도 UTM
    # 자체는 확실히 뜬다. 이미 떠 있으면 아무 일도 없다.
    app_is_running UTM || /usr/bin/open -g -a UTM || log "open -a UTM failed with $?"

    status=$(with_timeout "$command_timeout" "$utmctl" status "$vm" 2>&1)
    case "$status" in
      started | resuming)
        [ "$attempt" -gt 1 ] && log "$vm is $status"
        connect_usb_devices "$vm"
        # 방금 켰으면 게스트가 대답할 때까지 기다려 본다. 한 번 새로 켰으면 또 끄지 않는다.
        if [ -n "$cold_started" ] || ! needs_cold_start "$vm" "$tries"; then
          return 0
        fi
        shut_down_guest "$vm" || return 1
        cold_started=yes
        attempt=0
        continue
        ;;
      starting)
        # 아직 QEMU 가 다 뜨지 않아 USB 를 붙일 수 없다. 다음 시도에서 started 를 본다.
        log "$vm is starting; waiting (attempt $attempt/$attempts)"
        ;;
      stopped | paused)
        tries=$attempts
        # paused 에서 start 는 이어서 돌리기(resume)다. --hide 는 UTM 창을 숨긴다.
        log "starting $vm, which is $status (attempt $attempt/$attempts)"
        with_timeout "$command_timeout" "$utmctl" start --hide "$vm" ||
          log "utmctl start $vm failed with $?"
        ;;
      pausing | stopping | saving)
        log "$vm is $status; waiting (attempt $attempt/$attempts)"
        ;;
      *)
        log "utmctl status $vm failed (attempt $attempt/$attempts): ${status:-timed out}." \
          "If this repeats, allow Automation > UTM for this agent in" \
          "System Settings > Privacy & Security > Automation."
        ;;
    esac
    /bin/sleep "$retry_delay"
  done
  log "gave up: $vm is not running after $attempts attempts"
  return 1
}

# GUI 앱이 아닌 것(colima 같은 CLI 데몬)을 켠다. 명령이 0 으로 끝날 때까지 재시도한다.
#
# 확인 명령(AUTOSTART_CHECK)이 성공하면 아무것도 하지 않고 로그도 남기지 않는다. 그게
# 없으면 interval 마다 "already running" 같은 줄이 로그에 쌓인다. 확인 명령은 공백으로
# 나눠 실행하므로 인자에 공백이 없는 단순한 명령만 쓴다.
#
# 시간 제한을 걸지 않는다. colima start 는 VM 을 처음 띄울 때 몇 분 걸릴 수 있고, 중간에
# 죽이면 반쯤 뜬 VM 이 남는다. launchd 는 같은 작업을 겹쳐 돌리지 않으므로 오래 걸려도
# 다음 interval 과 부딪치지 않는다.
start_command() {
  [ "$#" -gt 0 ] || {
    log "command kind needs a command"
    return 64
  }
  local check=${AUTOSTART_CHECK:-}
  local attempt rc
  # shellcheck disable=SC2086 # 확인 명령은 일부러 공백으로 나눈다(위 설명).
  if [ -n "$check" ] && $check >/dev/null 2>&1; then
    return 0
  fi

  wait_for_network
  for ((attempt = 1; attempt <= attempts; attempt++)); do
    log "running $* (attempt $attempt/$attempts)"
    "$@"
    rc=$?
    if [ "$rc" -eq 0 ]; then
      log "$1 finished"
      return 0
    fi
    log "$1 failed with $rc"
    /bin/sleep "$retry_delay"
  done
  log "gave up: $* still fails after $attempts attempts"
  return 1
}

# 다른 작업(utm 역할이 VM 설정을 바꾸는 중 등)이 이 항목을 잠깐 멈춰 두었으면 아무것도
# 하지 않는다. 그 작업이 죽어 표시가 남았을 때를 대비해 1시간 넘은 표시는 무시하고 지운다.
if [ -n "$pause_file" ] && [ -e "$pause_file" ]; then
  if [ -n "$(/usr/bin/find "$pause_file" -mmin +60 2>/dev/null)" ]; then
    log "removing stale pause file $pause_file"
    /bin/rm -f "$pause_file"
  else
    exit 0
  fi
fi

kind=${1:-}
[ "$#" -gt 0 ] && shift
case "$kind" in
  app) start_app "$@" ;;
  utm_vm) start_utm_vm "$@" ;;
  command) start_command "$@" ;;
  *)
    log "unknown kind: '$kind' (expected app, utm_vm or command)"
    exit 64
    ;;
esac
