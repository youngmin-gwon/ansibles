#!/bin/bash
# roles/autostart 가 이어서 켜진 VM 만 새로 켜는지 가짜 UTM 으로 시험한다. 진짜 VM 은 쓰지 않는다.
# UTM 앱이 떠 있는 Mac 에서 돌린다(안 떠 있으면 스크립트가 앱을 띄운다).
set -u

script="$(cd "$(dirname "$0")/.." && pwd)/roles/autostart/files/autostart.sh"
root=$(mktemp -d)
trap 'rm -rf "${root:?}"' EXIT
failed=0

# 가짜 UTM. start 는 저장된 상태(saved)가 있으면 이어서, 없으면 새로 켠다.
cat >"$root/utmctl" <<'FAKE'
#!/bin/bash
cd "$(dirname "$0")" || exit 1
case "$1" in
  status) cat state ;;
  start)
    echo started >state
    echo $(($(cat pid) + 1)) >pid
    echo 00:20 >age
    if [ -e saved ]; then rm saved; echo "3085.10 1.0" >uptime; else echo "12.00 1.0" >uptime; fi
    echo start >>calls ;;
  usb) echo usb >>calls ;;
esac
FAKE
cat >"$root/ps" <<'FAKE'
#!/bin/bash
cd "$(dirname "$0")" || exit 1
echo "  1 99-00:00:00 /sbin/launchd"
echo "  7 01:00 /x/QEMULauncher.app/y -name Other -uuid 1"
[ "$(cat state)" = started ] && echo "$(cat pid) $(cat age) /x/QEMULauncher.app/y -name Home -uuid 2"
FAKE
cat >"$root/uptime.sh" <<'FAKE'
#!/bin/bash
cd "$(dirname "$0")" || exit 1
echo ask >>calls
[ -e silent ] && exit 255
cat uptime
FAKE
cat >"$root/shutdown.sh" <<'FAKE'
#!/bin/bash
cd "$(dirname "$0")" || exit 1
echo shutdown >>calls
[ -e stuck ] || echo stopped >state
exit 255
FAKE
chmod +x "$root"/*

setup() { # 상태 나이 가동시간
  rm -rf "$root"/{saved,silent,stuck,calls,tmp}
  mkdir "$root/tmp"
  echo "$1" >"$root/state"
  echo "$2" >"$root/age"
  echo "$3" >"$root/uptime"
  echo 100 >"$root/pid"
}
run() {
  : >"$root/calls"
  TMPDIR="$root/tmp" AUTOSTART_NAME=test AUTOSTART_NETWORK_TIMEOUT=0 AUTOSTART_RETRY_DELAY=0 \
    AUTOSTART_ATTEMPTS=3 AUTOSTART_STOP_TIMEOUT=3 AUTOSTART_USB=1:2 AUTOSTART_UTMCTL="$root/utmctl" \
    AUTOSTART_PS="$root/ps" AUTOSTART_GUEST_UPTIME="$root/uptime.sh" \
    AUTOSTART_GUEST_SHUTDOWN="$root/shutdown.sh" /bin/bash "$script" utm_vm Home >"$root/log" 2>&1
}
expect() { # 설명 기대한 호출
  local got
  got=$(tr '\n' ' ' <"$root/calls")
  if [ "$got" = "$2" ]; then
    echo "ok   $1"
  else
    echo "FAIL $1: expected '$2', got '$got'"
    cat "$root/log"
    failed=1
  fi
}

setup stopped 0 0; touch "$root/saved"
run; expect "resumed after a reboot: boots afresh once" "start usb ask shutdown start usb "
run; expect "  next run: asks, changes nothing" "usb ask "
run; expect "  later runs: do not even ask" "usb "

setup stopped 0 0
run; expect "fresh boot: left alone" "start usb ask "

setup started 05:20 "3085.10 1.0"
run; expect "already running but resumed: boots afresh" "usb ask shutdown start usb "

setup started 1-02:03:04 "93000.0 1.0"
run; expect "running for a day: left alone" "usb ask "

setup started 05:20 "3085.10 1.0"; touch "$root/silent"
run; expect "guest does not answer: never shut down" "usb ask "
rm "$root/silent"
run; expect "  answers later: boots afresh" "usb ask shutdown start usb "

setup started 05:20 "3085.10 1.0"; touch "$root/stuck"
run; expect "guest ignores the shutdown: not forced" "usb ask shutdown "

[ "$failed" -eq 0 ] && echo "all passed"
exit "$failed"
