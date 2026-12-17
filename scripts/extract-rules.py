"""Extract the rule groups from the PrometheusRule CRD so promtool can test them."""

import sys

import yaml

src = sys.argv[1] if len(sys.argv) > 1 else "platform/manifests/prometheusrules.yaml"
dst = sys.argv[2] if len(sys.argv) > 2 else "platform/tests/rules.generated.yaml"
with open(src, encoding="utf-8") as fh:
    spec = yaml.safe_load(fh)["spec"]
with open(dst, "w", encoding="utf-8") as fh:
    yaml.safe_dump(spec, fh)
print(f"wrote {dst}")
