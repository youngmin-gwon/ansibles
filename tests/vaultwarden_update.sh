#!/bin/bash
# roles/vaultwarden_update 를 가짜 금고로 시험한다. 진짜 금고(컨테이너·데이터·이미지)는 쓰지 않는다.
# macOS 와 docker 가 있어야 해서 CI 에서는 돌지 않는다.
#
#   tests/vaultwarden_update.sh <옛 이미지> <새 이미지>
#   tests/vaultwarden_update.sh vaultwarden/server:1.37.1 vaultwarden/server:1.38.0
#
# 상황마다 따로 된 금고로 동시에 돈다. 셋째 인자로 상황 하나만 돌릴 수 있다.
set -u

old_image=${1:?old image}
new_image=${2:?new image}
if [ "$#" -eq 2 ]; then
  # 셋씩. 한꺼번에 다 띄우면 colima VM 이 느려져 시작 시간을 넘기고, 진짜 금고도 느려진다.
  if printf '%s\n' succeeds waits older trial_fails swap_fails killed_after_swap killed_before_swap |
    xargs -P 3 -n 1 /bin/bash "$0" "$old_image" "$new_image"; then
    echo "all passed"
    exit 0
  fi
  echo "failed"
  exit 1
fi
scenario=$3
script="$(cd "$(dirname "$0")/.." && pwd)/roles/vaultwarden_update/files/vaultwarden-update.sh"
name="vwtest$$"
repository="$name/server"
port=$((20000 + $$ % 20000))
root=$(mktemp -d "$HOME/.cache/$name.XXXXXX")
data="$root/data"
failed=0
# 실제 토큰처럼 $ 가 들어 있어야 그대로 옮겨지는지 볼 수 있다.
# shellcheck disable=SC2016
token='ADMIN_TOKEN=$argon2id$v=19$m=65540,t=3,p=4$c2FsdHNhbHRzYWx0c2FsdA$aGFzaGhhc2hoYXNoaGFzaGhhc2hoYXNoaGFzaGhhc2g'

# shellcheck disable=SC2317,SC2329
finish() {
  # 동시에 도는 다른 상황과 섞이지 않게 끝난 뒤 한꺼번에 찍는다.
  printf '%s\n%s\n' "$scenario" "$(cat "$root/result" 2>/dev/null)"
  docker rm -f "$name" "$name-previous" "$name-trial" >/dev/null 2>&1
  # ID 로 지우면 시험에 쓴 진짜 이미지의 태그까지 지워진다. 여기서 만든 태그만 지운다.
  docker rmi "$repository:latest" >/dev/null 2>&1
  docker rmi "$name-hang" "$name-broken" "$name-late" >/dev/null 2>&1
  rm -rf "${root:?}"
}
trap finish EXIT

# pull 만 가로채, 정해 둔 이미지를 latest 로 받은 것처럼 한다.
cat >"$root/docker" <<WRAPPER
#!/bin/bash
if [ "\$1" = pull ]; then
  [ -s "$root/offered" ] || { echo "network is down" >&2; exit 1; }
  exec "$(command -v docker)" tag "\$(cat "$root/offered")" "$repository:latest"
fi
exec "$(command -v docker)" "\$@"
WRAPPER
cat >"$root/notify" <<WRAPPER
#!/bin/bash
printf '%s: %s\n' "\$1" "\$2" >>"$root/notified"
WRAPPER
chmod +x "$root/docker" "$root/notify"

# broken: 뜨지 않는다. late: 네트워크가 없는 연습은 통과하고, 진짜로 바꾸면 DB 를 바꾼 뒤 죽는다.
# hang: 진짜로 바꾸면 DB 를 바꾼 뒤 대답하지 않는다(도중에 죽는 경우를 만들려고).
build() {
  printf 'FROM %s\nLABEL org.opencontainers.image.version=%s\nENTRYPOINT []\nCMD ["sh","-c","%s"]\n' "$new_image" "$1" "$2" |
    docker build -q -t "$name-$1" - >/dev/null 2>&1 || exit 1
}
online='[ -e /sys/class/net/eth0 ]'
build broken 'exit 1'
build late "if $online; then ROCKET_PORT=9 timeout 6 /vaultwarden; exit 1; else exec /vaultwarden; fi"
build hang "if $online; then ROCKET_PORT=9 exec /vaultwarden; else exec /vaultwarden; fi"

wait_for() {
  for _ in $(seq 1 60); do
    curl -fs -m 2 -o /dev/null "http://127.0.0.1:$port/alive" && return 0
    sleep 1
  done
  return 1
}

# 옛 버전의 금고를 새로 만들고 사용자 2명·항목 3개를 넣는다.
reset() {
  docker rm -f "$name" "$name-previous" "$name-trial" >/dev/null 2>&1
  rm -rf "${data:?}" "$root/state" "$root/notified"
  mkdir -p "$data"
  docker tag "$old_image" "$repository:latest"
  docker run -d --name "$name" --restart unless-stopped -e ROCKET_PORT=8080 -e SIGNUPS_ALLOWED=false \
    -e "$token" -p "127.0.0.1:$port:8080" -v "$data:/data:rw" "$repository:latest" >/dev/null
  wait_for || { echo "the fake vault did not start"; docker logs --tail 15 "$name"; exit 1; }
  docker stop "$name" >/dev/null
  python3 -I - "$data/db.sqlite3" <<'PY'
import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
def add(table, count):
    columns = [c for c in db.execute(f"pragma table_info({table})") if (c[3] and c[4] is None) or c[5]]
    for number in range(count):
        values = []
        for _, column, kind, *_ in columns:
            if "DATE" in kind.upper():
                values.append("2026-01-01 00:00:00")
            elif any(word in kind.upper() for word in ("INT", "BOOL")):
                values.append(number)
            else:
                values.append(f"{table}-{column}-{number}")
        db.execute(f"insert into {table} ({','.join(c[1] for c in columns)}) values ({','.join('?' * len(columns))})", values)
add("users", 2)
add("ciphers", 3)
db.commit()
db.close()
PY
  docker start "$name" >/dev/null
  wait_for || { echo "the fake vault did not restart"; exit 1; }
}

run() {
  VW_UPDATE_DATA="$data" VW_UPDATE_STATE="$root/state" VW_UPDATE_PORT="$port" VW_UPDATE_BACKUP_LABEL='' \
    VW_UPDATE_BACKUP_DIR='' VW_UPDATE_REPOSITORY="$repository" VW_UPDATE_CONTAINER="$name" \
    VW_UPDATE_DOCKER="$root/docker" VW_UPDATE_MIN_AGE_DAYS="${min_age:-0}" VW_UPDATE_START_TIMEOUT=30 \
    NOTIFY_COMMAND="$root/notify" /bin/bash "$script" >"$root/log" 2>&1
}

expect() {
  if [ "$2" = "$3" ]; then
    printf '  ok    %s\n' "$1"
  else
    printf '  FAIL  %s: expected [%s], got [%s]\n' "$1" "$3" "$2"
    sed 's/^/        | /' "$root/log"
    failed=1
  fi
}
running() { docker inspect -f '{{.Image}}' "$name"; }
id_of() { docker image inspect -f '{{.Id}}' "$1"; }
# 시험이 끝난 금고를 멈추고 센다: 사용자|항목
contents() {
  docker stop "$name" >/dev/null
  sqlite3 "$data/db.sqlite3" 'select (select count(*) from users),(select count(*) from ciphers)'
}
clean() {
  expect "answers" "$(curl -s -m 5 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/alive")" 200
  expect "latest is the running image" "$(id_of "$repository:latest")" "$(running)"
  expect "nothing left behind" "$(docker ps -a --format '{{.Names}}' | grep -c "^$name-")$(find "$root/state" -name work -o -name rollback -o -name lock | wc -l | tr -d ' ')" 00
  expect "data" "$(contents)" '2|3'
}
notified() { grep -c . "$root/notified" 2>/dev/null || true; }

scenarios() {
  case "$1" in
    succeeds) # update succeeds
      reset
      echo "$new_image" >"$root/offered"
      env_before=$(docker inspect -f '{{json .HostConfig.PortBindings}}{{json .HostConfig.Binds}}{{.HostConfig.RestartPolicy.Name}}' "$name")
      run
      expect "exit" $? 0
      expect "image" "$(running)" "$(id_of "$new_image")"
      expect "same ports, volumes and restart policy" "$(docker inspect -f '{{json .HostConfig.PortBindings}}{{json .HostConfig.Binds}}{{.HostConfig.RestartPolicy.Name}}' "$name")" "$env_before"
      expect "admin token kept" "$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$name" | grep -cxF "$token")" 1
      expect "old image gone from the repository" "$(docker images --no-trunc -q "$repository" | sort -u | wc -l | tr -d ' ')" 1
      expect "notified once" "$(notified)" 1
      run
      expect "second run exits" $? 0
      expect "second run does nothing" "$(notified)" 1
      clean
      ;;
    waits) # too new, then a network failure
      reset
      echo "$new_image" >"$root/offered"
      min_age=100000 run
      expect "exit" $? 0
      expect "image" "$(running)" "$(id_of "$old_image")"
      : >"$root/offered"
      run
      run
      expect "quiet for two days" "$(notified)" ''
      run
      expect "third day notifies" "$(notified)" 1
      clean
      ;;
    older) # latest goes back to an older image
      reset
      docker rm -f "$name" >/dev/null
      docker tag "$new_image" "$repository:latest"
      docker run -d --name "$name" -e ROCKET_PORT=8080 -p "127.0.0.1:$port:8080" -v "$data:/data" "$repository:latest" >/dev/null
      wait_for
      echo "$old_image" >"$root/offered"
      run
      expect "exit" $? 0
      expect "image" "$(running)" "$(id_of "$new_image")"
      clean
      ;;
    trial_fails) # the trial fails
      reset
      echo "$name-broken" >"$root/offered"
      started=$(docker inspect -f '{{.State.StartedAt}}' "$name")
      run
      expect "exit" $? 1
      run
      expect "notified once for two runs" "$(notified)" 1
      expect "the vault was never stopped" "$(docker inspect -f '{{.State.StartedAt}}' "$name")" "$started"
      expect "image" "$(running)" "$(id_of "$old_image")"
      clean
      ;;
    swap_fails) # fails after the swap, with the database already migrated
      reset
      echo "$name-late" >"$root/offered"
      run
      expect "exit" $? 1
      expect "image" "$(running)" "$(id_of "$old_image")"
      run
      expect "does not try the same image again" "$?$(notified)" 01
      clean
      ;;
    killed_after_swap) # killed in the middle of the swap
      reset
      echo "$name-hang" >"$root/offered"
      run &
      for _ in $(seq 1 120); do
        docker container inspect "$name-previous" >/dev/null 2>&1 && docker container inspect "$name" >/dev/null 2>&1 && break
        sleep 0.5
      done
      sleep 5
      kill -9 "$(cat "$root/state/lock/pid")"
      wait 2>/dev/null
      expect "the vault is down" "$(curl -s -m 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/alive")" 000
      echo "$old_image" >"$root/offered"
      run
      expect "exit" $? 0
      expect "image" "$(running)" "$(id_of "$old_image")"
      expect "notified" "$(notified)" 1
      clean
      ;;
    killed_before_swap) # killed after stopping the vault, before the swap
      reset
      echo "$old_image" >"$root/offered"
      mkdir -p "$root/state/rollback"
      docker stop "$name" >/dev/null
      run
      expect "exit" $? 0
      clean
      ;;
    *)
      echo "unknown scenario: $1"
      exit 64
      ;;
  esac
}

(
  scenarios "$scenario"
  exit "$failed"
) >"$root/result" 2>&1
