"""Host-only package lifecycle using a disposable database/root, inert file only."""
import pathlib
import subprocess
import tempfile
import unittest

PACKAGE="swapfix-host-lifecycle-fixture"
PAYLOAD="usr/share/doc/swapfix-host-lifecycle-fixture/README.txt"

class Lifecycle(unittest.TestCase):
    def test_install_upgrade_remove(self):
        with tempfile.TemporaryDirectory(prefix="swapfix-dpkg-lab-") as tmp:
            root=pathlib.Path(tmp)
            dest=root/"isolated"
            db=dest/"var/lib/dpkg"
            db.mkdir(parents=True)
            (db/"status").touch()
            other=dest/"unrelated.txt"
            other.write_text("preserve")
            def build(version):
                stage=root/("build-"+version)
                ctrl=stage/"DEBIAN"
                ctrl.mkdir(parents=True)
                (ctrl/"control").write_text(f"Package: {PACKAGE}\nVersion: {version}\nArchitecture: all\nMaintainer: Lab <lab@example.invalid>\nDescription: Inert host lifecycle fixture\n")
                file=stage/PAYLOAD
                file.parent.mkdir(parents=True)
                file.write_text("fixture "+version)
                deb=root/(version+".deb")
                subprocess.run(["dpkg-deb","--root-owner-group","--build",str(stage),str(deb)],check=True,capture_output=True)
                return deb
            def dpkg(*args):
                return subprocess.run(["dpkg","--root="+str(dest),"--admindir="+str(db),
                    "--log="+str(root/"dpkg.log"),"--force-not-root",*args],check=True,capture_output=True,text=True)
            def status():
                return subprocess.run(["dpkg-query","--admindir="+str(db),"-W","-f="+chr(36)+"{Status} "+chr(36)+"{Version}",PACKAGE],
                                      capture_output=True,text=True)
            dpkg("--install",str(build("1.0")))
            self.assertEqual((dest/PAYLOAD).read_text(),"fixture 1.0")
            self.assertEqual(status().stdout,"install ok installed 1.0")
            dpkg("--install",str(build("1.1")))
            self.assertEqual((dest/PAYLOAD).read_text(),"fixture 1.1")
            self.assertEqual(status().stdout,"install ok installed 1.1")
            dpkg("--purge",PACKAGE)
            self.assertFalse((dest/PAYLOAD).exists())
            self.assertNotEqual(status().returncode,0)
            self.assertEqual(other.read_text(),"preserve")

if __name__=="__main__":
    unittest.main(verbosity=2)
