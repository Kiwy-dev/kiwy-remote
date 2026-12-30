"""Offline provenance indicators for two Git snapshots. Never infers ownership."""
import argparse
import csv
from pathlib import Path
import subprocess
import sys

UPSTREAM = "4c511b389190096b0a943c106c6f22b931cf3366"  # TailRemote 2.1.0
ROOT = Path(__file__).resolve().parent.parent
# Source only. Excludes documents, generated builds, binary assets and licenses.
EXTENSIONS = set(".swift .m .mm .c .h .cpp .hpp .cs .rs .java .kt .js .mjs .ts .xaml .html .css".split())


def tree(repo, ref):
    revision = subprocess.check_output(
        ["git", "-C", repo, "rev-parse", "--verify", "--end-of-options", ref + "^{commit}"],
        text=True).strip()
    records = subprocess.check_output(["git", "-C", repo, "ls-tree", "-r", "-z", revision])
    paths = {}
    for record in records.split(b"\0"):
        if not record:
            continue
        meta, path = record.split(b"\t", 1)
        mode, kind, oid = meta.split()
        if kind == b"blob" and mode in (b"100644", b"100755"):
            paths[path.decode("utf-8")] = oid.decode("ascii")
    return revision, paths


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("upstream", type=Path, help="Local Git checkout containing TailRemote 2.1.0")
    parser.add_argument("--ref", default="HEAD", help="Kiwy commit to compare, excluding unstaged files")
    args = parser.parse_args()
    _, original = tree(args.upstream, UPSTREAM)
    rev, kiwy = tree(ROOT, args.ref)
    by_content = {}
    for path, oid in sorted(original.items()):
        by_content.setdefault(oid, path)
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(["ruta", "comparacion", "ruta_original", "revision_kiwy", "revision_tailremote"])
    for path, oid in sorted(kiwy.items()):
        if Path(path).suffix.lower() not in EXTENSIONS:
            continue
        if original.get(path) == oid:
            category, prior = "idéntico", path
        elif oid in by_content:
            category, prior = "idéntico en otra ruta", by_content[oid]
        elif path in original:
            category, prior = "misma ruta, contenido distinto", path
        else:
            category, prior = "sin coincidencia directa", ""
        writer.writerow([path, category, prior, rev, UPSTREAM])


if __name__ == "__main__":
    main()
