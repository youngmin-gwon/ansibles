#!/bin/bash
# Ansible 이 관리한다(roles/vaultwarden_update). 여기를 고치면 다음 실행 때 덮어쓴다.
#
# Vaultwarden 의 새 이미지가 나오면 사람 손 없이 올린다. 안 되면 스스로 되돌린다.
#
#   1. latest 를 받아 지금 도는 이미지와 비교한다. 나온 지 며칠 안 된 것은 기다린다.
#   2. 데이터의 복사본으로 새 버전을 네트워크 없이 띄워 본다. 실패하면 진짜는 건드리지 않는다.
#   3. 암호화 백업을 새로 뜨고, 컨테이너를 멈추고, DB 를 이 기계 안에 복사해 둔다.
#      새 버전은 DB 를 바꾸므로 이미지만 되돌려서는 옛 버전이 뜨지 않는다. 암호화 백업은
#      푸는 키가 여기 없어 되돌리는 데 쓸 수 없다.
#   4. 새 컨테이너로 바꾸고 응답과 데이터를 본다. 이상하면 옛 컨테이너와 DB 로 되돌린다.
#   5. 옛 컨테이너·복사본·이미지를 지우고 알린다.
#
# latest 태그는 언제나 "지금 써도 되는 이미지"를 가리키게 둔다. 플레이북(roles/vaultwarden)이
# 그 태그로 컨테이너를 맞추므로, 확인하지 않은 이미지를 가리키면 플레이북이 올려 버린다.
#
# 도는 DB 를 호스트의 sqlite3 로 열지 않는다(이유는 vaultwarden-backup.sh 머리말). 컨테이너
# 안에서 뜬 스냅샷이나 멈춘 뒤의 복사본만 본다.
#
# macOS 기본 /bin/bash(3.2)와 /usr/bin 도구, docker 만 쓴다.
set -u

data_dir=${VW_UPDATE_DATA:?VW_UPDATE_DATA is required}
state_dir=${VW_UPDATE_STATE:?VW_UPDATE_STATE is required}
port=${VW_UPDATE_PORT:?VW_UPDATE_PORT is required}
backup_label=${VW_UPDATE_BACKUP_LABEL?VW_UPDATE_BACKUP_LABEL is required}
backup_dir=${VW_UPDATE_BACKUP_DIR?VW_UPDATE_BACKUP_DIR is required}
repository=${VW_UPDATE_REPOSITORY:-vaultwarden/server}
container=${VW_UPDATE_CONTAINER:-vaultwarden}
docker=${VW_UPDATE_DOCKER:-/opt/homebrew/bin/docker}
min_age_days=${VW_UPDATE_MIN_AGE_DAYS:-2}
# 새 컨테이너가 대답할 때까지 기다리는 시간(초). DB 를 바꾸는 시간이 들어간다.
start_timeout=${VW_UPDATE_START_TIMEOUT:-120}

image="$repository:latest"
previous="$container-previous"
trial="$container-trial"
work="$state_dir/work"
rollback="$state_dir/rollback"
# 새 버전이 데이터를 잃지 않았는지 보는 수. 표가 없어져도 실패로 본다.
counts='select (select count(*) from users), (select count(*) from ciphers), (select count(*) from folders),
  (select count(*) from attachments), (select count(*) from sends)'

log() {
  printf '%s [vaultwarden-update] %s\n' "$(/bin/date '+%Y-%m-%d %H:%M:%S')" "$*"
}

notify() {
  [ -n "${NOTIFY_COMMAND:-}" ] && [ -x "$NOTIFY_COMMAND" ] && "$NOTIFY_COMMAND" "$@"
  return 0
}

die() {
  log "failed: $*"
  notify "Vaultwarden 업데이트 실패" "$*"
  exit 1
}

lock=''
# trap 으로만 불린다.
# shellcheck disable=SC2317,SC2329
cleanup() {
  "$docker" rm -f "$trial" >/dev/null 2>&1
  /bin/rm -rf "$work"
  [ -n "$lock" ] && /bin/rm -rf "$lock"
}

image_id() { "$docker" image inspect -f '{{.Id}}' "$1" 2>/dev/null; }
image_version() { "$docker" image inspect -f '{{index .Config.Labels "org.opencontainers.image.version"}}' "$1" 2>/dev/null; }

# 이미지가 만들어진 때(초).
image_created() {
  local created
  created=$("$docker" image inspect -f '{{.Created}}' "$1") || return 1
  created=${created%%.*}
  /bin/date -j -u -f '%Y-%m-%dT%H:%M:%S' "${created%Z}" '+%s'
}

exists() { "$docker" container inspect "$1" >/dev/null 2>&1; }

alive() { /usr/bin/curl -fsS -m 5 -o /dev/null "http://127.0.0.1:$port/alive" 2>/dev/null; }

wait_alive() {
  local waited=0
  until alive; do
    [ "$waited" -ge "$start_timeout" ] && return 1
    /bin/sleep 2
    waited=$((waited + 2))
  done
}

start_again() { "$docker" start "$container" >/dev/null && wait_alive; }

# 도는 컨테이너 안에서 스냅샷을 떠 $1 로 옮긴다.
snapshot_to() {
  local output name
  output=$("$docker" exec "$container" /vaultwarden backup 2>&1) || return 1
  name=$(printf '%s\n' "$output" | /usr/bin/grep -Eo 'db_[0-9]{8}_[0-9]{6}\.sqlite3' | /usr/bin/head -n 1)
  [ -n "$name" ] && /bin/mv "$data_dir/$name" "$1"
}

# 온전하면 수를, 아니면 아무것도 내지 않고 실패한다. 도는 DB 에는 쓰지 않는다.
inspect_db() {
  [ "$(/usr/bin/sqlite3 "$1" 'PRAGMA integrity_check;' 2>&1)" = ok ] || return 1
  /usr/bin/sqlite3 "$1" "$counts" 2>/dev/null
}

copy_settings() {
  local item
  for item in config.json rsa_key.pem rsa_key.pub.pem rsa_key.der rsa_key.pub.der; do
    if [ -e "$1/$item" ]; then
      /bin/cp -p "$1/$item" "$2/" || return 1
    fi
  done
}

# 쓰지 않는 이 저장소의 이미지를 지운다. 지금 도는 것은 남긴다. $1 은 방금까지 쓰던 이미지(선택).
# 강제로(-f) 지우지 않는다. ID 로 강제하면 다른 저장소가 붙인 태그까지 함께 지워진다.
remove_old_images() {
  local current id name
  current=$("$docker" inspect -f '{{.Image}}' "$container") || return 0
  {
    "$docker" images --no-trunc --format '{{.ID}} {{.Repository}}:{{.Tag}}' "$repository"
    [ -n "${1:-}" ] && printf '%s %s\n' "$1" '<none>'
  } | while read -r id name; do
    [ "$id" = "$current" ] && continue
    case "$name" in *'<none>'*) name=$id ;; esac
    if "$docker" rmi "$name" >/dev/null 2>&1; then
      log "removed old image $name"
    fi
  done
}

# 옛 컨테이너와 DB 로 되돌린다. 실패하면 되돌리는 데 쓸 것을 남겨 둔다.
roll_back() {
  local old
  old=$("$docker" inspect -f '{{.Image}}' "$previous") || return 1
  [ -s "$rollback/db.sqlite3" ] || return 1
  if exists "$container"; then
    "$docker" rm -f "$container" >/dev/null || return 1
  fi
  /bin/rm -f "$data_dir/db.sqlite3" "$data_dir/db.sqlite3-wal" "$data_dir/db.sqlite3-shm" || return 1
  /bin/cp -p "$rollback/db.sqlite3" "$data_dir/" && copy_settings "$rollback" "$data_dir" || return 1
  "$docker" tag "$old" "$image" &&
    "$docker" rename "$previous" "$container" &&
    "$docker" start "$container" >/dev/null &&
    wait_alive || return 1
  /bin/rm -rf "$rollback"
}

/bin/mkdir -p "$state_dir" || die "$state_dir 를 만들 수 없습니다."
# 손으로 돌린 것과 겹치지 않게 한다. 죽은 실행이 남긴 잠금은 버린다.
if ! /bin/mkdir "$state_dir/lock" 2>/dev/null; then
  if kill -0 "$(/bin/cat "$state_dir/lock/pid" 2>/dev/null)" 2>/dev/null; then
    log "another run is active"
    exit 0
  fi
fi
lock="$state_dir/lock"
printf '%s' "$$" >"$lock/pid"
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

"$docker" version >/dev/null 2>&1 || die "Docker 가 대답하지 않습니다."

# 지난 실행이 바꾸던 중에 죽었다(정전 등). 새 컨테이너가 잘 돌고 있으면 그 뒤에 쓴 것이 있을 수
# 있으니 그대로 두고 마무리한다. 아니면 되돌린다.
if exists "$previous"; then
  if exists "$container" && wait_alive; then
    log "finishing the interrupted update"
    "$docker" rm "$previous" >/dev/null && /bin/rm -rf "$rollback"
  elif ! exists "$container" && [ ! -s "$rollback/db.sqlite3" ]; then
    die "중단된 업데이트를 되돌릴 사본이 없습니다. 컨테이너 $previous 를 확인하세요."
  else
    log "rolling back the interrupted update"
    roll_back || die "중단된 업데이트를 되돌리지 못했습니다. 금고가 멈춰 있을 수 있습니다. 사본: $rollback"
    notify "Vaultwarden 되돌림" "업데이트가 도중에 끊겨 이전 버전으로 되돌렸습니다."
  fi
elif [ -d "$rollback" ] && exists "$container" && ! alive; then
  # 멈추기만 하고 바꾸기 전에 죽었다. 데이터는 그대로다.
  log "starting $container, which an interrupted update had stopped"
  start_again || die "중단된 업데이트 뒤 금고가 다시 켜지지 않습니다. 컨테이너 $container 를 확인하세요."
fi
/bin/rm -rf "$rollback"

current_id=$("$docker" inspect -f '{{.Image}}' "$container" 2>/dev/null) || die "컨테이너 $container 가 없습니다."
if ! alive; then
  # 백업을 복원하려고 사람이 멈춰 두었을 수 있다. 고장이면 외부 heartbeat 가 알린다.
  log "$container does not answer; not updating"
  exit 1
fi

# 받자마자 latest 를 지금 쓰는 이미지로 되돌려 둔다(머리말). 인터넷이 하루 이틀 안 되는 것은
# 알리지 않고, 사흘째부터 하루에 한 번 알린다.
if ! output=$("$docker" pull -q "$image" 2>&1); then
  failures=$(($(/bin/cat "$state_dir/pull-failures" 2>/dev/null || printf 0) + 1))
  printf '%s' "$failures" >"$state_dir/pull-failures"
  [ "$failures" -ge 3 ] && die "새 이미지를 $failures 번째 받지 못했습니다: $output"
  log "could not pull $image: $output"
  exit 1
fi
/bin/rm -f "$state_dir/pull-failures"
new_id=$(image_id "$image")
"$docker" tag "$current_id" "$image" || die "latest 태그를 되돌리지 못했습니다."
[ -n "$new_id" ] || die "받은 이미지를 읽지 못했습니다."

if [ "$new_id" = "$current_id" ]; then
  log "up to date ($(image_version "$current_id"))"
  remove_old_images
  exit 0
fi

old_version=$(image_version "$current_id")
new_version=$(image_version "$new_id")
if [ "$(/bin/cat "$state_dir/rejected-image" 2>/dev/null)" = "$new_id" ]; then
  log "$new_version was rolled back before; waiting for a newer image"
  exit 0
fi
if ! new_created=$(image_created "$new_id") || ! old_created=$(image_created "$current_id"); then
  die "이미지가 만들어진 때를 읽지 못했습니다."
fi
# 제작자가 latest 를 옛 버전으로 물린 경우다. 이미 바뀐 DB 로는 옛 버전이 뜨지 않는다.
if [ "$new_created" -le "$old_created" ]; then
  log "latest ($new_version) is older than the running image ($old_version); not updating"
  exit 0
fi
if [ $(($(/bin/date '+%s') - new_created)) -lt $((min_age_days * 86400)) ]; then
  log "$new_version is less than $min_age_days days old; waiting"
  exit 0
fi

# 2. 복사본으로 띄워 본다. 평문 데이터라 0700 폴더에만 둔다. colima 가 보는 곳은 홈 폴더 아래다.
log "trying $new_version on a copy (running $old_version)"
umask 077
"$docker" rm -f "$trial" >/dev/null 2>&1
/bin/rm -rf "$work"
/bin/mkdir -p "$work/data" || die "$work 를 만들 수 없습니다."
snapshot_to "$work/data/db.sqlite3" || die "연습에 쓸 스냅샷을 뜨지 못했습니다."
copy_settings "$data_dir" "$work/data" || die "연습에 쓸 설정을 복사하지 못했습니다."
before=$(inspect_db "$work/data/db.sqlite3") || die "지금 금고의 스냅샷이 무결성 검사를 통과하지 못했습니다."

# 플레이북이 준 환경 변수만 옮긴다. 옛 이미지에 들어 있던 기본값은 새 이미지의 것을 쓴다.
# ADMIN_TOKEN 이 있을 수 있어 명령줄이 아니라 파일로 넘긴다.
env_format='{{range .Config.Env}}{{println .}}{{end}}'
if ! "$docker" image inspect -f "$env_format" "$current_id" >"$work/image-env" ||
  ! "$docker" inspect -f "$env_format" "$container" >"$work/container-env"; then
  die "컨테이너의 환경 변수를 읽지 못했습니다."
fi
/usr/bin/grep -vxF -f <(/usr/bin/grep . "$work/image-env") "$work/container-env" | /usr/bin/grep . >"$work/env"

trial_ok() {
  local waited=0 after
  "$docker" run -d --name "$trial" --network none --env-file "$work/env" \
    -v "$work/data:/data" "$new_id" >/dev/null || return 1
  until "$docker" exec "$trial" /healthcheck.sh >/dev/null 2>&1; do
    [ "$waited" -ge "$start_timeout" ] && return 1
    [ "$("$docker" inspect -f '{{.State.Running}}' "$trial")" = true ] || return 1
    /bin/sleep 2
    waited=$((waited + 2))
  done
  "$docker" stop "$trial" >/dev/null || return 1
  after=$(inspect_db "$work/data/db.sqlite3") || return 1
  [ "$after" = "$before" ]
}
if ! trial_ok; then
  "$docker" logs --tail 20 "$trial" 2>&1
  # 일시적인 실패일 수 있어 내일 다시 해 본다. 알림은 이미지마다 한 번만.
  if [ "$(/bin/cat "$state_dir/trial-failed" 2>/dev/null)" != "$new_id" ]; then
    printf '%s' "$new_id" >"$state_dir/trial-failed"
    die "$new_version 이 복사본에서 제대로 뜨지 않아 올리지 않았습니다. 금고는 $old_version 그대로입니다."
  fi
  log "the trial of $new_version failed again; still running $old_version"
  exit 1
fi
"$docker" rm -f "$trial" >/dev/null

# 3. 기계 밖 백업. 끝날 때까지 기다린다(실패는 백업 스크립트도 알린다).
if [ -n "$backup_label" ]; then
  : >"$work/marker"
  /bin/launchctl kickstart "gui/$(/usr/bin/id -u)/$backup_label" || die "백업을 시작하지 못해 올리지 않았습니다."
  waited=0
  until [ -n "$(/usr/bin/find "$backup_dir" -maxdepth 1 -name 'vaultwarden-*.age' -newer "$work/marker" -print 2>/dev/null)" ]; do
    [ "$waited" -ge 420 ] && die "새 백업이 생기지 않아 올리지 않았습니다."
    /bin/sleep 3
    waited=$((waited + 3))
  done
fi

# 4. 여기부터는 중간에 멈추지 않는다.
trap '' HUP INT TERM
log "replacing $old_version with $new_version"
/bin/rm -rf "$rollback"
/bin/mkdir -p "$rollback" || die "$rollback 를 만들 수 없습니다."

prepare_swap() {
  "$docker" stop -t 30 "$container" >/dev/null || return 1
  # 멈춘 뒤에도 -wal 이 남아 있을 수 있다. 함께 복사한 뒤 복사본에서 합친다.
  /bin/cp -p "$data_dir"/db.sqlite3* "$rollback/" && copy_settings "$data_dir" "$rollback" || return 1
  /usr/bin/sqlite3 "$rollback/db.sqlite3" 'PRAGMA wal_checkpoint(TRUNCATE);' >/dev/null || return 1
  before=$(inspect_db "$rollback/db.sqlite3") || return 1
  /bin/rm -f "$rollback/db.sqlite3-wal" "$rollback/db.sqlite3-shm"
}
if ! prepare_swap; then
  start_again ||
    die "올릴 준비를 하다 실패했고 금고가 다시 켜지지 않습니다. 컨테이너 $container 를 확인하세요."
  die "올릴 준비를 하다 실패했습니다. 금고는 $old_version 그대로입니다."
fi

# 포트·볼륨·재시작 정책은 roles/vaultwarden 과 글자까지 같아야 한다. ":rw" 하나만 달라도 다음
# 플레이북 실행이 컨테이너를 다시 만든다.
swap_ok() {
  local after
  "$docker" rename "$container" "$previous" &&
    "$docker" tag "$new_id" "$image" &&
    "$docker" run -d --name "$container" --restart unless-stopped --env-file "$work/env" \
      -p "127.0.0.1:$port:8080" -v "$data_dir:/data:rw" "$image" >/dev/null &&
    wait_alive || return 1
  # 뜨자마자 죽어 다시 켜지기를 되풀이하는 것을 거른다.
  /bin/sleep 5
  alive && [ "$("$docker" inspect -f '{{.RestartCount}}' "$container")" = 0 ] || return 1
  snapshot_to "$work/after.sqlite3" || return 1
  after=$(inspect_db "$work/after.sqlite3") || return 1
  # 바꾸는 사이 앱이 항목을 고쳤을 수 있어 수가 늘어난 것은 괜찮다. 사용자·항목이 줄면 실패다.
  [ "${after%%|*}" -ge "${before%%|*}" ] || return 1
  local after_rest=${after#*|} before_rest=${before#*|}
  [ "${after_rest%%|*}" -ge "${before_rest%%|*}" ]
}
if ! swap_ok; then
  log "$new_version failed after the swap; rolling back"
  "$docker" logs --tail 20 "$container" 2>&1
  printf '%s' "$new_id" >"$state_dir/rejected-image"
  # 이름을 바꾸기도 전에 실패했으면 옛 컨테이너가 제자리에 있다.
  if exists "$previous"; then
    roll_back || die "$new_version 이 실패했고 되돌리지도 못했습니다. 금고가 멈춰 있을 수 있습니다. 사본: $rollback"
  else
    start_again || die "금고가 다시 켜지지 않습니다. 컨테이너 $container 를 확인하세요."
  fi
  die "$new_version 에 문제가 있어 $old_version 으로 되돌렸습니다. 금고는 정상입니다. 다음 버전이 나오면 다시 해 봅니다."
fi

# 5. 정리
"$docker" rm "$previous" >/dev/null && /bin/rm -rf "$rollback"
/bin/rm -f "$state_dir/rejected-image" "$state_dir/trial-failed"
remove_old_images "$current_id"
log "updated $old_version to $new_version"
notify "Vaultwarden 업데이트" "$old_version 에서 $new_version 으로 올렸습니다. 금고는 정상입니다."
exit 0
