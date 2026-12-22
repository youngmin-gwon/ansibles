#!/bin/bash
# Ansible 이 관리한다(roles/homeassistant_backup). 여기를 고치면 다음 실행 때 덮어쓴다.
#
# Home Assistant 가 /backup 에 만든 백업(.tar) 중 아직 없는 것만 SSH 로 받아 온다.
# launchd 가 로그인 때 한 번, 그리고 매일 정해진 시각에 부른다.
#
# rsync·scp 를 쓰지 않는 이유: macOS 의 /usr/bin/rsync 는 openrsync 라 HA 쪽 rsync 와 옵션
# 호환이 확실하지 않고, scp 는 SFTP 를 쓰는데 HA SSH 앱은 root 가 아니면 SFTP 를 켤 수 없다.
# 그래서 ssh 로 목록을 읽고 cat 으로 받은 뒤 크기를 맞춰 본다.
#
# 받는 중인 파일은 .partial 로 두었다가 크기가 맞을 때만 이름을 바꾼다. HA 가 아직 쓰고
# 있을 수 있는 최근 5분 안의 파일은 다음 번으로 미룬다.
#
# macOS 기본 /bin/bash(3.2)와 /usr/bin 도구만 쓴다.
set -u

host=${HA_BACKUP_HOST:?HA_BACKUP_HOST is required}
user=${HA_BACKUP_USER:-hassio}
port=${HA_BACKUP_PORT:-22}
key=${HA_BACKUP_KEY:?HA_BACKUP_KEY is required}
remote_dir=${HA_BACKUP_REMOTE_DIR:-/backup}
dest_dir=${HA_BACKUP_DEST:?HA_BACKUP_DEST is required}
retention=${HA_BACKUP_RETENTION:-14}
attempts=${HA_BACKUP_ATTEMPTS:-10}
retry_delay=${HA_BACKUP_RETRY_DELAY:-60}

log() {
  printf '%s [homeassistant-backup] %s\n' "$(/bin/date '+%Y-%m-%d %H:%M:%S')" "$*"
}

die() {
  log "failed: $*"
  exit 1
}

remote() {
  /usr/bin/ssh -i "$key" -p "$port" \
    -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=15 \
    -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30 \
    "$user@$host" "$@"
}

/bin/mkdir -p "$dest_dir" || die "cannot create $dest_dir"

# 지난번에 끊긴 받기 조각은 버린다.
/usr/bin/find "$dest_dir" -maxdepth 1 -name '*.partial' -type f -delete

# 이름<TAB>크기 목록. 이름은 HA 가 정한 것이라 공백이 없다(slug 또는 automatic_backup_…).
listing=''
try=1
while :; do
  if listing=$(remote "find '$remote_dir' -maxdepth 1 -type f -name '*.tar' -mmin +5 -exec stat -c '%n	%s' {} +" 2>&1); then
    break
  fi
  if [ "$try" -ge "$attempts" ]; then
    die "cannot reach $user@$host after $attempts attempts: $listing"
  fi
  log "Home Assistant not reachable yet (attempt $try/$attempts), retrying in ${retry_delay}s"
  try=$((try + 1))
  /bin/sleep "$retry_delay"
done

fetched=0
failed=0
while IFS='	' read -r path size; do
  [ -n "$path" ] || continue
  name=${path##*/}
  target="$dest_dir/$name"
  if [ -f "$target" ]; then
    continue
  fi
  log "fetching $name ($size bytes)"
  if ! remote "cat '$path'" >"$target.partial"; then
    log "could not read $name"
    /bin/rm -f "$target.partial"
    failed=$((failed + 1))
    continue
  fi
  got=$(/usr/bin/stat -f '%z' "$target.partial")
  if [ "$got" != "$size" ]; then
    log "size mismatch for $name: got $got, expected $size"
    /bin/rm -f "$target.partial"
    failed=$((failed + 1))
    continue
  fi
  /bin/mv "$target.partial" "$target"
  fetched=$((fetched + 1))
done <<LIST
$listing
LIST

# 오래된 것부터 지워 최근 retention 개만 남긴다. 이름이 아니라 HA 가 만든 순서를 따르려고
# 받은 시각(mtime)으로 정렬한다.
# 경로(iCloud 의 "Mobile Documents")에는 공백이 있으므로 그 안으로 들어가 이름만 다룬다.
removed=0
count=0
cd "$dest_dir" || die "cannot enter $dest_dir"
# shellcheck disable=SC2012 # 파일 이름에는 공백이 없다(위 설명).
for f in $(/bin/ls -t -- *.tar 2>/dev/null); do
  count=$((count + 1))
  if [ "$count" -gt "$retention" ]; then
    /bin/rm -f -- "$f" && removed=$((removed + 1))
  fi
done

log "done: fetched $fetched, removed $removed, kept $((count - removed)), failed $failed"
[ "$failed" -eq 0 ] || exit 1
