import hashlib
import json
from pathlib import Path

base = Path("audits/runtime-integration")
out = Path("/tmp/neroxa-focal")
out.mkdir(exist_ok=False)
manifest = dict(line.split("  ", 1)[::-1] for line in (base / "SHA256SUMS.txt").read_text().splitlines())
selected = {
    "review-only/master-onboarding-boundary.sql",
    "review-only/master-sales-boundary.sql",
    "review-only/master-finance-boundary.sql",
}
seen = set()
for line in (base / "sources.ndjson").read_text().splitlines():
    record = json.loads(line)
    name = record["path"]
    if name in selected:
        assert name not in seen
        content = record["content"].encode()
        assert hashlib.sha256(content).hexdigest() == manifest[name] == record["sha256"]
        (out / Path(name).name).write_bytes(content)
        seen.add(name)
assert seen == selected
print("EXACT_SQL_HASHES=PASS_3_OF_3")
