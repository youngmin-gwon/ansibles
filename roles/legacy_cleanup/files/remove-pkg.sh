#!/bin/bash
# Ansible 이 관리한다(roles/legacy_cleanup). root 로 돈다.
#
#   remove-pkg.sh <패키지 ID>
#
# .pkg 로 깔린 것(pkgutil 영수증)의 파일을 지우고 영수증을 잊는다. Homebrew 가 cask 를
# 지울 때 하는 일과 같다. 그 일을 brew 에 맡기지 않는 이유는 brew 가 안에서 sudo 를 다시
# 부르는데, ansible 이 받은 sudo 암호(-K)는 그 sudo 에 전해지지 않아서다.
#
# 영수증이 없으면 아무것도 하지 않는다. 그래서 몇 번을 불러도 안전하다.
set -u

pkg=${1:?package id required}

info=$(/usr/sbin/pkgutil --pkg-info "$pkg" 2>/dev/null) || {
  echo "no receipt for $pkg"
  exit 0
}
volume=$(printf '%s\n' "$info" | /usr/bin/sed -n 's/^volume: //p')
location=$(printf '%s\n' "$info" | /usr/bin/sed -n 's/^location: //p')
prefix="${volume%/}/${location#/}"
prefix=${prefix%/}

# 파일부터 지운다.
/usr/sbin/pkgutil --only-files --files "$pkg" | while IFS= read -r path; do
  /bin/rm -f -- "$prefix/$path"
done

# 비어 있게 된 디렉터리만, 깊은 것부터 지운다(rmdir 은 빈 디렉터리만 지운다).
# 영수증에는 /Library/LaunchAgents·/private/etc/paths.d 같은 공용 디렉터리도 들어 있다.
# 비어 있을 리 없지만 혹시라도 건드리지 않게, 맨 위 디렉터리와 공용 디렉터리 바로 아래의
# 것은 건너뛴다. /opt/X11 처럼 그 패키지만의 디렉터리는 지운다.
/usr/sbin/pkgutil --only-dirs --files "$pkg" | /usr/bin/sort -r | while IFS= read -r path; do
  case "$path" in
    */*) ;;
    *) continue ;;
  esac
  case "${path%/*}" in
    Library | private | private/etc | private/var | usr | usr/local | System) continue ;;
  esac
  [ "$path" = Applications/Utilities ] && continue
  /bin/rmdir -- "$prefix/$path" 2>/dev/null
done

/usr/sbin/pkgutil --forget "$pkg"
echo "removed $pkg"
