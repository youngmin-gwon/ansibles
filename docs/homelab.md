# 홈랩 서버 운영 안내

화면 없이 도는 Mac mini 를 위한 안내입니다. 설치 명령은 [README](../README.md)에 있습니다.

## 처음 한 번 손으로 할 일

1. 자동 로그인 켜기: 시스템 설정 > 사용자 및 그룹 (FileVault 는 꺼져 있어야 합니다)
2. RustDesk 에 손쉬운 사용·화면 기록 권한 주기
3. macOS 가 "UTM 제어" 허용 창을 띄우면 허용 (놓쳤으면 개인정보 보호 및 보안 > 자동화)
4. BlueBubbles 초기 설정. 자동 시작은 "Do Not Auto Start" 로 두고, 끝난 뒤 다시 실행
5. Home Assistant 백업 설정 (아래 "Home Assistant 자동화 적용과 복원")
6. 비밀값 파일 만들기 (README 의 "비밀값")

## 무엇이 도는가

| 하는 일 | 언제 | 비고 |
|---|---|---|
| colima·HA VM·BlueBubbles 켜기 | 로그인 때, 5분마다 확인 | `autostart_items` 로 관리 |
| Vaultwarden 백업 | 매일 04:30 | iCloud Drive `Backups/Vaultwarden`, 30개 |
| Vaultwarden 업데이트 | 매일 05:30 | 실패하면 되돌림 |
| Home Assistant 백업 | 매일 06:00 | iCloud Drive `Backups/HomeAssistant`, 14개 |
| Homebrew formula 업데이트 | 월요일 05:00 | 앱(cask)은 알리기만 함 |
| heartbeat | 5분마다 | healthchecks.io |

- 원격 접속은 RustDesk 만 씁니다. sshd 는 끕니다.
- 서비스는 `tailscale serve` 로 tailnet 안에서만 엽니다. BlueBubbles 를 쓰는 폰에는 Tailscale 이 켜져 있어야 합니다.
- macOS 업데이트는 자동 설치하지 않습니다. 기계 앞에 있을 때 직접 합니다.
- 로그: `~/Library/Logs/` 아래 `autostart`, `vaultwarden-backup`, `vaultwarden-update`,
  `homeassistant-backup`, `homebrew-upgrade`, `heartbeat`

## 서비스 더하기

`group_vars/home_lab/main.yml` 에 항목을 더합니다.

```yaml
tailscale_serve:
  - name: some-service
    port: 8443                      # https://<기계>.<tailnet>.ts.net:8443
    proxy: http://localhost:5000    # http:// 부터 적습니다

autostart_items:
  - name: some-app
    kind: app                       # app | utm_vm
    app: Some App
    cask: some-app                  # 선택
    interval: 300                   # 선택
```

- serve 항목을 지워도 열린 것은 닫히지 않습니다. `./bootstrap -K --tags tailscale -e tailscale_serve_prune=true` 로 닫습니다.
- autostart 항목은 `state: absent` 로 한 번 실행한 뒤 지웁니다.

## 외부 heartbeat

`notify` 의 알림은 이 서버의 HA 를 거치므로 서버나 HA 가 죽으면 함께 죽습니다. 그래서 바깥에서 봅니다.

1. healthchecks.io 에 check 5개를 만듭니다(주기 5분, 유예 15분). slug 는 `server`, `homeassistant`,
   `vaultwarden`, `bluebubbles`, `backups` 입니다. `backups` 는 두 백업의 최신 파일이 모두 50시간 안일 때만 신호를 보냅니다.
2. 프로젝트 설정의 ping key 를 `~/.config/ansibles/secrets.yml` 에 `healthchecks_ping_key` 로 넣고 다시 실행합니다.
   키가 없으면 이 기능만 꺼집니다.

저쪽에는 공인 IP, 신호 시각, check 이름이 보입니다. 본문은 보내지 않습니다. 끄려면 `heartbeat_enabled: false`
로 한 번 돌리고, healthchecks.io 의 check 도 멈춥니다(그러지 않으면 끊겼다고 알립니다).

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

## Vaultwarden 자동 업데이트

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

## Vaultwarden 백업 암호화 키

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

## Vaultwarden 복원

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

## Home Assistant 자동화 적용과 복원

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

## HA VM 콘솔 (네트워크가 끊겼을 때)

VM 은 화면 없이 돌고 시리얼 포트 하나만 pty 로 열려 있습니다. 장치 경로는 VM 을 켤 때마다 바뀝니다.

```sh
osascript roles/utm/files/utm.applescript state Homeassistant   # pty_addresses=/dev/ttysNNN
screen /dev/ttysNNN    # 나가기: Ctrl-A 후 K
```

화면이 다시 필요하면 UTM 에서 Display 를 더하고 `group_vars/home_lab/main.yml` 의 `headless` 를
`false` 로 바꿉니다(그대로 두면 다음 실행이 다시 지웁니다).
