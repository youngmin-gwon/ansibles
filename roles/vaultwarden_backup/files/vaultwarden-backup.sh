#!/bin/bash
# Ansible 이 관리한다(roles/vaultwarden_backup). 여기를 고치면 다음 실행 때 덮어쓴다.
#
# Vaultwarden 데이터를 날짜별 tar.gz 하나로 묶고 age 로 암호화해 백업 디렉터리에 둔다.
# launchd 가 로그인 때 한 번, 그리고 매일 정해진 시각에 부른다.
#
# 암호화는 공개키(VW_BACKUP_AGE_RECIPIENT)로만 한다. 이 기계에는 푸는 키가 없다. 그래서
# 무결성 검사는 암호화하기 직전의 묶음으로 하고, 평문 묶음은 임시 디렉터리에만 둔다.
#
# 묶는 것
#   db.sqlite3   컨테이너 안의 `/vaultwarden backup`(VACUUM INTO)으로 뜬 스냅샷.
#                살아 있는 db.sqlite3 를 그대로 복사하지 않는다. WAL 모드라 -wal 에만 있는
#                최근 쓰기가 빠지거나 반쯤 쓴 페이지가 들어갈 수 있다. 호스트의 sqlite3 로
#                .backup 하는 것도 안 된다 — 파일이 colima VM 에 virtiofs 로 걸려 있어
#                컨테이너 쪽 잠금·공유 메모리(-shm)가 호스트에 보이지 않는다.
#   attachments, sends, config.json, rsa_key*   있으면.
# icon_cache·tmp 는 다시 만들어지는 것이라 뺀다.
#
# 복원: 개인키로 풀고(age -d -i 키파일), 컨테이너를 멈추고, 데이터 디렉터리에 압축을
# 풀고(db.sqlite3-wal·-shm 은 지운다), 다시 켠다. 순서는 docs/homelab.md "Vaultwarden 복원".
#
# age 말고는 macOS 기본 /bin/bash(3.2)와 /usr/bin 도구만 쓴다.
set -u

source_dir=${VW_BACKUP_SOURCE:?VW_BACKUP_SOURCE is required}
dest_dir=${VW_BACKUP_DEST:?VW_BACKUP_DEST is required}
recipient=${VW_BACKUP_AGE_RECIPIENT:-}
age=${VW_BACKUP_AGE:-/opt/homebrew/bin/age}
retention=${VW_BACKUP_RETENTION:-30}
container=${VW_BACKUP_CONTAINER:-vaultwarden}
docker=${VW_BACKUP_DOCKER:-/opt/homebrew/bin/docker}
attempts=${VW_BACKUP_ATTEMPTS:-10}
retry_delay=${VW_BACKUP_RETRY_DELAY:-30}

log() {
  printf '%s [vaultwarden-backup] %s\n' "$(/bin/date '+%Y-%m-%d %H:%M:%S')" "$*"
}

# 실패는 로그에만 두면 아무도 모른다. NOTIFY_COMMAND(roles/notify)가 있으면 휴대폰으로도 알린다.
notify() {
  [ -n "${NOTIFY_COMMAND:-}" ] && [ -x "$NOTIFY_COMMAND" ] && "$NOTIFY_COMMAND" "$@"
  return 0
}

die() {
  log "failed: $*"
  notify "Vaultwarden 백업 실패" "$*"
  exit 1
}

work=''
snapshot=''
lock=''
# trap 으로만 불린다.
# shellcheck disable=SC2317,SC2329
cleanup() {
  [ -n "$snapshot" ] && /bin/rm -f "$snapshot"
  [ -n "$work" ] && /bin/rm -rf "$work"
  [ -n "$lock" ] && /bin/rmdir "$lock" 2>/dev/null
}
trap cleanup EXIT

# 암호화할 수 없으면 평문으로 물러서지 않고 실패로 남긴다.
[ -n "$recipient" ] || die "VW_BACKUP_AGE_RECIPIENT is not set"
[ -x "$age" ] || die "age is not installed at $age"

# 손으로 돌린 것과 launchd 가 돌린 것이 겹치지 않게 한다(mkdir 은 원자적이다). 겹치면
# 같은 초에 같은 이름(stamp)을 쓰거나, 아래에서 서로의 .partial 을 지울 수 있다.
# 강제로 죽어 남은 잠금(6시간 넘은 것)은 버린다.
/bin/mkdir -p "$dest_dir" || die "could not create $dest_dir"
/usr/bin/find "$dest_dir/.vaultwarden-backup.lock" -maxdepth 0 -type d -mmin +360 -exec /bin/rmdir {} \; 2>/dev/null
/bin/mkdir "$dest_dir/.vaultwarden-backup.lock" 2>/dev/null ||
  die "another run holds $dest_dir/.vaultwarden-backup.lock (remove it if no run is active)"
lock="$dest_dir/.vaultwarden-backup.lock"

# 로그인 직후에는 colima 가 아직 VM 을 띄우는 중일 수 있다. 컨테이너가 대답할 때까지
# 기다린다. 끝내 안 되면 실패로 남긴다 — 컨테이너가 없다고 살아 있는 파일을 복사하는
# 쪽으로 물러서지 않는다.
output=''
for ((attempt = 1; attempt <= attempts; attempt++)); do
  if output=$("$docker" exec "$container" /vaultwarden backup 2>&1); then
    break
  fi
  log "snapshot attempt $attempt/$attempts failed: $output"
  output=''
  [ "$attempt" -lt "$attempts" ] && /bin/sleep "$retry_delay"
done
[ -n "$output" ] || die "could not take a snapshot inside the $container container"

# "Backup to 'data/db_20250101_040000.sqlite3' was successful" 에서 파일 이름만 꺼낸다.
# 컨테이너의 /data 가 호스트의 source_dir 이므로 같은 이름으로 여기 보인다.
name=$(printf '%s\n' "$output" | /usr/bin/grep -Eo 'db_[0-9]{8}_[0-9]{6}\.sqlite3' | /usr/bin/head -n 1)
[ -n "$name" ] || die "unexpected output from vaultwarden backup: $output"
snapshot="$source_dir/$name"
[ -f "$snapshot" ] || die "snapshot $snapshot is not visible on the host"

check=$(/usr/bin/sqlite3 "$snapshot" 'PRAGMA quick_check;' 2>&1)
[ "$check" = ok ] || die "snapshot $name failed quick_check: $check"

# mktemp -d 는 0700 으로 만든다. 평문은 여기에만 있고 끝나면(실패해도) cleanup 이 지운다.
work=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/vaultwarden-backup.XXXXXX") || die "mktemp failed"
staging="$work/data"
verify="$work/verify"
plain="$work/vaultwarden.tar.gz"
/bin/mkdir "$staging" "$verify" || die "could not create the work directories"
/bin/mv "$snapshot" "$staging/db.sqlite3" || die "could not move the snapshot"
snapshot=''

for item in attachments sends config.json rsa_key.pem rsa_key.pub.pem rsa_key.der rsa_key.pub.der; do
  if [ -e "$source_dir/$item" ]; then
    /bin/cp -R "$source_dir/$item" "$staging/" || die "could not copy $item"
  fi
done

stamp=$(/bin/date '+%Y%m%d-%H%M%S')
archive="$dest_dir/vaultwarden-$stamp.tar.gz.age"
/usr/bin/tar -czf "$plain" -C "$staging" . || die "tar failed"

# 복원할 수 있는지 본다. 묶음에서 db.sqlite3 를 다시 꺼내 무결성 검사를 한다. 통과하지
# 못하면 이 묶음은 백업으로 치지 않는다. 오래된 백업을 지우는 아래 단계에도 가지
# 않으므로, 마지막으로 성공한 백업들이 그대로 남는다.
/usr/bin/tar -xzf "$plain" -C "$verify" ./db.sqlite3 || die "the archive cannot be read back"
check=$(/usr/bin/sqlite3 "$verify/db.sqlite3" 'PRAGMA integrity_check;' 2>&1)
[ "$check" = ok ] || die "the archive failed integrity_check: $check"

# 다른 이름으로 다 쓴 뒤 옮긴다. 쓰다 끊긴 파일이 백업처럼 보이거나 iCloud 가 반쪽짜리를
# 올리지 않게.
"$age" --encrypt --recipient "$recipient" --output "$archive.partial" "$plain" || die "age could not encrypt the archive"
[ -s "$archive.partial" ] || die "age wrote an empty file"
/bin/mv "$archive.partial" "$archive" || die "could not finalize $archive"
log "wrote $archive"

# 최신 N 개만 남긴다. 암호화하기 전의 옛 .tar.gz 는 세지도 지우지도 않는다. 파일 이름에 날짜가 들어 있어 이름순이 곧 시간순이다.
# (bash 3.2 에는 mapfile 이 없어 while read 로 센다.)
count=0
/bin/ls -1 "$dest_dir" | /usr/bin/grep -E '^vaultwarden-[0-9]{8}-[0-9]{6}\.tar\.gz\.age$' | /usr/bin/sort -r |
  while IFS= read -r old; do
    count=$((count + 1))
    if [ "$count" -gt "$retention" ]; then
      /bin/rm -f "$dest_dir/$old" && log "removed old backup $old"
    fi
  done
# 지난번에 끊긴 .partial 도 치운다.
/usr/bin/find "$dest_dir" -maxdepth 1 -name 'vaultwarden-*.partial' ! -name "vaultwarden-$stamp.tar.gz.age.partial" -delete
exit 0
