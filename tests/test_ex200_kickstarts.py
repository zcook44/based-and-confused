"""EX200 timed-sit Kickstarts stay off the STIG menu disks and leave vdb alone."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
S1 = (ROOT / "data/ex200-ks/server1.ks").read_text()
S2 = (ROOT / "data/ex200-ks/server2.ks").read_text()
NET = ROOT / "ex200-lab-network.xml"


class Ex200Kickstarts(unittest.TestCase):
    def test_destructive_scope_is_vda_only(self):
        for ks in (S1, S2):
            self.assertIn("ignoredisk --only-use=vda", ks)
            self.assertIn("clearpart --all --initlabel --drives=vda", ks)
            self.assertNotIn("clearpart --all --initlabel --drives=vdb", ks)
            self.assertNotIn("oscap", ks)
            self.assertNotIn("192.168.150.", ks)

    def test_server1_is_exam_workstation(self):
        self.assertIn("rootpw --lock", S1)
        self.assertIn("hostname=station.example.com", S1)
        self.assertIn("qemu-guest-agent", S1)
        self.assertIn("podman", S1)
        self.assertIn("autofs", S1)
        self.assertNotIn("user --name=student", S1)
        self.assertNotIn("vgdata", S1)

    def test_server2_is_helper(self):
        self.assertIn("192.168.50.12", S2)
        self.assertIn("hostname=server2.example.com", S2)
        self.assertIn("user --name=student", S2)
        self.assertIn("/exports/public", S2)
        self.assertIn("nfs-utils", S2)
        self.assertIn("httpd", S2)
        self.assertIn("qemu-guest-agent", S2)
        self.assertIn("createrepo_c", S2)

    def test_network_xml_exists(self):
        text = NET.read_text()
        self.assertIn("<name>ex200-lab</name>", text)
        self.assertIn("192.168.50.1", text)
        self.assertNotIn("<ip>", text.split("<forward")[0])  # domain not nested under ip


if __name__ == "__main__":
    unittest.main()
