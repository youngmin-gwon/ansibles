# Ansible

macOS 개발 환경과 macOS 홈랩을 구성합니다. 저장소에는 개인 SSH
비밀키나 Ansible Vault 암호문을 넣지 않습니다.

## 새 Mac 에서 시작하기

git·Homebrew·Xcode 도구가 없는 새 Mac 에서도 이 한 줄이면 됩니다.

```shell
curl -fsSL https://raw.githubusercontent.com/youngmin-gwon/ansibles/main/bootstrap | bash
```

`bootstrap` 은 Ansible 을 돌릴 수 있는 상태까지만 만듭니다.

1. Homebrew 의 uv 가 없으면 일회용 uv 를 `~/.cache/ansibles/seed` 에 받습니다(sudo·셸 설정
   변경 없음). `site.yml` 이 Homebrew 로 uv 를 깔고 나면 마지막 플레이가 이 폴더를 지웁니다.
2. 저장소를 https tarball 로 `~/ansibles` 에 받습니다(git 불필요). 이미 있으면 그대로 둡니다.
3. `uv run ansible-playbook site.yml --limit <이 기기> -K` 를 실행합니다.

사람이 해야 하는 것은 처음 한 번뿐이고, 플레이북이 그 자리에서 멈추고 기다립니다.

| 언제 | 할 일 |
|---|---|
| 시작 | sudo 암호(매 실행) |
| Tailscale | 메뉴 막대에서 로그인, macOS 가 묻는 VPN 구성·시스템 확장 허용 |
| GitHub | 다른 터미널에서 `gh auth login --web …`(화면에 나오는 명령), 코드를 로그인된 휴대폰에 입력 |

두 번째 실행부터는 sudo 암호 말고는 묻지 않습니다.

나머지 — Homebrew, git, 로그인, SSH 키, 서비스 — 는 모두 `site.yml` 이 합니다.
git 이 깔리고 나면 `repository` 역할이 받아 둔 폴더를 git 체크아웃으로 바꾸고,
GitHub SSH 키가 등록된 뒤 origin 을 SSH 로 돌립니다. 두 단계 모두 몇 번을 다시
돌려도 같은 상태로 수렴합니다.

Python 과 Ansible 은 uv 가 `pyproject.toml`·`uv.lock` 대로 맞춥니다. venv 를
만들거나 활성화할 필요가 없고, Python 도 uv 가 받아 온 것만 씁니다. Homebrew 의
Python 은 macOS 가 그 병을 빌드한 버전보다 오래되면 표준 라이브러리부터 못
불러옵니다.

## 기기와 역할

어느 기기가 무엇을 받는지는 `hosts/hosts.yml` 이 정합니다. 호스트 이름은 그 Mac 의
`scutil --get LocalHostName` 입니다.

| 플레이 | 대상 | 역할 |
|---|---|---|
| 공통 | 모든 기기 | OS 설정, Homebrew 와 일반 CLI 도구(tmux, tree, ncdu, wget, coreutils, tlrc), zsh, 터미널 도구, tailscale, github, git, repository |
| dev | `dev` 그룹 | 앱 목록, Claude Code(공식 설치본), Antigravity, 언어 도구(mise), Xcode(없으면 터미널 창을 띄워 `xcodes` 로 설치. Apple 계정만 직접 넣습니다), Android(Android CLI). iOS 의존성은 Swift Package Manager 로 받고 CocoaPods 는 두지 않습니다 |
| home_lab | `home_lab` 그룹 | Docker, Vaultwarden, 자동 시작 등 |

홈랩에만 해당하는 값(포트, 내보낼 서비스, 자동 시작 목록)은
`group_vars/home_lab/main.yml` 에 있습니다. 그룹 변수라 개발 기기에는 따라가지
않습니다.

목록에 없는 새 기기는 그룹을 알려 주고 돌립니다. 계속 쓸 기기면 `hosts/hosts.yml`
에 한 줄 더합니다.

```shell
curl -fsSL https://raw.githubusercontent.com/youngmin-gwon/ansibles/main/bootstrap | ANSIBLES_PROFILE=dev bash
```

## 다시 실행하기

저장소 안에서 `./bootstrap` 을 다시 부르면 됩니다. 그 저장소의 코드가 그대로 돕니다. 인자를 주면
`ansible-playbook` 에 그대로 넘기고, 주지 않으면 `-K` 만 넘깁니다.

```shell
./bootstrap                                  # 전체. sudo 암호를 한 번 묻습니다
./bootstrap --skip-tags privileged           # sudo 없이
./bootstrap -K --tags github --check --diff  # 일부만, 바뀔 내용만 보기
```

`--skip-tags privileged` 로 건너뛰는 것은 시간대, 로그인 메시지, 디스플레이 절전,
Xcode 초기 설정 같은 관리자 작업입니다.

### 셸 설정 (zsh)

`~/.zshrc` 는 zsh 역할이 실행할 때마다 다시 그립니다. 설정은 역할마다 파일 하나씩
`~/.config/zsh/NN-<역할>.zsh` 에 있고, `.zshrc` 가 이름 순서대로 읽습니다
(00 Homebrew → 20 mise → 40 언어 PATH → 50 도구 alias → 90 starship).

이 기계에서만 쓸 설정은 `~/.zshrc.local` 에 두세요. Ansible 은 그 파일을 건드리지 않고,
`.zshrc` 가 맨 마지막에 읽습니다. 예전 구조의 파일은 `~/.config/zsh.before-snippets` 에
한 번 복사해 두었습니다.

### GitHub SSH 키

`github` 역할이 이 Mac 전용 Ed25519 키 두 개를 관리합니다.

- `~/.ssh/github_auth_ed25519` — GitHub 인증 키로 등록, `~/.ssh/config` 에 사용
- `~/.ssh/github_signing_ed25519` — GitHub 서명 키로 등록, 커밋·태그 서명에 사용

키가 없으면 무작위 암호로 새로 만듭니다. 암호는 사람이 알 필요가 없고 macOS 키체인에만
저장되어 묻지 않으며, 로그인할 때 LaunchAgent 가 두 키를 에이전트로 올립니다.
키가 이미 GitHub 에 등록돼 있으면 등록 단계는 아무것도 하지 않습니다. 예전 구성의
`~/.ssh/github_ed25519` 가 있으면 인증 키로 이름만 옮깁니다. 비밀키는 Git 에
들어가지 않습니다.

Ansible Vault 는 쓰지 않으므로 `-J`/`--ask-vault-pass` 는 필요 없습니다.

## 여러 역할이 함께 쓰는 역할

| 역할 | 하는 일 |
|---|---|
| `launch_agent` | LaunchAgent 하나를 씁니다. plist 내용을 데이터로 받아 쓰고, 바뀌었거나 launchd 에 올라가 있지 않을 때만 다시 올립니다. 백업·자동 시작·업데이트·git 의 키 로더가 씁니다 |
| `mise_tool` | mise 런타임 하나를 맞춥니다. 요청한 버전의 최신을 깔고 `~/.tool-versions` 에 고정한 뒤, 어떤 설정도 쓰지 않는 옛 버전을 지웁니다(`mise prune`). 다른 프로젝트가 고정한 버전은 남깁니다. java·kotlin·nodejs·flutter 가 씁니다 |

## 버전 올리기와 검사

- GitHub Actions 가 push 와 PR 마다 ansible-lint, 플레이북 문법 검사, 스크립트 shellcheck 를 돌립니다.
- 못 박아 둔 버전(Ansible collection, ansible-core, Actions)은 Renovate 가
  매주 월요일 PR 로 알립니다(`renovate.json`). 저장소에 Renovate GitHub 앱을 한 번 설치해야 합니다.

## 비밀값

비밀값은 저장소에 두지 않습니다. 원본은 Vaultwarden 금고에 있고, **플레이북은 금고를
열지 않습니다.** Vaultwarden 은 홈랩 위에서 tailnet 으로만 열려 있어서, 새 Mac 은 금고에
닿기 전이고 홈랩을 다시 세울 때는 금고가 아직 없습니다. 플레이북이 금고에 기대면 그
순서가 꼬입니다.

그래서 오래 보관해야 하는 토큰을 만들지 않는 쪽을 택했습니다.

- gh·Tailscale 은 토큰 대신 기기마다 처음 한 번 브라우저로 로그인합니다. 금고에 넣어 두면
  repo 권한 토큰과 90일마다 만료되는 Tailscale 인증 키를 계속 바꿔 넣어야 하고, 새면 피해가 큽니다.
- 장비 SSH 키는 기기마다 새로 만들어 등록합니다. 잃어버리면 다시 만들면 됩니다.
- 세션 키나 토큰을 키체인에 따로 남기지 않습니다. gh 는 스스로 키체인에 토큰을 두고, SSH 키의
  무작위 암호는 `ssh-add --apple-use-keychain` 으로 키체인에 들어갑니다(키를 잃으면 새로 만들면
  되는 사본입니다).

남는 비밀값은 홈랩의 `vaultwarden_admin_token` 과 `healthchecks_ping_key` 입니다. 역할은 이름만 알고 값은
`lookup('secret', '<이름>')`(`plugins/lookup/secret.py`)이 실행할 때 찾습니다. 처음 찾은 값을 씁니다.

1. `--extra-vars` — 넘기면 lookup 자체가 평가되지 않습니다.
2. 환경 변수 `ANSIBLES_SECRET_<이름 대문자>`
3. `bw` — 실행 전에 직접 `export BW_SESSION="$(bw unlock --raw)"` 해 둔 경우에만. 항목 `ansibles` 의
   숨김 사용자 지정 필드(필드 이름 = 비밀 이름)
4. `~/.config/ansibles/secrets.yml`(0600) — 보통은 여기에 둡니다.

```shell
install -m 600 /dev/null ~/.config/ansibles/secrets.yml
```

```yaml
# 원문 토큰은 금고에 두고, 여기에는 `vaultwarden hash` 로 만든 해시만 둡니다.
# 해시는 컨테이너 환경 변수에도 들어가는 값이라 새로 노출되는 것이 없습니다.
vaultwarden_admin_token: "$argon2id$..."
```

잠금 화면의 분실 연락처도 개인 정보라 같은 파일에 둡니다(`login_hint_message: "문구"`). 없으면
지금 화면에 있는 문구를 그대로 둡니다.

값이 없으면 그 값을 쓰는 기능만 꺼집니다(관리자 페이지가 꺼진 채로 뜹니다). 반드시 필요한
값(`required=true`)일 때만 어디를 찾아봤는지 적고 실패합니다. 값은 로그에 남지 않습니다.

```yaml
foo_api_key: "{{ lookup('secret', 'foo_api_key') }}"                  # 없으면 ""
bar_token: "{{ lookup('secret', 'bar_token', required=true) }}"       # 없으면 실패
```

### 금고 밖에 따로 둘 것

금고가 자기 열쇠를 품고 있으면 홈랩·휴대폰이 함께 안 될 때 빠져나올 길이 없습니다.
아래는 종이나 오프라인 사본으로 금고 밖에도 둡니다.

- Vaultwarden 마스터 암호와 금고 2단계 인증의 복구 코드
- GitHub 복구 코드
- Home Assistant 백업 암호화 키(금고에도 두되, 사본 하나는 밖에)
- Vaultwarden 백업을 푸는 age 개인키(금고에도 두되, 사본 하나는 밖에)

## Vaultwarden 관리자 페이지

관리자 페이지는 `vaultwarden_admin_token` 이 있을 때만 켜지고, 없으면 꺼진 채로
서버만 뜹니다. 토큰은 위의 비밀값 순서대로 찾으므로 보통은
`~/.config/ansibles/secrets.yml` 에 둡니다. `vaultwarden hash` 로 만든 Argon2 PHC
문자열을 쓰고, 원문 토큰은 금고에 보관합니다.

토큰이 필수가 아닌 것은 일부러입니다. 홈랩을 새로 세울 때는 금고가 아직 없으므로 첫
실행은 관리자 페이지 없이 서버를 띄우고, 백업을 복원하거나 계정을 만든 뒤 파일을 두고
다시 실행하면 켜집니다.

토큰이 있어도 끄고 싶다면 `--extra-vars vaultwarden_admin_enabled=false` 를
넘깁니다. 예전처럼 extra vars 파일로 넘기는 방법도 그대로 동작합니다.

```shell
./bootstrap -K --extra-vars '@~/.config/ansibles/vaultwarden.yml'
```

## 홈랩 서버 (home_lab)

화면 없이 도는 Mac mini 가 재부팅·정전 뒤에도 사람 손 없이 원래 상태로 돌아오게 합니다.

| 역할 | 하는 일 |
| --- | --- |
| `legacy_cleanup` | 더 쓰지 않는 formula·cask·LaunchAgent 를 지우고, 그것들이 끌고 왔던 의존성을 `brew autoremove` 로 치웁니다. 모든 기기 공통 목록(openssh, asdf, direnv, CocoaPods, android-commandlinetools)은 `group_vars/all/main.yml`, 서버에서만 치우는 개발 도구·앱은 `group_vars/home_lab/main.yml` 의 `legacy_cleanup_group_*` 입니다. 서버에 남기는 앱(Raycast, Ghostty)은 같은 파일의 `package_manager_casks` 입니다 |
| `power` | `pmset` 으로 잠자기 끔(sleep 0), 정전 뒤 자동 켜짐(autorestart 1), Wake on LAN(womp 1). 다른 값만 바꿉니다 |
| `macos_update` | macOS 업데이트를 스스로 설치하지 않게 합니다. 혼자 재부팅하다 멈추면 원격으로 들어갈 수 없기 때문입니다. 내려받기와 보안 대응 업데이트는 그대로 둡니다. 업데이트는 기계 앞에 있을 때 손으로 합니다 |
| `remote_access` | RustDesk 를 깔고, 원격 로그인(sshd)은 꺼 둡니다. 필요할 때만 `remote_access_ssh_enabled: true` |
| `docker` · `vaultwarden` | colima 와 Vaultwarden 컨테이너 |
| `notify` | 아래 스크립트가 실패하면 Home Assistant 를 거쳐 휴대폰(`notify.notify`)과 HA 화면 알림으로 알립니다. HA 에 자동화 "Mac mini 알림 (ansibles)" 를 직접 만들어 넣습니다. webhook id 는 이 Mac 에만 있습니다(`~/Library/Application Support/notify`) |
| `homebrew_upgrade` | 매주 월요일 05:00 에 Homebrew formula 를 올립니다. 앱(cask)은 올리지 않고 새 버전이 생기면 알리기만 합니다 — UTM 을 올리면 HA VM 이 꺼지기 때문입니다 |
| `vaultwarden_backup` | Vaultwarden 데이터를 매일 04:30 과 로그인 때 iCloud Drive 의 `Backups/Vaultwarden` 에 백업(최근 30개). 묶은 뒤 다시 풀어 DB 무결성 검사를 통과하면 age 공개키로 암호화해 남깁니다. 푸는 키는 서버에 없습니다 |
| `vaultwarden_update` | 매일 05:30 에 Vaultwarden 새 이미지를 확인해 스스로 올립니다. 문제가 있으면 되돌리고 알립니다. 아래 "Vaultwarden 자동 업데이트" |
| `autostart` | 로그인 때 colima·Home Assistant VM·BlueBubbles 를 켜고, 5분마다 살아 있는지 봅니다 |
| `bluebubbles` | BlueBubbles 의 접속 주소를 tailnet 주소로 맞춥니다(Cloudflare 터널을 쓰지 않음). 앱 초기 설정은 처음 한 번 직접 하고, 폰에는 Tailscale 이 켜져 있어야 합니다 |
| `homeassistant_config` | HA 의 자동화·템플릿을 비공개 저장소(`~/homeassistant-config`)의 내용대로 맞춥니다. HA 가 받아들이지 않으면 되돌리고 멈추며, HA 를 재시작하지 않습니다. HA 화면에서 만든 자동화와 기기·연동은 건드리지 않습니다 |
| `utm` | Home Assistant VM 을 화면 없이(창 없이) 돌리고 시리얼 콘솔(pty)을 두며, Zigbee 동글 같은 USB 장치(`homeassistant_vm_usb_devices`)를 VM 에 붙입니다. 창을 다 닫아도 UTM 이 끝나지 않게 합니다. 설정을 바꿀 게 있으면 HA 를 SSH 로 정상 종료(`ha host shutdown`) → 변경 → 다시 시작합니다(이미 맞으면 건드리지 않음). 재부팅 뒤 USB 를 다시 붙이는 것은 `autostart` 가 5분마다 합니다. 블루투스는 Mac 내장 칩(PCIe)이라 VM 에 넘길 수 없습니다 — ESPHome Bluetooth Proxy 나 USB 블루투스 동글을 씁니다 |
| `homeassistant_backup` | HA 가 만든 백업을 매일 06:00 과 로그인 때 SSH 로 받아 iCloud Drive 의 `Backups/HomeAssistant` 에 둡니다(최근 14개). 크기와 tar 로 끝까지 읽히는지 확인합니다 |
| `heartbeat` | 5분마다 서버·HA·Vaultwarden·BlueBubbles·백업이 살아 있다고 healthchecks.io 에 알립니다. 신호가 끊기면 저쪽이 알려 주므로 서버가 통째로 죽어도 알 수 있습니다. 아래 "외부 heartbeat" |

`power`, sshd 켜고 끄기, cask 지우기는 관리자 권한이 필요합니다(`privileged` 태그, `-K`).
`--skip-tags privileged` 로 돌리면 이 셋은 건너뜁니다.

손으로 한 번 해야 하는 것

- 자동 로그인: 시스템 설정 > 사용자 및 그룹(FileVault 는 꺼져 있어야 합니다). `autostart` 는 확인만 합니다.
- RustDesk 의 손쉬운 사용·화면 기록 권한, UTM 자동화 권한(처음 한 번).
- 원격 접속은 RustDesk 로 합니다. sshd 를 켜면 LAN 에도 열리므로 꺼 두고, Tailscale SSH 는 macOS GUI 앱이 지원하지 않습니다.

외부 heartbeat

`notify` 의 알림은 이 서버의 HA 를 거치므로 서버나 HA 가 죽으면 함께 죽습니다. 그래서 바깥에서 봅니다.

1. healthchecks.io 에 check 5개를 만듭니다(주기 5분, 유예 15분). slug 는 `server`, `homeassistant`,
   `vaultwarden`, `bluebubbles`, `backups` 입니다. `backups` 는 두 백업의 최신 파일이 모두 50시간 안일 때만 신호를 보냅니다.
2. 프로젝트 설정의 ping key 를 `~/.config/ansibles/secrets.yml` 에 `healthchecks_ping_key` 로 넣고 다시 실행합니다.
   키가 없으면 이 기능만 꺼집니다.

저쪽에는 공인 IP, 신호 시각, check 이름이 보입니다. 본문은 보내지 않습니다. 끄려면 `heartbeat_enabled: false`
로 한 번 돌리고, healthchecks.io 의 check 도 멈춥니다(그러지 않으면 끊겼다고 알립니다).

Vaultwarden 자동 업데이트

나온 지 2일이 지난 새 이미지만 올립니다. 먼저 데이터의 복사본으로 띄워 보고, 통과하면 백업을 뜬 뒤
바꿉니다(몇 초 끊깁니다). 응답하지 않거나 데이터가 이상하면 이전 이미지와 DB 로 되돌립니다. 올렸거나
실패했을 때만 휴대폰으로 알립니다.

```sh
launchctl kickstart gui/$(id -u)/local.vaultwarden-update          # 지금 확인
tail ~/Library/Logs/vaultwarden-update/vaultwarden-update.log      # 결과
docker images vaultwarden/server                                   # 지금 이미지
```

되돌리기까지 실패했다는 알림이 오면 `~/Library/Application Support/vaultwarden-update/state/rollback` 에
올리기 직전의 DB 가 있습니다. 스크립트를 고친 뒤에는 `tests/vaultwarden_update.sh` 로 가짜 금고에서 시험합니다.

Vaultwarden 백업 암호화 키

서버에는 잠그는 공개키만 두고, 푸는 개인키는 두지 않습니다. **개인키를 잃으면 백업을 풀 수 없습니다.**

1. `age-keygen` 을 실행합니다. 화면에만 나오고 파일로 남지 않습니다.
2. 출력 전체를 금고와 금고 밖 한 곳(종이 등)에 둡니다. 금고를 되살릴 때 필요한 키라 금고에만 두면 안 됩니다.
3. `# public key:` 뒤의 `age1…` 을 `group_vars/home_lab/main.yml` 의 `vaultwarden_backup_age_recipient` 에 넣습니다.
   공개키는 비밀이 아니라 커밋해도 됩니다.

지금 키는 양자내성 방식(`age1pq1…`, 개인키는 `AGE-SECRET-KEY-PQ-1…`)이라 풀 때 age 1.3 이상이 필요합니다.
개인키로 정말 풀리는지는 아래로 봅니다(파일 목록만 나옵니다). 개인키를 붙여넣고 Enter, Ctrl-D 를 누릅니다.

```sh
age -d -i - ~/Library/Mobile\ Documents/com~apple~CloudDocs/Backups/Vaultwarden/vaultwarden-YYYYmmdd-HHMMSS.tar.gz.age | tar -tzf -
```

Vaultwarden 복원

2026-12-23 에 백업 하나를 이렇게 풀어 임시 컨테이너로 띄우고 로그인까지 확인했습니다. 새 기기라면 먼저 `./bootstrap` 으로
빈 Vaultwarden 까지 세웁니다.

1. 백업을 풀어 봅니다. 개인키(`AGE-SECRET-KEY-PQ-1…` 한 줄)를 붙여넣고 Enter, Ctrl-D 를 누릅니다.
   `unknown identity type` 이 나오면 앞에 공백이 붙었거나 소문자로 넣은 것입니다.

   ```sh
   umask 077; mkdir -p ~/.cache/ansibles/restore
   age -d -i - 백업파일.tar.gz.age | tar -xzf - -C ~/.cache/ansibles/restore
   sqlite3 ~/.cache/ansibles/restore/db.sqlite3 'PRAGMA integrity_check;'   # ok
   ```

2. `docker stop vaultwarden`
3. `~/Library/Application Support/Vaultwarden` 의 `db.sqlite3`, `db.sqlite3-wal`, `db.sqlite3-shm` 을 치웁니다.
4. `cp -R ~/.cache/ansibles/restore/. ~/Library/Application\ Support/Vaultwarden/`
5. `docker start vaultwarden` 하고 tailnet 주소(HTTPS)로 로그인해 봅니다. 웹 화면은 HTTP 주소에서는 로그인되지 않습니다.
6. 풀어 둔 평문을 지웁니다: `rm -rf ~/.cache/ansibles/restore`

Home Assistant 복원

자동화·템플릿은 비공개 저장소 `homeassistant-config` 에서 `homeassistant_config` 역할이 올립니다.
연동·기기·영역·Zigbee/Matter 페어링은 HA 안에만 있으므로 백업으로 지킵니다.

자동화를 고칠 때는 `~/homeassistant-config/packages` 를 고친 뒤 적용합니다. 저장소에서 지운 자동화는
HA 화면에 "사용할 수 없음"으로 이름만 남으니 거기서 지웁니다.

```sh
./bootstrap -K --tags homeassistant_config --check   # 바뀔 파일만 보기
./bootstrap -K --tags homeassistant_config           # 적용
```

1. HA 에서 자동 백업을 켭니다(설정 > 시스템 > 백업, 매일, 암호화). 암호화 키는 금고와 금고 밖에 둡니다.
2. HA 에 Advanced SSH & Web Terminal 앱을 깔고, 플레이북이 출력하는 구성(공개키 포함)을 넣습니다.
   `sftp` 는 `false` 로 둡니다(켜면 root 로만 접속됩니다).
3. 복원: UTM 에 HAOS 를 새로 설치하고, 첫 화면의 "백업에서 복원"에서 iCloud Drive 의 `.tar` 를 올리고
   암호화 키를 넣습니다.

HA VM 콘솔 (네트워크가 끊겼을 때)

VM 은 화면 없이 돌고 시리얼 포트 하나만 pty 로 열려 있습니다. 장치 경로는 VM 을 켤 때마다 바뀝니다.

```sh
osascript roles/utm/files/utm.applescript state Homeassistant   # pty_addresses=/dev/ttysNNN
screen /dev/ttysNNN    # 나가기: Ctrl-A 후 K
```

화면이 다시 필요하면 UTM 에서 Display 를 더하고 `group_vars/home_lab/main.yml` 의 `headless` 를
`false` 로 바꿉니다(그대로 두면 다음 실행이 다시 지웁니다).

로그: `~/Library/Logs/vaultwarden-backup/`, `~/Library/Logs/vaultwarden-update/`, `~/Library/Logs/homeassistant-backup/`, `~/Library/Logs/homebrew-upgrade/`, `~/Library/Logs/autostart/`, `~/Library/Logs/heartbeat/`

## 재부팅 뒤 자동 시작 (autostart)

홈랩 플레이의 `autostart` 역할은 로그인할 때 UTM 의 Home Assistant VM 과
BlueBubbles 를 켭니다. 이미 켜져 있으면 아무것도 하지 않습니다. Mac 을 재부팅하면
UTM 이 VM 을 저장된 상태에서 이어서 켜 Zigbee 동글이 끊기므로, 그때는 HA 를 정상
종료하고 새로 켭니다(1~2분 더 걸립니다). 이 기계는
자동 로그인 + 정전 후 자동 재시작(`pmset autorestart 1`)이 켜져 있어야 하며,
역할이 이를 확인만 하고 꺼져 있으면 실패합니다(바꾸지는 않습니다).

```shell
./bootstrap --tags autostart
```

항목마다 `~/Library/LaunchAgents/local.autostart.<name>.plist` 가 생기고, 모두
`~/Library/Application Support/autostart/autostart.sh` 를 부릅니다. 기록은
`~/Library/Logs/autostart/<name>.log` 에 남습니다. 새 항목은
`group_vars/home_lab/main.yml` 의 `autostart_items` 에 데이터만 더하면 됩니다. 키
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
./bootstrap --tags tailscale --check --diff   # 무엇이 바뀔지
./bootstrap --tags tailscale
```

로그인은 플레이북이 하지 않습니다. 브라우저를 거쳐야 하므로, 처음 한 번
메뉴 막대의 Tailscale 아이콘에서 로그인하거나 `tailscale up` 을 실행합니다.
로그인이 안 돼 있으면 역할이 방법을 알려 주고, 내보낼 것이 있으면 멈춥니다.

새 서비스는 `group_vars/home_lab/main.yml` 의 `tailscale_serve` 에 항목을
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

여러 역할이 함께 알아야 하는 포트·호스트는 `group_vars/home_lab/main.yml` 에 한 번만
적습니다(`vaultwarden_host_port`, `homeassistant_tailnet_port` 등). Vaultwarden 의
`DOMAIN` 은 적어 두지 않고 실행할 때 `tailscale status` 에서 읽은 이 기계의 tailnet
이름으로 만듭니다. tailnet 이름을 바꾸면 플레이북을 한 번 다시 돌리면 따라갑니다.

개발 플레이북도 이 역할을 부르지만 설치와 로그인 확인만 하고, 그 기계의
serve 설정은 건드리지 않습니다.

## Author

This project was created by [Youngmin Gwon](https://www.github.com/youngmin-gwon)
(originally inspired by
[geerlingguy/mac-dev-playbook](https://github.com/geerlingguy/mac-dev-playbook)).
