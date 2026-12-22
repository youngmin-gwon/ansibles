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

## 비밀값

비밀값은 저장소에 두지 않습니다(`roles/*/vars/main.yml` 같은 평문 파일도 쓰지
않습니다). 역할은 이름만 알고, 값은 `lookup('secret', '<이름>')`
(`plugins/lookup/secret.py`)이 실행할 때 찾아 옵니다. 순서는 다음과 같고 처음
찾은 값을 씁니다.

1. `--extra-vars` — 넘기면 lookup 자체가 평가되지 않으므로 언제나 이깁니다.
2. 환경 변수 `ANSIBLES_SECRET_<이름 대문자>` — 한 번만 다른 값으로 돌릴 때.
3. Bitwarden/Vaultwarden — `bw` 가 설치돼 있고 잠금 해제돼 있을 때만.
4. `~/.config/ansibles/secrets.yml` — `bw` 가 없는 환경을 위한 저장소 밖 파일.

`bw` 가 없거나 로그인 전이면 Bitwarden 은 조용히 건너뜁니다(설치돼 있는데
잠겨 있으면 경고만 남깁니다). 특정 비밀번호 관리자가 없다고 플레이북이 막히지
않게 하려는 것입니다. 값이 없으면 그 값을 쓰는 기능만 꺼지고, 반드시 필요한
값(`required=true`)일 때만 어디를 찾아봤는지 적고 실패합니다. 값은 로그에
남지 않습니다.

Bitwarden 에서는 `ansibles` 라는 항목 하나(보안 메모 등)에 비밀값마다 숨김(Hidden)
사용자 지정 필드를 하나씩 둡니다. 필드 이름이 곧 비밀 이름입니다.

```shell
bw login                                  # 기기당 한 번
export BW_SESSION="$(bw unlock --raw)"    # 실행하는 셸마다
bw sync                                   # 웹에서 방금 고친 값을 반영할 때
./provision mac-home-lab
```

`bw` 를 쓰지 않는 기계에서는 같은 이름을 키로 파일에 둡니다.

```shell
install -m 600 /dev/null ~/.config/ansibles/secrets.yml
```

```yaml
vaultwarden_admin_token: "$argon2id$..."
```

새 비밀값이 필요한 역할은 defaults 에 한 줄만 씁니다. 항목·필드 이름이 다르면
`bitwarden_item=`, `field=` 로 바꿀 수 있고, 공급자 순서는
`ANSIBLES_SECRET_PROVIDERS=bitwarden,file` 처럼 바꿉니다.

```yaml
foo_api_key: "{{ lookup('secret', 'foo_api_key') }}"                  # 없으면 ""
bar_token: "{{ lookup('secret', 'bar_token', required=true) }}"       # 없으면 실패
```

## Vaultwarden 관리자 페이지

관리자 페이지는 `vaultwarden_admin_token` 이 있을 때만 켜지고, 없으면 꺼진 채로
서버만 뜹니다. 토큰은 위의 비밀값 순서대로 찾으므로 Bitwarden `ansibles` 항목에
`vaultwarden_admin_token` 필드를 두면 됩니다. 토큰은 최소 32자 이상이어야 하며
가능하면 `vaultwarden hash`로 생성한 Argon2 PHC 문자열을 사용합니다.

Vaultwarden 은 이 기계에서 돌기 때문에, 처음 설치할 때는 꺼낼 Bitwarden 이 아직
없습니다. 그래서 토큰은 필수가 아닙니다. 첫 실행은 관리자 페이지 없이 서버를
띄우고, 계정을 만들어 토큰을 넣은 뒤 다시 실행하면 켜집니다. `bw` 는 로컬에
동기화된 사본을 읽으므로 이후에는 Vaultwarden 이 잠시 내려가 있어도 값을 찾습니다.

토큰이 있어도 끄고 싶다면 `--extra-vars vaultwarden_admin_enabled=false` 를
넘깁니다. 예전처럼 extra vars 파일로 넘기는 방법도 그대로 동작합니다.

```shell
.ansible/venv/bin/ansible-playbook playbook_macos_home_lab.yml \
  --extra-vars '@~/.config/ansibles/vaultwarden.yml'
```

## 재부팅 뒤 자동 시작 (autostart)

홈랩 플레이북의 `autostart` 역할은 로그인할 때 UTM 의 Home Assistant VM 과
BlueBubbles 를 켭니다. 이미 켜져 있으면 아무것도 하지 않습니다. 이 기계는
자동 로그인 + 정전 후 자동 재시작(`pmset autorestart 1`)이 켜져 있어야 하며,
역할이 이를 확인만 하고 꺼져 있으면 실패합니다(바꾸지는 않습니다).

```shell
.ansible/venv/bin/ansible-playbook playbook_macos_home_lab.yml --tags autostart
```

항목마다 `~/Library/LaunchAgents/local.autostart.<name>.plist` 가 생기고, 모두
`~/Library/Application Support/autostart/autostart.sh` 를 부릅니다. 기록은
`~/Library/Logs/autostart/<name>.log` 에 남습니다. 새 항목은
`roles/autostart/defaults/main.yml` 의 `autostart_items` 에 데이터만 더하면
됩니다.

```yaml
- name: some-app          # 라벨·로그 이름
  kind: app               # app | utm_vm
  app: Some App           # open -a 에 넘길 이름 (utm_vm 이면 vm: <VM 이름>)
  cask: some-app          # 선택: 없으면 설치
  interval: 300           # 선택: 5분마다 확인해서 꺼져 있으면 다시 켬
```

목록에서 지울 때는 먼저 `state: absent` 로 한 번 돌려 에이전트를 내린 뒤
지웁니다.

처음 적용할 때 알아 둘 것:

- **UTM 자동화 권한.** UTM 4.5.1 부터 `utm://start` URL 이 없어져 VM 은
  `utmctl`(Apple Event)로만 켤 수 있습니다. 에이전트가 처음 돌 때 macOS 가
  "UTM 제어" 허용 창을 띄우므로 그때 허용합니다. 놓쳤다면 시스템 설정 >
  개인정보 보호 및 보안 > 자동화에서 켜고, 로그에 `utmctl status ... failed`
  가 반복되는지 확인합니다.
- **BlueBubbles 자체 에이전트.** 앱이 깔아 둔
  `~/Library/LaunchAgents/com.bluebubbles.server.plist` 는 지웁니다(돌고 있는
  앱은 끄지 않습니다). 앱이 `--relaunch` 로 스스로 다시 뜨면서 launchd 가
  프로세스를 놓쳐, 재부팅 뒤 살려 두지 못했기 때문입니다. BlueBubbles 설정의
  Auto Start Method 를 다시 "Launch Agent" 로 고르면 앱이 그 파일을 다시
  만들고, 다음 실행 때 플레이북이 또 지웁니다. 설정은 "Do Not Auto Start" 로
  두는 것이 맞습니다.

## Author

This project was created by [Youngmin Gwon](https://www.github.com/youngmin-gwon)
(originally inspired by
[geerlingguy/mac-dev-playbook](https://github.com/geerlingguy/mac-dev-playbook)).
