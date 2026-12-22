"""Tests for bundle-schema-refs.py, with the referenced documents served from memory."""

import importlib.util
import json
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).resolve().parent.parent / "bundle-schema-refs.py"

spec = importlib.util.spec_from_file_location("bundle_schema_refs", SCRIPT)
bundle_schema_refs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bundle_schema_refs)

KUBE = "https://example.invalid/_definitions.json"
ROUTE = "https://example.invalid/route_v1.json"

DOCUMENTS = {
    KUBE: {
        "definitions": {
            "Pod": {
                "description": "A pod.",
                "properties": {
                    "description": {"description": "Named like the keyword.", "type": "string"},
                    "volume": {"$ref": "#/definitions/Volume"},
                },
            },
            "Volume": {"type": "object"},
            "Tree": {"properties": {"child": {"$ref": "#/definitions/Tree"}}},
            "Unused": {"type": "string"},
        }
    },
    ROUTE: {"properties": {"rules": {"items": {"type": "object"}}}},
}


def property_schema(reference: str) -> dict:
    return {"properties": {"value": {"$ref": reference, "description": "Kept.", "required": []}}}


class BundleTest(unittest.TestCase):
    def setUp(self) -> None:
        patcher = mock.patch.object(bundle_schema_refs, "fetch", DOCUMENTS.__getitem__)
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_bundles_the_target_and_what_it_refers_to(self) -> None:
        result, count = bundle_schema_refs.bundle(property_schema(f"{KUBE}#/definitions/Pod"))
        self.assertEqual(count, 2)
        self.assertEqual(
            result["properties"]["value"],
            {"$ref": "#/definitions/Pod", "description": "Kept.", "required": []},
        )
        self.assertEqual(
            result["definitions"],
            {
                "Pod": {
                    "properties": {
                        "description": {"type": "string"},
                        "volume": {"$ref": "#/definitions/Volume"},
                    }
                },
                "Volume": {"type": "object"},
            },
        )

    def test_a_definition_may_refer_to_itself(self) -> None:
        result, _ = bundle_schema_refs.bundle(property_schema(f"{KUBE}#/definitions/Tree"))
        self.assertEqual(
            result["definitions"]["Tree"], {"properties": {"child": {"$ref": "#/definitions/Tree"}}}
        )

    def test_names_a_target_outside_definitions_after_its_document(self) -> None:
        result, _ = bundle_schema_refs.bundle(property_schema(f"{ROUTE}#/properties/rules/items"))
        self.assertEqual(result["definitions"], {"route_v1.rules.items": {"type": "object"}})

    def test_leaves_a_self_contained_schema_alone(self) -> None:
        schema = {**property_schema("#/definitions/Own"), "definitions": {"Own": {"type": "null"}}}
        self.assertEqual(bundle_schema_refs.bundle(schema), (schema, 0))

    def test_running_twice_changes_nothing(self) -> None:
        once, _ = bundle_schema_refs.bundle(property_schema(f"{KUBE}#/definitions/Pod"))
        self.assertEqual(bundle_schema_refs.bundle(once), (once, 0))

    def test_a_missing_target_fails(self) -> None:
        with self.assertRaises(SystemExit):
            bundle_schema_refs.bundle(property_schema(f"{KUBE}#/definitions/Missing"))

    def test_output_escapes_like_helm_schema(self) -> None:
        text = bundle_schema_refs.dump({"title": "<a & b> \u00e9"})
        self.assertEqual(text, '{\n  "title": "\\u003ca \\u0026 b\\u003e \u00e9"\n}')
        self.assertEqual(json.loads(text), {"title": "<a & b> \u00e9"})


if __name__ == "__main__":
    unittest.main()
