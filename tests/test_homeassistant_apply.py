"""roles/homeassistant_config/files/apply.py 를 가짜 HA 로 시험한다. python3 -m unittest discover tests"""

import importlib.util
import io
import json
import os
import pathlib
import sys
import tempfile
import unittest
from unittest import mock

SCRIPT = pathlib.Path(__file__).parent.parent / "roles/homeassistant_config/files/apply.py"
ORIGINAL = "default_config:\n"


class FakeHomeAssistant:
    """파일을 읽어, check 가 놓치는 고장(BROKEN)과 check 가 잡는 고장(INVALID)을 흉내 낸다."""

    def __init__(self, target):
        self.target = target
        self.reloads = 0
        self.loaded = ""
        self.already_broken = []

    def files(self):
        if not os.path.isdir(self.target):
            return ""
        return "".join(pathlib.Path(self.target, name).read_text() for name in sorted(os.listdir(self.target)))

    def api(self, method, path, body=None):
        if path == "config/core/check_config":
            bad = "INVALID" in self.files()
            return {"result": "invalid" if bad else "valid", "errors": "bad yaml" if bad else None, "warnings": None}
        if path == "services/homeassistant/reload_all":
            self.reloads += 1
            self.loaded = self.files()
            return []
        if path == "config":
            return {"components": ["automation", "template", "light.template"]}
        if path == "states":
            names = self.already_broken + (["new"] if "BROKEN" in self.loaded else [])
            states = [self.state(name, {}) for name in names]
            return states + [self.state("deleted", {"restored": True})]
        raise AssertionError(path)

    @staticmethod
    def state(name, extra):
        attributes = {"id": name, "friendly_name": name, **extra}
        return {"entity_id": "automation." + name, "state": "unavailable", "attributes": attributes}


class ApplyTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        spec = importlib.util.spec_from_file_location("apply", SCRIPT)
        self.apply = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.apply)
        self.config = pathlib.Path(directory.name, "configuration.yaml")
        self.target = pathlib.Path(directory.name, "ansibles")
        self.config.write_text(ORIGINAL)
        self.apply.CONFIG, self.apply.TARGET = str(self.config), str(self.target)
        self.ha = FakeHomeAssistant(str(self.target))
        self.apply.api = self.ha.api

    def run_script(self, action, files):
        output = io.StringIO()
        with (
            mock.patch.object(sys, "argv", ["apply.py", action]),
            mock.patch.object(sys, "stdin", io.StringIO(json.dumps(files))),
            mock.patch.object(sys, "stdout", output),
            mock.patch.object(self.apply.time, "sleep"),
            mock.patch.object(self.apply.signal, "signal"),
        ):
            self.apply.main()
        return json.loads(output.getvalue())

    def snapshot(self):
        files = {path.name: path.read_text() for path in self.target.glob("*")} if self.target.is_dir() else {}
        return self.config.read_text(), files

    def test_plan_changes_nothing(self):
        before = self.snapshot()
        result = self.run_script("plan", {"a.yaml": "automation:\n"})
        self.assertEqual(result["changes"], [str(self.target / "a.yaml"), str(self.config)])
        self.assertEqual(self.snapshot(), before)
        self.assertEqual(self.ha.reloads, 0)

    def test_second_run_changes_nothing(self):
        self.run_script("apply", {"a.yaml": "automation:\n"})
        self.assertEqual(self.snapshot(), (self.apply.BLOCK + "\n" + ORIGINAL, {"a.yaml": "automation:\n"}))
        self.assertEqual(self.run_script("apply", {"a.yaml": "automation:\n"})["changes"], [])
        self.assertEqual(self.ha.reloads, 1)

    def test_file_missing_from_repository_is_removed(self):
        self.run_script("apply", {"a.yaml": "automation:\n", "b.yaml": "automation:\n"})
        self.run_script("apply", {"a.yaml": "automation:\n"})
        self.assertEqual(list(self.snapshot()[1]), ["a.yaml"])

    def test_invalid_configuration_is_rolled_back(self):
        self.run_script("apply", {"a.yaml": "automation:\n"})
        before = self.snapshot()
        with self.assertRaisesRegex(SystemExit, "bad yaml"):
            self.run_script("apply", {"a.yaml": "INVALID", "b.yaml": "automation:\n"})
        self.assertEqual(self.snapshot(), before)
        self.assertEqual(self.ha.reloads, 1)

    def test_automation_that_does_not_load_is_rolled_back(self):
        self.run_script("apply", {"a.yaml": "automation:\n"})
        before = self.snapshot()
        with self.assertRaisesRegex(SystemExit, "불러오지 못한 자동화: new"):
            self.run_script("apply", {"a.yaml": "BROKEN"})
        self.assertEqual(self.snapshot(), before)
        self.assertNotIn("BROKEN", self.ha.loaded)

    def test_automation_broken_before_does_not_block(self):
        self.ha.already_broken = ["old"]
        self.assertEqual(self.run_script("apply", {"a.yaml": "automation:\n"})["broken"], ["old"])

    def test_existing_homeassistant_section_is_left_alone(self):
        self.config.write_text("homeassistant:\n  name: Home\n")
        before = self.snapshot()
        with self.assertRaisesRegex(SystemExit, "이미 있습니다"):
            self.run_script("apply", {"a.yaml": "automation:\n"})
        self.assertEqual(self.snapshot(), before)

    def test_feature_that_needs_a_restart_is_reported(self):
        files = {"a.yaml": "automation:\ntemplate:\nlight:\n  - platform: group\n"}
        self.assertEqual(self.run_script("plan", files)["restart"], ["group"])


if __name__ == "__main__":
    unittest.main()
