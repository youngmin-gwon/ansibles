# -*- coding: utf-8 -*-
#
# 이름 하나로 비밀값을 찾아 주는 lookup.
#
# 왜 역할(role)이나 공용 태스크 파일이 아니라 lookup 인가:
#   - 비밀값이 필요한 곳은 대개 역할의 defaults 한 줄이다. lookup 은 거기에 그대로
#     들어가고, 값이 실제로 쓰일 때만 평가된다(지연 평가). 그래서 비밀값이 필요 없는
#     플레이북이나 태그만 돌릴 때는 bw 를 아예 부르지 않는다.
#   - --extra-vars 로 값을 넘기면 defaults 가 통째로 가려지므로 lookup 은 호출조차
#     되지 않는다. "extra vars 가 가장 먼저" 라는 순서를 따로 구현할 필요가 없다.
#   - 태스크로 풀면 set_fact 우선순위, include_role 변수 노출 범위, 태스크마다 붙여야
#     하는 no_log 를 역할마다 신경 써야 한다. 함수 하나면 그런 결합이 없다.
#
# 찾는 순서(기본값: env, bitwarden, file — 처음 찾은 값을 쓴다):
#   env       ANSIBLES_SECRET_<이름 대문자>  예) ANSIBLES_SECRET_VAULTWARDEN_ADMIN_TOKEN
#   bitwarden bw CLI 가 설치돼 있고 잠금 해제돼 있을 때만(Vaultwarden 도 같은 bw 로 읽는다).
#             기본 항목 이름은 "ansibles", 그 안의 사용자 지정 필드 이름이 비밀 이름이다.
#             세션 키는 변수 secret_bw_session → 환경 변수 BW_SESSION 순으로 찾는다.
#             플레이북은 금고를 열지 않는다. 쓰려면 실행 전에 직접 연다:
#               export BW_SESSION="$(bw unlock --raw)"
#             세션 키를 키체인 같은 곳에 남기지 않는 것은 일부러다(README 의 비밀값).
#   file      ~/.config/ansibles/secrets.yml 의 최상위 키.
#
# 특정 비밀번호 관리자를 필수로 만들지 않는다(README 참고). bw 가 없거나 잠겨 있으면
# 조용히 다음 공급자로 넘어가고, 정말 필요한 값(required=true)을 끝내 못 찾았을 때만
# 어디를 찾아봤는지 적어서 실패한다.
from __future__ import annotations

DOCUMENTATION = r"""
name: secret
short_description: Resolve a named secret from env, Bitwarden or a local file
description:
  - Returns the first value found for each term, trying providers in order.
  - Values are never written to disk or logged by this plugin.
options:
  _terms:
    description: Secret names, e.g. V(vaultwarden_admin_token).
    required: true
  providers:
    description: Provider order. Any of V(env), V(bitwarden), V(file).
    type: list
    elements: str
    default: [env, bitwarden, file]
    env:
      - name: ANSIBLES_SECRET_PROVIDERS
    vars:
      - name: secret_providers
  bitwarden_item:
    description: Bitwarden item whose custom fields hold the secrets.
    type: str
    default: ansibles
    env:
      - name: ANSIBLES_SECRET_BITWARDEN_ITEM
    vars:
      - name: secret_bitwarden_item
  bitwarden_session:
    description:
      - Session key passed to C(bw) as E(BW_SESSION).
      - Unlock the vault yourself before the run, e.g. C(export BW_SESSION="$(bw unlock --raw)").
    type: str
    env:
      - name: BW_SESSION
    vars:
      - name: secret_bw_session
  field:
    description:
      - Field to read in the Bitwarden item. Defaults to the secret name.
      - Custom fields are checked first, then login fields such as V(password).
    type: str
  file:
    description: YAML mapping of secret name to value.
    type: path
    default: ~/.config/ansibles/secrets.yml
    env:
      - name: ANSIBLES_SECRETS_FILE
    vars:
      - name: secret_file
  required:
    description: Fail when no provider has the secret.
    type: bool
    default: false
  default:
    description: Value returned when the secret is missing and O(required=false).
    type: str
    default: ""
"""

EXAMPLES = r"""
# 역할 defaults 에서. 없으면 빈 문자열이 되어 기능이 꺼진다.
vaultwarden_admin_token: "{{ lookup('secret', 'vaultwarden_admin_token') }}"

# 반드시 있어야 하는 값. 못 찾으면 어디를 봤는지와 함께 실패한다.
some_api_key: "{{ lookup('secret', 'some_api_key', required=true) }}"

# 이미 있는 Bitwarden 로그인 항목의 비밀번호를 그대로 쓰기.
foo_password: "{{ lookup('secret', 'foo_password', bitwarden_item='foo', field='password') }}"
"""

RETURN = r"""
_raw:
  description: One value per term.
  type: list
  elements: str
"""

import json
import os
import shutil
import stat
import subprocess

from ansible.errors import AnsibleError
from ansible.module_utils.common.text.converters import to_text
from ansible.plugins.lookup import LookupBase
from ansible.utils.display import Display

import yaml

display = Display()

_PROVIDERS = ("env", "bitwarden", "file")

# 같은 프로세스 안에서 bw 를 반복 호출하지 않기 위한 메모리 캐시.
# bw 는 Node 로 돌아 호출마다 1초 안팎이 걸린다. 디스크에는 절대 남기지 않는다.
#
# 상태는 세션 키마다 따로 기억한다. 같은 실행 안에서 세션 키가 바뀌면(변수로 새로 넘기면)
# 상태를 하나만 기억할 때 끝까지 "잠김" 으로 남는다.
_bw_status = {}
_bw_items = {}
_warned = set()


def _warn_once(key, msg):
    if key not in _warned:
        _warned.add(key)
        display.warning(msg)


def _from_env(name):
    return os.environ.get("ANSIBLES_SECRET_" + name.upper()) or None


def _bw(args, session):
    env = dict(os.environ)
    # 세션 키는 명령줄이 아니라 환경 변수로만 넘긴다. 명령줄은 ps 로 누구나 본다.
    if session:
        env["BW_SESSION"] = session
    # 잠겨 있거나 로그인 전이면 bw 가 터미널에 암호를 묻고 멈출 수 있다. 여기에는 대답할
    # 사람이 없으므로 묻지 말고 바로 실패하게 한다.
    env["BW_NOINTERACTION"] = "true"
    proc = subprocess.run(
        ["bw"] + args, capture_output=True, stdin=subprocess.DEVNULL, env=env, check=False
    )
    return proc.returncode, to_text(proc.stdout), to_text(proc.stderr)


def _bw_unlocked(session):
    """bw 가 없거나 로그인/잠금 해제가 안 돼 있으면 False. 이 경우는 오류가 아니다."""
    if session not in _bw_status:
        if shutil.which("bw") is None:
            _bw_status[session] = "missing"
        else:
            rc, out, _ = _bw(["status"], session)
            try:
                _bw_status[session] = json.loads(out).get("status", "unknown") if rc == 0 else "unknown"
            except ValueError:
                _bw_status[session] = "unknown"
    status = _bw_status[session]
    if status not in ("missing", "unlocked"):
        # 설치는 돼 있는데 잠겨 있으면, 사용자는 값이 Bitwarden 에서 올 거라 기대했을
        # 가능성이 높다. 조용히 넘어가면 관리자 페이지가 왜 꺼졌는지 알기 어렵다.
        _warn_once(
            "bw-" + status,
            "bw is installed but the vault is %s; skipping Bitwarden. "
            "Run the bitwarden role (it asks only what it needs), or "
            "export BW_SESSION=\"$(bw unlock --raw)\"" % status,
        )
    return status == "unlocked"


def _bw_item(item_name, session):
    if item_name not in _bw_items:
        # bw get item 은 이름이 여러 항목과 부분 일치하면 실패한다. 목록을 받아
        # 정확히 같은 이름만 고른다.
        rc, out, err = _bw(["list", "items", "--search", item_name], session)
        if rc != 0:
            raise AnsibleError("bw list items failed: %s" % err.strip())
        matches = [i for i in json.loads(out) if i.get("name") == item_name]
        if len(matches) > 1:
            raise AnsibleError(
                "Bitwarden has %d items named '%s'; keep exactly one." % (len(matches), item_name)
            )
        _bw_items[item_name] = matches[0] if matches else None
    return _bw_items[item_name]


def _from_bitwarden(name, item_name, field, session):
    if not _bw_unlocked(session):
        return None
    item = _bw_item(item_name, session)
    if item is None:
        return None
    for custom in item.get("fields") or []:
        if custom.get("name") == field and custom.get("value"):
            return custom["value"]
    login = item.get("login") or {}
    return login.get(field) or None


def _from_file(name, path):
    path = os.path.expanduser(path)
    if not os.path.isfile(path):
        return None
    mode = os.stat(path).st_mode
    if mode & (stat.S_IRWXG | stat.S_IRWXO):
        _warn_once(path, "%s is readable by other users; run: chmod 600 %s" % (path, path))
    with open(path, "rb") as f:
        data = yaml.safe_load(f) or {}
    if not isinstance(data, dict):
        raise AnsibleError("%s must be a YAML mapping of secret name to value." % path)
    value = data.get(name)
    return to_text(value) if value not in (None, "") else None


class LookupModule(LookupBase):
    def run(self, terms, variables=None, **kwargs):
        self.set_options(var_options=variables, direct=kwargs)
        providers = self.get_option("providers")
        unknown = [p for p in providers if p not in _PROVIDERS]
        if unknown:
            raise AnsibleError("Unknown secret providers %s; use %s" % (unknown, list(_PROVIDERS)))

        results = []
        for name in terms:
            value = None
            for provider in providers:
                if provider == "env":
                    value = _from_env(name)
                elif provider == "bitwarden":
                    value = _from_bitwarden(
                        name,
                        self.get_option("bitwarden_item"),
                        self.get_option("field") or name,
                        self.get_option("bitwarden_session") or None,
                    )
                elif provider == "file":
                    value = _from_file(name, self.get_option("file"))
                if value:
                    # 어디서 왔는지만 남기고 값은 남기지 않는다.
                    display.vvv("secret %s: found via %s" % (name, provider))
                    break
            if not value:
                if self.get_option("required"):
                    raise AnsibleError(
                        "Secret '%s' not found. Tried %s: env ANSIBLES_SECRET_%s, "
                        "Bitwarden item '%s' field '%s', file %s. "
                        "Or pass it with --extra-vars"
                        % (
                            name,
                            ", ".join(providers),
                            name.upper(),
                            self.get_option("bitwarden_item"),
                            self.get_option("field") or name,
                            self.get_option("file"),
                        )
                    )
                value = self.get_option("default")
            results.append(value)
        return results
