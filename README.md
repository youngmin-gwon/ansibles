# Ansible

macOS 개발 환경과 macOS 홈랩을 구성합니다. 저장소에는 개인 SSH/GPG
비밀키나 Ansible Vault 암호문을 넣지 않습니다.

## 처음 한 번 준비

Ansible 을 돌릴 환경만 손으로 준비합니다. 나머지는 모두 플레이북이 합니다.

```shell
# Homebrew (Xcode Command Line Tools 도 함께 설치됩니다)
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# Ansible 을 돌릴 Python 은 uv 가 관리합니다
brew install uv gh

# GitHub 로그인. 브라우저에 일회용 코드를 넣는 절차라 플레이북이 대신할 수 없습니다.
gh auth login --hostname github.com --web --git-protocol ssh --skip-ssh-key \
  --scopes admin:public_key,admin:ssh_signing_key

# 고정된 Galaxy collection 설치 (requirements.yml)
uv run ansible-galaxy collection install -r requirements.yml
```

venv 를 만들거나 활성화할 필요가 없습니다. `uv run` 이 `pyproject.toml` 과
`uv.lock` 대로 `.venv` 를 맞춘 뒤 명령을 실행하고, 이미 맞으면 아무것도 하지
않습니다. Python 도 uv 가 받아 온 것만 씁니다. Homebrew 의 Python 은 macOS 가
그 병을 빌드한 버전보다 오래되면 표준 라이브러리부터 못 불러옵니다.

`gh auth login` 대신 `GH_TOKEN` 환경 변수를 넣고 플레이북을 돌려도 됩니다. gh 는 그
값을 그대로 씁니다. 토큰을 어디서 꺼내 오는지는 저장소가 알지 않습니다.

## 실행

```shell
# 개발 환경 전체. sudo 암호를 한 번 묻습니다(-K).
uv run ansible-playbook playbook_macos_dev.yml -K

# sudo 없이. 관리자 권한이 필요한 작업(privileged 태그)은 건너뜁니다.
uv run ansible-playbook playbook_macos_dev.yml --skip-tags privileged

# 홈랩
uv run ansible-playbook playbook_macos_home_lab.yml
```

`--skip-tags privileged` 로 건너뛰는 것은 시간대, 로그인 메시지, 디스플레이 절전,
Xcode 초기 설정 같은 관리자 작업입니다. 일부만 돌리려면 `--tags github` 처럼 역할
태그를 쓰고, 바뀔 내용만 보려면 `--check --diff` 를 붙입니다.

### GitHub SSH 키

`github` 역할이 이 Mac 전용 Ed25519 키 두 개를 관리합니다.

- `~/.ssh/github_auth_ed25519` — GitHub 인증 키로 등록, `~/.ssh/config` 에 사용
- `~/.ssh/github_signing_ed25519` — GitHub 서명 키로 등록, 커밋·태그 서명에 사용

키가 없으면 새로 만들고, 그때 한 번 암호를 묻습니다. 암호는 macOS 키체인에
저장되어 다시 묻지 않고, 로그인할 때 LaunchAgent 가 두 키를 에이전트로 올립니다.
키가 이미 GitHub 에 등록돼 있으면 등록 단계는 아무것도 하지 않습니다. 예전 구성의
`~/.ssh/github_ed25519` 가 있으면 인증 키로 이름만 옮깁니다. 비밀키는 Git 에
들어가지 않습니다.

Ansible Vault 는 쓰지 않으므로 `-J`/`--ask-vault-pass` 는 필요 없습니다.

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
uv run ansible-playbook playbook_macos_home_lab.yml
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
uv run ansible-playbook playbook_macos_home_lab.yml \
  --extra-vars '@~/.config/ansibles/vaultwarden.yml'
```

## 재부팅 뒤 자동 시작 (autostart)

홈랩 플레이북의 `autostart` 역할은 로그인할 때 UTM 의 Home Assistant VM 과
BlueBubbles 를 켭니다. 이미 켜져 있으면 아무것도 하지 않습니다. 이 기계는
자동 로그인 + 정전 후 자동 재시작(`pmset autorestart 1`)이 켜져 있어야 하며,
역할이 이를 확인만 하고 꺼져 있으면 실패합니다(바꾸지는 않습니다).

```shell
uv run ansible-playbook playbook_macos_home_lab.yml --tags autostart
```

항목마다 `~/Library/LaunchAgents/local.autostart.<name>.plist` 가 생기고, 모두
`~/Library/Application Support/autostart/autostart.sh` 를 부릅니다. 기록은
`~/Library/Logs/autostart/<name>.log` 에 남습니다. 새 항목은
`playbook_macos_home_lab.yml` 의 `autostart_items` 에 데이터만 더하면 됩니다. 키
설명은 `roles/autostart/defaults/main.yml` 에 있습니다.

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

## Tailscale 로 서비스 내보내기

홈랩 서비스는 Nginx Proxy Manager 대신 `tailscale serve` 로 내보냅니다.
tailnet 안에서만 보이고(Funnel 은 쓰지 않음), HTTPS 인증서는 tailscale 이
받아 옵니다. `tailscale` 역할이 앱(cask `tailscale-app`)을 깔고, 로그인돼
있는지 확인하고, 적어 둔 목록과 지금 상태를 비교해서 다른 것만 고칩니다.

```sh
uv run ansible-playbook playbook_macos_home_lab.yml --tags tailscale --check --diff   # 무엇이 바뀔지
uv run ansible-playbook playbook_macos_home_lab.yml --tags tailscale
```

로그인은 플레이북이 하지 않습니다. 브라우저를 거쳐야 하므로, 처음 한 번
메뉴 막대의 Tailscale 아이콘에서 로그인하거나 `tailscale up` 을 실행합니다.
로그인이 안 돼 있으면 역할이 방법을 알려 주고, 내보낼 것이 있으면 멈춥니다.

새 서비스는 `playbook_macos_home_lab.yml` 의 `tailscale_serve` 에 항목을
하나 더합니다.

```yaml
- name: some-service              # 출력용 이름
  port: 8443                      # https://<기계>.<tailnet>.ts.net:8443
  path: /                         # 선택, 기본 /
  proxy: http://localhost:5000    # 완전한 URL 로 적음 (5000 이나 localhost:5000 은 안 됨)
```

목록에서 항목을 지워도 이미 열린 것은 닫히지 않습니다. 목록에 없는 것은
실행할 때마다 알려만 줍니다. 닫으려면 `-e tailscale_serve_prune=true` 로
한 번 돌리거나, 손으로 `tailscale serve --https=<port> off` 를 실행합니다.

여러 역할이 함께 알아야 하는 포트·호스트는 홈랩 플레이북 맨 위 `vars` 에 한 번만
적습니다(`vaultwarden_host_port`, `homeassistant_tailnet_port` 등). Vaultwarden 의
`DOMAIN` 은 적어 두지 않고 실행할 때 `tailscale status` 에서 읽은 이 기계의 tailnet
이름으로 만듭니다. tailnet 이름을 바꾸면 플레이북을 한 번 다시 돌리면 따라갑니다.

개발 플레이북도 이 역할을 부르지만 설치와 로그인 확인만 하고, 그 기계의
serve 설정은 건드리지 않습니다.

## Author

This project was created by [Youngmin Gwon](https://www.github.com/youngmin-gwon)
(originally inspired by
[geerlingguy/mac-dev-playbook](https://github.com/geerlingguy/mac-dev-playbook)).
