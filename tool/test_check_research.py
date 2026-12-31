"""Synthetic evidence directory tests. No network, library or MIDI access."""

from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from check_research import evidence_root, verify


class EvidenceTest(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve() / ".research"
        self.folder = self.root / "probe" / "example"
        self.folder.mkdir(parents=True)
        self.file = self.folder / "panel.syx"
        self.file.write_bytes(b"synthetic data")
        self.hash = sha256(self.file.read_bytes()).hexdigest()
        self.manifest = self.folder / "SHA256SUMS"

    def write(self, *names):
        self.manifest.write_text("".join(f"{self.hash}  {n}\n" for n in names))

    def test_nested_and_project_relative_names(self):
        for name in ("./panel.syx", ".research/probe/example/panel.syx"):
            self.write(name)
            self.assertEqual(verify(self.manifest, self.root), 1)

    def test_default_and_external_research_roots(self):
        project = self.root.parent / "project"
        with patch.dict("os.environ", {}, clear=True):
            self.assertEqual(evidence_root(project), project / ".research")
        for choice in ("../.research", str(self.root), str(project / "../.research")):
            with patch.dict("os.environ", OPENMEISTER_RESEARCH=choice):
                self.assertEqual(evidence_root(project), self.root)

    def test_parent_alias_resolves_but_root_link_stays_visible(self):
        parent = self.root.parent
        alias = parent / "parent-alias"
        alias.symlink_to(parent, target_is_directory=True)
        with patch.dict("os.environ", OPENMEISTER_RESEARCH=str(alias / self.root.name)):
            self.assertEqual(evidence_root(parent), self.root)
        with patch.dict("os.environ", OPENMEISTER_RESEARCH=str(alias)):
            self.assertTrue(evidence_root(parent).is_symlink())

    def test_legacy_manifest_prefix_follows_renamed_evidence_root(self):
        self.write(".research/probe/example/panel.syx")
        moved = self.root.rename(self.root.with_name("private records"))
        manifest = moved / self.manifest.relative_to(self.root)
        self.assertEqual(verify(manifest, moved), 1)
        manifest.write_text(f"{self.hash}  .research/other/panel.syx\n")
        (moved / "other").mkdir()
        (moved / "other/panel.syx").write_bytes(b"synthetic data")
        with self.assertRaises(ValueError):
            verify(manifest, moved)

    def test_tamper_and_duplicates(self):
        self.write("panel.syx", "./panel.syx")
        with self.assertRaises(ValueError):
            verify(self.manifest, self.root)
        self.write("panel.syx")
        self.file.write_bytes(b"changed")
        with self.assertRaises(ValueError):
            verify(self.manifest, self.root)

    def test_blank_malformed_and_escaping_entries(self):
        (self.folder / "linked").symlink_to(self.file)
        for name in ("linked", str(self.file), "../example/panel.syx"):
            self.write(name)
            with self.assertRaises(ValueError):
                verify(self.manifest, self.root)
        for text in ("", "not-a-digest  panel.syx"):
            self.manifest.write_text(text)
            with self.assertRaises(ValueError):
                verify(self.manifest, self.root)

    def test_shared_original_requires_matching_owner(self):
        source = self.root / "manual"
        folder = self.root / "gm36-parameters"
        source.mkdir()
        folder.mkdir()
        (source / "hk-midi.html").write_bytes(self.file.read_bytes())
        self.manifest = folder / "SHA256SUMS"
        self.write("../manual/hk-midi.html")
        owner = source / "SHA256SUMS"
        owner.write_text(f"{self.hash}  different.html\n")
        with self.assertRaises(ValueError):
            verify(self.manifest, self.root)
        owner.write_text(f"{self.hash}  ./hk-midi.html\n")
        self.assertEqual(verify(self.manifest, self.root), 1)


if __name__ == "__main__":
    unittest.main()
