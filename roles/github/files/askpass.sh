#!/bin/sh
# ssh-add 가 SSH_ASKPASS 로 부르는 도우미. 암호를 명령줄 인자로 넘기면 ps 에 보이므로,
# 태스크의 환경 변수로만 받아 표준 출력으로 돌려준다.
printf '%s\n' "${GITHUB_SSH_KEY_PASSPHRASE:-}"
