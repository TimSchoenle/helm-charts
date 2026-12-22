#!/usr/bin/env python3
"""Copy every external `$ref` target into the chart's own `values.schema.json`.

Charts type their Kubernetes and Gateway API values by URL in `values.yaml`, and helm-schema
copies those URLs into the schema. Helm 4.3.3 and 3.22.2 stopped fetching them: a schema that
refers to anything outside itself fails every install, upgrade and render with "external schema
$ref resolution is not supported". So after helm-schema has run, each document it refers to is
read once, the definitions the chart uses, and the ones those use in turn, are placed under the
schema's top-level `definitions`, and every reference is pointed there. `values.yaml` keeps the
URLs, which are what `just sync-kube-refs` and `just sync-crd-refs` pin.

Descriptions are left out of the copies. They are most of the size, Helm stores the schema
of every chart and subchart in each release Secret, and no validator reads them.

The output is formatted the way helm-schema formats it, so the diff is the references alone. A
schema with no external reference is not touched, and the run is idempotent.

Usage: .github/scripts/bundle-schema-refs.py [--charts DIR]
"""

import argparse
import json
import sys
import time
import urllib.error
import urllib.request
from functools import cache
from pathlib import Path
from typing import Any
from urllib.parse import unquote, urldefrag, urljoin

ATTEMPTS = 3
LOCAL = "#/definitions/"

# Go's encoding/json, and so helm-schema, escapes these inside strings.
GO_ESCAPES = {ord(char): f"\\u{ord(char):04x}" for char in "<>&\u2028\u2029"}

# Keywords whose value maps names to schemas, where a key called `description` is a property.
NAME_MAPS = ("properties", "patternProperties", "definitions", "$defs", "dependencies")

# Keywords whose value is data rather than a schema.
DATA = ("default", "const", "enum", "examples", "required")


def fail(message: str) -> None:
    print(f"error: {message}", file=sys.stderr)
    raise SystemExit(1)


@cache
def fetch(url: str) -> Any:
    for attempt in range(1, ATTEMPTS + 1):
        try:
            with urllib.request.urlopen(url, timeout=60) as response:
                return json.load(response)
        except (urllib.error.URLError, TimeoutError, ConnectionError, ValueError) as error:
            if attempt == ATTEMPTS:
                fail(f"{url}: {error}")
            time.sleep(attempt * 3)
    return None


def pointer_tokens(fragment: str) -> list[str]:
    if fragment and not fragment.startswith("/"):
        fail(f"'#{fragment}' is not a JSON pointer")
    return [
        unquote(token).replace("~1", "/").replace("~0", "~") for token in fragment.split("/")[1:]
    ]


def resolve(reference: str) -> Any:
    url, fragment = urldefrag(reference)
    node = fetch(url)
    for token in pointer_tokens(fragment):
        if isinstance(node, list) and token.isdigit() and int(token) < len(node):
            node = node[int(token)]
        elif isinstance(node, dict) and token in node:
            node = node[token]
        else:
            fail(f"{reference} does not exist")
    return node


def definition_name(reference: str) -> str:
    """`io.k8s.api.core.v1.Affinity`, or `httproute_v1.spec.rules.items` for a CRD schema."""
    url, fragment = urldefrag(reference)
    tokens = pointer_tokens(fragment)
    if len(tokens) == 2 and tokens[0] == "definitions":
        return tokens[1]
    stem = url.rsplit("/", 1)[-1].removesuffix(".json")
    return ".".join([stem, *(token for token in tokens if token != "properties")])


class Bundle:
    def __init__(self, definitions: dict[str, Any]) -> None:
        self.definitions = definitions
        self.sources: dict[str, str] = {}

    def add(self, reference: str) -> str:
        """Make sure the target of `reference` is bundled and return the local reference to it."""
        name = definition_name(reference)
        source = self.sources.get(name)
        if source is None:
            if name in self.definitions:
                fail(f"definition '{name}' already exists in the schema")
            # Recorded before the target is walked, so a definition that refers to itself ends.
            self.sources[name] = reference
            self.definitions[name] = {}
            url = urldefrag(reference).url
            self.definitions[name] = self.rewrite(resolve(reference), url)
        elif source != reference:
            fail(f"{reference} and {source} would both be bundled as '{name}'")
        return LOCAL + name.replace("~", "~0").replace("/", "~1")

    def rewrite(self, schema: Any, base: str = "") -> Any:
        """A copy of `schema` with its external references bundled.

        `base` is the document `schema` was copied from, or empty for the chart's own schema,
        whose local references and descriptions stay as they are.
        """
        if isinstance(schema, list):
            return [self.rewrite(item, base) for item in schema]
        if not isinstance(schema, dict):
            return schema

        result = {}
        for key, value in schema.items():
            if key == "$ref" and isinstance(value, str):
                target = urljoin(base, value)
                result[key] = value if target.startswith("#") else self.add(target)
            elif key == "description" and base:
                continue
            elif key in NAME_MAPS and isinstance(value, dict):
                result[key] = {name: self.rewrite(item, base) for name, item in value.items()}
            elif key in DATA:
                result[key] = value
            else:
                result[key] = self.rewrite(value, base)
        return result


def bundle(schema: dict[str, Any]) -> tuple[dict[str, Any], int]:
    """The schema with every external reference bundled, and how many definitions that took."""
    definitions: dict[str, Any] = dict(schema.get("definitions", {}))
    bundled = Bundle(definitions)
    result = bundled.rewrite(schema)
    if bundled.sources:
        definitions.update(result.get("definitions", {}))
        result["definitions"] = definitions
    return result, len(bundled.sources)


def dump(schema: dict[str, Any]) -> str:
    text = json.dumps(schema, indent=2, ensure_ascii=False, sort_keys=True)
    return text.translate(GO_ESCAPES)


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--charts", default="charts", type=Path, help="charts directory (default: charts)"
    )
    args = parser.parse_args(argv)

    for path in sorted(args.charts.glob("*/values.schema.json")):
        schema, count = bundle(json.loads(path.read_text(encoding="utf-8")))
        if count:
            path.write_text(dump(schema), encoding="utf-8", newline="\n")
            print(f"==> {path.as_posix()}: {count} external definition(s) bundled")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
