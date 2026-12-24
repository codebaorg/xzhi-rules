#!/bin/sh
set -eu

VERSION=""
MIN_XZHI_VERSION="0.4.0"
OUT_DIR=""

usage() {
  cat <<'EOF' >&2
usage: package-rules-pack.sh --version <ver> --out <dir> [--min-xzhi-version <ver>]

Packages controlled enterprise rules assets into:
  <out>/xzhi-rules-<ver>.tar.gz
  <out>/xzhi-rules-<ver>.tar.gz.sha256

Generates deterministic rules-manifest.json (schema_version: 1) with SHA-256
for every included file. Refuses symlinks and unsafe path segments.
EOF
  exit 2
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --version)
      [ "$#" -ge 2 ] || usage
      VERSION="$2"
      shift 2
      ;;
    --version=*)
      VERSION="${1#--version=}"
      shift
      ;;
    --min-xzhi-version)
      [ "$#" -ge 2 ] || usage
      MIN_XZHI_VERSION="$2"
      shift 2
      ;;
    --min-xzhi-version=*)
      MIN_XZHI_VERSION="${1#--min-xzhi-version=}"
      shift
      ;;
    --out)
      [ "$#" -ge 2 ] || usage
      OUT_DIR="$2"
      shift 2
      ;;
    --out=*)
      OUT_DIR="${1#--out=}"
      shift
      ;;
    -h|--help)
      usage
      ;;
    *)
      echo "unknown argument: $1" >&2
      usage
      ;;
  esac
done

[ -n "$VERSION" ] || usage
[ -n "$OUT_DIR" ] || usage

case "$VERSION" in
  *[!A-Za-z0-9._+-]*|*..*|.|-*)
    echo "invalid --version: $VERSION" >&2
    exit 2
    ;;
esac

case "$MIN_XZHI_VERSION" in
  *[!A-Za-z0-9._+-]*|*..*|.|-*)
    echo "invalid --min-xzhi-version: $MIN_XZHI_VERSION" >&2
    exit 2
    ;;
esac

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)"
REPO_ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd -P)"

mkdir -p -- "$OUT_DIR"
OUT_ABS="$(CDPATH= cd -- "$OUT_DIR" && pwd -P)"

STAGE_BASE="$(mktemp -d "${TMPDIR:-/tmp}/xzhi-rules-pack.XXXXXX")"
trap 'rm -rf -- "$STAGE_BASE"' EXIT INT TERM

PKG_NAME="xzhi-rules-${VERSION}"
STAGE_DIR="${STAGE_BASE}/${PKG_NAME}"
mkdir -p -- "$STAGE_DIR"

python3 - "$REPO_ROOT" "$STAGE_DIR" "$VERSION" "$MIN_XZHI_VERSION" <<'PY'
import hashlib
import json
import os
import shutil
import stat
import sys
import xml.etree.ElementTree as ET

repo_root, stage_dir, version, min_xzhi_version = sys.argv[1:5]
include_dirs = ["pmd", "spotless", "archunit", "gitleaks", "sync", "skills", "mcp"]
files = []

for rel_dir in include_dirs:
    src_root = os.path.join(repo_root, rel_dir)
    if not os.path.exists(src_root):
        continue
    if os.path.islink(src_root) or not os.path.isdir(src_root):
        sys.exit(f"refusing symlink or non-directory: {rel_dir}")
    for cur_dir, dirnames, filenames in os.walk(src_root, followlinks=False):
        dirnames.sort()
        filenames.sort()
        for d in dirnames:
            full_d = os.path.join(cur_dir, d)
            if os.path.islink(full_d):
                sys.exit(f"refusing symlink directory: {os.path.relpath(full_d, repo_root)}")
        for name in filenames:
            if name == ".DS_Store":
                continue
            full_p = os.path.join(cur_dir, name)
            rel_p = os.path.relpath(full_p, repo_root).replace(os.sep, "/")
            if ".." in rel_p.split("/") or "\\" in rel_p:
                sys.exit(f"unsafe relative path: {rel_p}")
            st = os.lstat(full_p)
            if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
                sys.exit(f"refusing non-regular or symlink file: {rel_p}")
            # Basic syntax validation for XML/JSON rule assets.
            if rel_p.endswith(".xml"):
                ET.parse(full_p)
            elif rel_p.endswith(".json"):
                with open(full_p, "rb") as fh:
                    json.loads(fh.read().decode("utf-8"))
            dst_p = os.path.join(stage_dir, rel_p)
            os.makedirs(os.path.dirname(dst_p), exist_ok=True)
            shutil.copy2(full_p, dst_p)
            h = hashlib.sha256()
            with open(dst_p, "rb") as fh:
                for chunk in iter(lambda: fh.read(65536), b""):
                    h.update(chunk)
            files.append({
                "path": rel_p,
                "sha256": h.hexdigest(),
                "size_bytes": st.st_size,
            })

if not files:
    sys.exit("no controlled rule files found to package")

manifest = {
    "schema_version": 1,
    "rules_version": version,
    "min_xzhi_version": min_xzhi_version,
    "files": sorted(files, key=lambda x: x["path"]),
}
manifest_path = os.path.join(stage_dir, "rules-manifest.json")
with open(manifest_path, "w", encoding="utf-8", newline="\n") as fh:
    json.dump(manifest, fh, indent=2, ensure_ascii=False)
    fh.write("\n")
PY

TAR_PATH="${OUT_ABS}/${PKG_NAME}.tar.gz"
SHA_PATH="${TAR_PATH}.sha256"

COPYFILE_DISABLE=1 tar -C "$STAGE_BASE" -czf "$TAR_PATH" "$PKG_NAME"

if command -v sha256sum >/dev/null 2>&1; then
  (cd "$OUT_ABS" && sha256sum "${PKG_NAME}.tar.gz" > "$SHA_PATH")
else
  (cd "$OUT_ABS" && shasum -a 256 "${PKG_NAME}.tar.gz" > "$SHA_PATH")
fi

echo "packaged: $TAR_PATH"
echo "checksum: $SHA_PATH"
