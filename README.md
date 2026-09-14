# Ansible

macOS 개발 환경과 macOS 홈랩을 구성합니다. 저장소에는 개인 SSH/GPG
비밀키나 Ansible Vault 암호문을 넣지 않습니다.

## 한 번에 설치

저장소를 clone한 뒤 다음 명령만 실행합니다.

```shell
./provision mac-dev
```

`provision` 명령은 최초 설치와 이후 반복 적용에서 다음 작업을 수행합니다.

- Xcode Command Line Tools와 Homebrew 준비
- 프로젝트 내부 `.ansible/venv`에 고정된 Ansible 설치
- 고정된 Galaxy collection 설치
- GitHub CLI 로그인
- 이 Mac 전용 passphrase 보호 Ed25519 키 생성
- 같은 공개키를 GitHub 인증 키와 SSH 서명 키로 등록
- 전체 macOS playbook 실행

GitHub 로그인과 SSH 키 passphrase, macOS 시스템 설정에는 대화형 입력이
필요합니다. 비밀키는 `~/.ssh/github_ed25519`에만 저장되며 Git에는 들어가지
않습니다.

Xcode Command Line Tools가 없다면 첫 실행에서 Apple 설치 창을 열고
종료합니다. 설치를 마친 뒤 같은 명령을 한 번 더 실행하면 됩니다.

관리자 권한이 필요 없는 항목만 적용하려면 다음과 같이 실행합니다.

```shell
./provision mac-dev --user-only
```

이 모드는 `--skip-tags privileged`를 적용하므로 `-K`가 필요 없지만 시간대,
로그인 메시지, 디스플레이 절전,
Xcode 초기 설정 등 관리자 작업을 건너뜁니다. 전체 설치에서는 sudo 암호를
Ansible이 작업별로 안전하게 요청하므로 `-K`가 필요합니다.

macOS 홈랩은 다음 명령으로 구성합니다.

```shell
./provision mac-home-lab
```

## 직접 실행

`provision`을 한 번 실행한 뒤에는 프로젝트 전용 Ansible로 직접 실행할 수
있습니다.

```shell
.ansible/venv/bin/ansible-playbook playbook_macos_dev.yml \
  --tags macos,unix,privileged --ask-become-pass
```

Ansible Vault를 사용하지 않으므로 `-J`/`--ask-vault-pass`는 필요 없습니다.

## 기존 키 폐기

현재 트리에서 Vault 파일을 삭제해도 예전 암호문은 Git 기록에 남습니다.
또한 파일 삭제만으로 이미 배포된 키가 무효화되지는 않습니다. 다음 순서로
한 번만 마이그레이션합니다.

1. `./provision mac-dev`로 새 장치 전용 키를 만들고 GitHub 인증을 확인합니다.
2. 새 SSH 서명으로 commit을 push해 GitHub의 `Verified` 표시를 확인합니다.
3. GitHub의 SSH authentication/signing key 목록에서 예전 키를 폐기합니다.
4. 예전 `~/.ssh/github` 파일과 더 이상 쓰지 않는 GPG 개인키를 제거하거나
   폐기합니다.
5. 저장소가 외부에 공유된 적이 있다면 키 폐기 후 `git filter-repo` 등으로
   Vault 파일의 전체 기록을 정리하고 모든 clone을 교체합니다.

기록 재작성은 이미 유출됐을 수 있는 키의 폐기를 대신하지 않습니다.

## Vaultwarden 관리자 페이지

관리자 페이지는 기본적으로 비활성화되어 있습니다. 필요할 때만 외부 비밀
관리 도구나 실행 시 extra vars로 `vaultwarden_admin_enabled=true`와
`vaultwarden_admin_token`을 전달하세요. 토큰은 최소 32자 이상이어야 하며
가능하면 `vaultwarden hash`로 생성한 Argon2 PHC 문자열을 사용합니다.
토큰 값은 작업 로그에 출력되지 않습니다.

```shell
.ansible/venv/bin/ansible-playbook playbook_macos_home_lab.yml \
  --extra-vars '@~/.config/ansibles/vaultwarden.yml'
```

예시 파일은 저장소 밖에 둡니다.

```yaml
vaultwarden_admin_enabled: true
vaultwarden_admin_token: "$argon2id$..."
```

## Author

This project was created by [Youngmin Gwon](https://www.github.com/youngmin-gwon)
(originally inspired by
[geerlingguy/mac-dev-playbook](https://github.com/geerlingguy/mac-dev-playbook)).
