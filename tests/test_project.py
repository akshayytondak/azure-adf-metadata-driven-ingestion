"""Offline checks: no Azure account needed. Run with: python -m unittest discover tests"""
import json, pathlib, re, unittest
ROOT = pathlib.Path(__file__).parent.parent

class Project(unittest.TestCase):
    def setUp(self):
        self.sources = json.loads((ROOT / "config/sources.json").read_text())
        self.pipeline = json.loads((ROOT / "adf/pl_ingest_from_metadata.json").read_text())

    def test_sources_are_complete_and_unique(self):
        names = [s["name"] for s in self.sources]
        self.assertEqual(len(names), len(set(names)))
        for s in self.sources:
            self.assertLessEqual({"name", "enabled", "relative_url", "min_rows", "translator"}, set(s))
            self.assertRegex(s["name"], r"^[a-z0-9_]+$")

    def test_email_is_not_mapped_to_silver(self):
        for s in self.sources:
            sinks = [m["sink"]["name"] for m in s["translator"]["mappings"]]
            self.assertNotIn("Email", sinks)
            self.assertNotIn(5, [m["source"]["ordinal"] for m in s["translator"]["mappings"]])

    def test_source_and_sink_types_match(self):
        # For CSV to Parquet, the column type is taken from the SOURCE side of the mapping.
        for s in self.sources:
            for m in s["translator"]["mappings"]:
                self.assertEqual(m["source"]["type"], m["sink"]["type"])

    def test_pipeline_datasets_exist_in_bicep(self):
        bicep = (ROOT / "infra/main.bicep").read_text()
        used = set(re.findall(r'"referenceName": "(ds_\w+)"', json.dumps(self.pipeline)))
        self.assertTrue(used)
        for name in used:
            self.assertIn(f"name: '{name}'", bicep)

if __name__ == "__main__":
    unittest.main()
