"""EX200 lab launcher dry-run does not write disks."""
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "ex200-lab.sh"


class Ex200LabScript(unittest.TestCase):
    def run_lab(self, *args, existing=""):
        with tempfile.TemporaryDirectory() as d:
            root = pathlib.Path(d)
            bin_dir = root / "bin"
            bin_dir.mkdir()
            virsh = bin_dir / "virsh"
            virsh.write_text(
                """#!/bin/bash
if [[ "$1" == -c ]]; then shift 2; fi
case "$1" in
  net-info) printf 'Active: yes\\n' ;;
  dominfo) [[ "$2" == "$LAB_TEST_EXISTING" ]] ;;
  domstate) echo 'shut off' ;;
  start|shutdown) printf '%s %s\\n' "$1" "$2" >> "$LAB_TEST_LOG" ;;
  *) echo "unexpected virsh: $*" >&2; exit 97 ;;
esac
"""
            )
            virsh.chmod(0o755)
            validate = bin_dir / "virt-xml-validate"
            validate.write_text("#!/bin/sh\nexit 0\n")
            validate.chmod(0o755)
            env = os.environ.copy()
            env.update(
                PATH=str(bin_dir) + os.pathsep + env["PATH"],
                EX200_VM_DIR=str(root / "vms"),
                EX200_ISO=str(root / "fake.iso"),
                LAB_TEST_EXISTING=existing,
                LAB_TEST_LOG=str(root / "calls"),
            )
            (root / "fake.iso").write_bytes(b"iso")
            result = subprocess.run(
                ["bash", str(SCRIPT), *args],
                env=env,
                cwd=ROOT,
                capture_output=True,
                text=True,
            )
            created = list((root / "vms").rglob("*")) if (root / "vms").exists() else []
            return result, created

    def test_usage_exit_2(self):
        result, created = self.run_lab()
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertEqual(created, [])

    def test_productmd_treeinfo_version_with_spaces(self):
        sys.path.insert(0, str(ROOT))
        from lab import inspect_treeinfo

        inspect_treeinfo(
            "[general]\nfamily = Red Hat Enterprise Linux\nversion = 10.2\n"
            "variants = AppStream,BaseOS\n[variant-AppStream]\nrepository = AppStream\n"
            "[variant-BaseOS]\nrepository = BaseOS\n",
            "10",
        )

    def test_dry_run_up_prints_two_installs_without_writes(self):
        result, created = self.run_lab("--dry-run", "up")
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        self.assertEqual(result.stdout.count("/usr/sbin/virt-install"), 2)
        self.assertIn("--name ex200-server2", result.stdout)
        self.assertIn("--name ex200-server1", result.stdout)
        self.assertIn("ex200-server1-vdb.qcow2", result.stdout)
        self.assertIn("network=ex200-lab", result.stdout)
        self.assertIn("inst.ks=file:/server1.ks", result.stdout)
        self.assertIn("inst.ks=file:/server2.ks", result.stdout)
        self.assertNotIn("rhel10-node1", result.stdout)
        self.assertEqual(created, [])


class Ex200GradeScoring(unittest.TestCase):
    def test_points_sum_to_300(self):
        import importlib.util

        path = ROOT / "scripts" / "ex200-grade.py"
        spec = importlib.util.spec_from_file_location("ex200_grade", path)
        assert spec is not None and spec.loader is not None
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        self.assertEqual(sum(p for p, _, _ in mod.CHECKS), 275)
        self.assertEqual(len(mod.CHECKS), 20)
        self.assertEqual(mod.PASS, 193)


if __name__ == "__main__":
    unittest.main()
