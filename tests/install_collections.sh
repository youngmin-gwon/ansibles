#!/usr/bin/env bash
# CI 용. Galaxy 가 503 을 내는 동안에는 같은 버전을 GitHub 릴리스 태그에서 받는다. git 이 필요해
# git 이 없는 새 Mac 에서 도는 bootstrap 은 쓰지 않는다. 인자는 ansible-galaxy 에 그대로 넘긴다.
set -euo pipefail

if uv run ansible-galaxy collection install -r requirements.yml "$@"; then
  exit 0
fi
echo 'Galaxy failed; installing the same versions from GitHub.' >&2

sources=()
while read -r name version; do
  # 저장소 이름에는 컬렉션 이름의 _v1 이 없다.
  sources+=("git+https://github.com/ansible-collections/${name%_v1}.git,${version}")
done < <(awk '$2 == "name:" { name = $3 } $1 == "version:" { gsub(/"/, "", $2); print name, $2 }' requirements.yml)

uv run ansible-galaxy collection install "${sources[@]}" "$@"
