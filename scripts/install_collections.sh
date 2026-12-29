#!/usr/bin/env bash
# requirements.yml 의 컬렉션을 깐다. Galaxy 가 503 을 내는 동안에는 같은 버전을 GitHub 릴리스
# 압축 파일에서 받는다. git 이 없는 새 Mac 에서도 되어야 하므로 curl·tar 만 쓴다.
# bootstrap 과 CI 가 부른다. 인자는 ansible-galaxy 에 그대로 넘긴다.
set -euo pipefail

cd "$(dirname "$0")/.."
uv="${UV:-uv}"

if "$uv" run --quiet ansible-galaxy collection install -r requirements.yml "$@"; then
  exit 0
fi
echo 'Galaxy failed; installing the same versions from GitHub.' >&2

download="$(mktemp -d)"
trap 'rm -rf "$download"' EXIT

sources=()
while read -r name version; do
  # 저장소 이름에는 컬렉션 이름의 _v1 이 없다.
  repository="${name%_v1}"
  mkdir "$download/$repository"
  curl -fsSL "https://github.com/ansible-collections/$repository/archive/refs/tags/$version.tar.gz" \
    | tar -xz -C "$download/$repository" --strip-components=1
  sources+=("$download/$repository")
done < <(awk '$2 == "name:" { name = $3 } $1 == "version:" { gsub(/"/, "", $2); print name, $2 }' requirements.yml)

"$uv" run --quiet ansible-galaxy collection install "${sources[@]}" "$@"
