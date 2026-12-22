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
- GitHub CLI 로그인 (`admin:public_key`, `admin:ssh_signing_key` scope 포함, 없으면 refresh)
- 이 Mac 전용 passphrase 보호 Ed25519 키 두 개 생성 — 인증용, 서명용
- 전체 macOS playbook 실행

인증 공개키는 GitHub 인증 키로, 서명 공개키는 SSH 서명 키로 각각 등록하는 일은
`github` 역할이 합니다. 이미 등록돼 있으면 아무것도 하지 않습니다.
스크립트에는 사람이 있어야 하는 것만 남겼습니다 — 브라우저를 여는 OAuth
로그인과 ssh-keygen 의 passphrase 입력입니다. 나머지는 playbook 안에서 매번
같은 상태로 수렴하고, 실행할 때마다 무엇이 바뀌었는지 보입니다.

GitHub 토큰은 macOS 키체인에 저장되므로 로그인은 기계당 한 번입니다. SSH 키
passphrase 도 키체인에 넣어 처음 한 번만 물어보고, 로그인할 때 LaunchAgent 가
두 키를 에이전트로 올립니다. 비밀키는 `~/.ssh/github_auth_ed25519`,
`~/.ssh/github_signing_ed25519` 에만 저장되며 Git 에는 들어가지 않습니다.
예전 구성의 `~/.ssh/github_ed25519` 가 있으면 인증 키로 이름만 옮깁니다.

브라우저 로그인마저 건너뛰고 싶다면 `GH_TOKEN` 을 넣어 주면 됩니다. `gh` 는 그
값을 그대로 쓰고 로그인 절차를 생략합니다.

```shell
GH_TOKEN="$(bw get password github)" ./provision mac-dev
```

토큰을 어디서 꺼내 오는지는 저장소가 알지 않습니다. 비밀번호 관리자든 CI 의
비밀 변수든 환경 변수 하나로 붙습니다. 특정 관리자를 여기에 못 박으면 그것이
없는 환경에서 오히려 막히므로 일부러 밖에 두었습니다.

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
