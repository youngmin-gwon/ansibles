# ansibles

내 기기 들을 한 번에 설정하는 Ansible 저장소입니다.

## 어떤 명령을 쓰나

**dev 용과 home_lab 용 명령은 같습니다.** 어느 쪽인지는 `hosts/hosts.yml` 에 적힌 기기
이름으로 정해집니다.

| 상황 | 명령 |
|---|---|
| 새 Mac, `hosts.yml` 에 있는 기기 | `curl -fsSL https://raw.githubusercontent.com/youngmin-gwon/ansibles/main/bootstrap \| bash` |
| 새 Mac, 목록에 없는 개발 기기 | `curl -fsSL https://raw.githubusercontent.com/youngmin-gwon/ansibles/main/bootstrap \| ANSIBLES_PROFILE=dev bash` |
| 새 Mac, 목록에 없는 서버 | 위와 같고 `ANSIBLES_PROFILE=home_lab` |
| 이미 설정한 Mac | `cd ~/ansibles && git pull && ./bootstrap` |

기기 이름은 `scutil --get LocalHostName` 으로 봅니다. 계속 쓸 기기는 `hosts/hosts.yml` 에
한 줄 더합니다. `sudo` 를 붙여 실행하지 않습니다(암호는 실행 중에 묻습니다).

### 일부만 실행하기

인자를 주면 `ansible-playbook` 에 그대로 넘깁니다. 주지 않으면 `-K`(sudo 암호 묻기)만
넘기므로, 인자를 줄 때 관리자 작업이 필요하면 `-K` 를 함께 씁니다.

```shell
./bootstrap -K --check --diff          # 바꾸지 않고 바뀔 것만 보기
./bootstrap -K --tags github           # 한 역할만 (역할 이름이 태그, site.yml 참고)
./bootstrap --skip-tags privileged     # sudo 없이
```

## 무엇이 설치되나

| 대상 | 내용 |
|---|---|
| 모든 기기 | OS 설정, Homebrew, CLI 도구, zsh, Tailscale, GitHub 키, git |
| `dev` | 앱(`roles/packages/defaults/main.yml`), Claude Code, Antigravity, 언어 도구(mise), Android, Xcode |
| `home_lab` | Vaultwarden, Home Assistant VM, BlueBubbles, 백업, 알림, 전원·원격 접속 설정 ([운영 안내](docs/homelab.md)) |

## 새 Mac 에서 시작하기

git·Homebrew·Xcode 도구가 없어도 됩니다. 처음 한 번은 아래를 직접 해야 하고, 플레이북이
그 자리에서 기다립니다.

| 언제 | 할 일 |
|---|---|
| 시작 | sudo 암호 입력(매 실행) |
| Tailscale | 메뉴 막대에서 로그인, VPN 구성·시스템 확장 허용 |
| GitHub | 다른 터미널에서 화면에 나온 `gh auth login --web …` 실행 |
| Xcode (dev, 없을 때) | 새로 뜨는 터미널에 Apple 계정 입력 |

서버는 손으로 할 일이 더 있습니다. [운영 안내](docs/homelab.md#처음-한-번-손으로-할-일)를 보세요.

**dev 기기에는 원격 접속 설정이 들어가지 않습니다.** RustDesk 앱은 깔리지만 서비스 설치,
직접 IP 접속, 잠자기 끄기는 해 주지 않습니다. 밖에서 접속하려면 직접 설정합니다.

## 설정 바꾸기

| 바꾸고 싶은 것 | 파일 |
|---|---|
| 기기 추가, 그룹 변경 | `hosts/hosts.yml` |
| 개발 기기의 formula·cask | `roles/packages/defaults/main.yml` |
| 서버의 포트, 내보낼 서비스, 자동 시작 | `group_vars/home_lab/main.yml` |
| 이 기기만의 셸 설정 | `~/.zshrc.local` (Ansible 이 건드리지 않음) |

`~/.zshrc` 는 실행할 때마다 다시 만들어지므로 직접 고치지 않습니다.

## 비밀값

저장소와 플레이북은 비밀번호 금고를 쓰지 않습니다. gh·Tailscale 은 기기마다 브라우저로
로그인하고, SSH 키는 기기마다 새로 만듭니다.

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

## 검사와 버전 올리기

- push·PR 마다 GitHub Actions 가 ansible-lint, 문법 검사, shellcheck, Python 테스트를 돌립니다.
- 손으로 돌리기: `uv run ansible-lint`
- 고정한 버전의 새 버전은 Renovate 가 PR 로 알립니다.

---

[Youngmin Gwon](https://www.github.com/youngmin-gwon) ·
[geerlingguy/mac-dev-playbook](https://github.com/geerlingguy/mac-dev-playbook) 에서 시작했습니다.
