#!/bin/sh
# ssh-add 가 SSH_ASKPASS 로 부르는 도우미. 암호를 명령줄 인자로 넘기면 ps 에 보이므로,
# 환경 변수로만 받아 표준 출력으로 돌려준다. 그 변수는 태스크가 표준 입력으로 받은 암호를
# ssh-add 를 띄우는 셸에서 넣는다(tasks/device_key.yml).
printf '%s\n' "${GITHUB_SSH_KEY_PASSPHRASE:-}"
