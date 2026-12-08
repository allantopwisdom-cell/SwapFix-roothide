"""Create and inspect inert synthetic archives only. Never install or execute them."""
import json
import pathlib
import subprocess
import tempfile
import unittest
from package_contract import FIELDS, CONTENTS, PAYLOAD, validate

class Contract(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = pathlib.Path(self.tmp.name)
        self.root = self.dir / "root"
        self.control = self.root / "DEBIAN"
        self.control.mkdir(parents=True)
        self.payload = self.root / PAYLOAD
        self.payload.parent.mkdir(parents=True)
        self.payload.write_bytes(CONTENTS)
        self.payload.chmod(0o644)
        self.fields = dict(FIELDS)

    def build(self):
        (self.control / "control").write_text("".join(f"{k}: {v}\n" for k,v in self.fields.items()))
        dest = self.dir / "fixture.deb"
        subprocess.run(["dpkg-deb","--root-owner-group","--build",str(self.root),str(dest)],
                       check=True, capture_output=True)
        return dest

    def reject(self):
        with self.assertRaises(ValueError):
            validate(self.build())

    def test_valid(self):
        r = validate(self.build())
        self.assertTrue(r["fixtureOnly"])
        self.assertFalse(r["automaticService"] or r["deviceDeploymentVerified"])
        print(json.dumps(r, sort_keys=True))

    def test_legacy_package_collision(self):
        self.fields["Package"] = "com.gavin.swapfix"
        self.reject()

    def test_diagnostic_package_collision(self):
        self.fields["Package"] = "com.swapfix.nativeprobe"
        self.reject()

    def test_python_dependency(self):
        self.fields["Depends"] += ", python3"
        self.reject()

    def test_replace_relationship(self):
        self.fields["Replaces"] = "com.gavin.swapfix"
        self.reject()

    def test_script(self):
        script = self.control / "postinst"
        script.write_text("#!/bin/sh\n# inert fixture; never executed\nexit 0\n")
        script.chmod(0o755)
        self.reject()

    def test_extra_service_payload(self):
        extra = self.root / "Library/LaunchDaemons/fixture.txt"
        extra.parent.mkdir(parents=True)
        extra.write_text("inert test marker")
        self.reject()

    def test_executable_payload(self):
        self.payload.chmod(0o755)
        self.reject()

    def test_symlink_payload(self):
        self.payload.unlink()
        self.payload.symlink_to("missing.txt")
        self.reject()

    def test_changed_content(self):
        self.payload.write_text("unexpected content")
        self.reject()

    def test_extra_control_file(self):
        (self.control / "extra").write_text("inert marker")
        self.reject()

    def test_isolated_extract_and_cleanup(self):
        deb = self.build()
        validate(deb)
        staging = self.dir / "stage"
        staging.mkdir()
        other = staging / "unrelated.txt"
        other.write_text("preserve")
        subprocess.run(["dpkg-deb","-x",str(deb),str(staging)],check=True)
        owned = staging / PAYLOAD
        self.assertEqual(owned.read_bytes(), CONTENTS)
        owned.unlink()
        self.assertFalse(owned.exists())
        self.assertEqual(other.read_text(), "preserve")

if __name__ == "__main__":
    unittest.main(verbosity=2)
