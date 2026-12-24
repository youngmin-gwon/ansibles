"""HA 의 SSH 앱 안에서 root 로 돈다. 표준 입력으로 {"파일 이름": "내용"} 을 받는다.

plan   무엇이 다른지만 JSON 으로 알린다. 아무것도 바꾸지 않는다.
apply  파일을 맞추고 HA 에 설정을 검사시킨다. 틀리면 되돌리고 1 로 끝난다. 맞으면 다시 불러온다.
"""

import json
import os
import re
import signal
import sys
import time
import urllib.request

CONFIG = "/config/configuration.yaml"
# 이 폴더는 통째로 이 역할의 것이다. 여기 있고 저장소에 없는 yaml 은 지운다.
TARGET = "/config/ansibles"
BLOCK = (
    "# BEGIN ansibles (roles/homeassistant_config)\n"
    "homeassistant:\n"
    "  packages: !include_dir_named ansibles\n"
    "# END ansibles\n"
)


def api(method, path, body=None):
    with open("/run/s6/container_environment/SUPERVISOR_TOKEN", encoding="utf-8") as file:
        token = file.read().strip()
    request = urllib.request.Request(
        "http://supervisor/core/api/" + path,
        method=method,
        data=None if body is None else json.dumps(body).encode(),
        headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"},
    )
    with urllib.request.urlopen(request, timeout=120) as response:
        return json.load(response)


def read(path):
    try:
        with open(path, encoding="utf-8") as file:
            return file.read()
    except FileNotFoundError:
        return None


def write(path, content):
    if content is None:
        if os.path.exists(path):
            os.unlink(path)
        return
    os.makedirs(os.path.dirname(path), exist_ok=True)
    temporary = path + ".ansibles-new"
    with open(temporary, "w", encoding="utf-8") as file:
        file.write(content)
    os.chmod(temporary, 0o644)
    os.replace(temporary, path)


def broken_automations():
    """불러오지 못한 자동화의 id 와 이름."""
    return {
        state["attributes"].get("id", state["entity_id"]): state["attributes"].get("friendly_name", state["entity_id"])
        for state in api("GET", "states")
        if state["entity_id"].startswith("automation.") and state["state"] == "unavailable"
        # restored 는 이미 지운 자동화가 등록부에 남긴 껍데기다. 고장이 아니다.
        and not state["attributes"].get("restored")
    }


def reload():
    api("POST", "services/homeassistant/reload_all", {})
    time.sleep(3)


def not_loaded(files):
    """설정에는 있는데 HA 가 아직 켜지 않은 기능. 처음 쓰는 기능은 다시 불러오기로 켜지지 않는다."""
    text = "\n".join(files)
    used = set(re.findall(r"^([a-z_]+):", text, re.M)) | set(re.findall(r"^ *- platform: *([a-z_]+)", text, re.M))
    loaded = {part for name in api("GET", "config")["components"] for part in name.split(".")}
    return sorted(used - {"homeassistant"} - loaded)


def main():
    wanted = {os.path.join(TARGET, name): text for name, text in json.load(sys.stdin).items()}
    config = read(CONFIG)
    if config is None:
        sys.exit(CONFIG + " 이 없습니다.")
    if BLOCK not in config:
        if re.search(r"^homeassistant:", config, re.M):
            sys.exit(CONFIG + " 에 homeassistant: 가 이미 있습니다. packages 를 손으로 합쳐 주세요.")
        wanted[CONFIG] = BLOCK + "\n" + config
    if os.path.isdir(TARGET):
        for name in os.listdir(TARGET):
            if name.endswith(".yaml"):
                wanted.setdefault(os.path.join(TARGET, name), None)

    before = {path: read(path) for path in wanted}
    changes = {path: text for path, text in wanted.items() if before[path] != text}
    restart = not_loaded(text for path, text in wanted.items() if text and path != CONFIG)
    if sys.argv[1] == "plan" or not changes:
        json.dump({"changes": sorted(changes), "restart": restart}, sys.stdout)
        return

    # SSH 가 끊겨도 반쯤 바뀐 채로 두지 않는다.
    signal.signal(signal.SIGHUP, signal.SIG_IGN)
    broken_before = broken_automations()
    reloaded = False
    try:
        for path, text in changes.items():
            write(path, text)
        result = api("POST", "config/core/check_config")
        problems = [str(p) for p in (result.get("errors"), result.get("warnings")) if p]
        if result.get("result") != "valid" or problems:
            raise ValueError("\n".join(problems) or str(result))
        # 위의 검사는 자동화의 내용이 틀린 것과 없는 기기를 가리키는 것을 놓친다. 불러 보면
        # 그런 자동화만 unavailable 로 남는다. 원래 그랬던 것은 이번 변경 탓이 아니다.
        reloaded = True
        reload()
        broken = broken_automations()
        new = [name for key, name in broken.items() if key not in broken_before]
        if new:
            raise ValueError("불러오지 못한 자동화: " + ", ".join(new))
    except BaseException as error:
        for path in changes:
            write(path, before[path])
        if reloaded:
            reload()
        sys.exit("HA 가 새 설정을 받아들이지 않아 되돌렸습니다.\n" + str(error))

    json.dump({"changes": sorted(changes), "broken": sorted(broken.values())}, sys.stdout)


if __name__ == "__main__":
    main()
