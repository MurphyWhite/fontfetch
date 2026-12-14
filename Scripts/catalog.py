"""Build a deterministic index from an audited google/fonts Git tree (no font binaries)."""
import json
import re
import sys
from pathlib import Path

tree = json.loads(Path(sys.argv[1]).read_text())
if tree["truncated"] or not re.fullmatch("[0-9a-f]{40}", tree["sha"]):
    raise ValueError("Expected a complete GitHub Git tree")
files = {f["path"]: f for f in tree["tree"] if f["type"] == "blob"}
families = {}
for path, blob in sorted(files.items()):
    if not re.fullmatch(r"ofl/[a-z0-9]+/[A-Za-z0-9]+(-Regular|\[[a-zA-Z0-9,]+\])?\.ttf", path):
        continue
    _, family, filename = path.split("/")
    if not ("[" in filename or "-Regular" in filename or filename.lower() == family + ".ttf"):
        continue
    license_file = files.get("ofl/" + family + "/OFL.txt")
    if license_file and blob["size"] <= 32 * 1024 * 1024:
        if family not in families or "[" in filename:
            families[family] = "\t".join([family, filename, str(blob["size"]), blob["sha"], license_file["sha"]])
rows = [tree["sha"], *families.values()]
Path("Sources/FontCore/catalog.tsv").write_text("\n".join(rows) + "\n")
