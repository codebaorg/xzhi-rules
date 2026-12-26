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
include_files = ["rulesync.jsonc"]
include_dirs = ["pmd", "spotless", "archunit", "gitleaks", ".rulesync"]
required_files = [
    "rulesync.jsonc",
    "pmd/ruleset.xml",
    "spotless/eclipse-formatter.xml",
    "archunit/default-rules.json",
    "archunit/binding-policy.json",
    "gitleaks/default.toml",
    "gitleaks/approved.ignore",
]
max_file_bytes = 16 << 20
max_total_bytes = 128 << 20
files = []
total_bytes = 0

def reject_duplicate_keys(pairs):
    obj = {}
    for k, v in pairs:
        if k in obj:
            raise ValueError(f"duplicate JSON key: {k}")
        obj[k] = v
    return obj

def load_strict_json(full_p, rel_p, is_jsonc=False):
    try:
        raw = open(full_p, "r", encoding="utf-8").read()
        return json.loads(raw, object_pairs_hook=reject_duplicate_keys)
    except (json.JSONDecodeError, ValueError) as exc:
        hint = " (must be strict JSON without comments/trailing commas or duplicate keys)" if is_jsonc else ""
        sys.exit(f"invalid {rel_p}{hint}: {exc}")

def validate_rulesync_config(cfg):
    if not isinstance(cfg, dict):
        sys.exit("rulesync.jsonc must be a JSON object with non-empty targets")
    allowed_top = {
        "$schema", "targets", "features", "preserveUnmanagedRuleContent",
        "preserveUnownedSkills", "preserveUnownedMcpServers",
    }
    for k in cfg:
        if k in ("hooks", "permissions"):
            sys.exit(f"rulesync.jsonc must not declare top-level {k}")
        if k not in allowed_top:
            sys.exit(f"rulesync.jsonc contains unsupported top-level key: {k}")
    if "$schema" in cfg and not isinstance(cfg["$schema"], str):
        sys.exit("rulesync.jsonc $schema must be a string")
    targets = cfg.get("targets")
    allowed_targets = {"claudecode", "codexcli", "antigravity-cli", "cursor", "copilot", "zed"}
    allowed_feats = {"rules", "mcp", "skills"}
    active_count = 0
    if isinstance(targets, list):
        if not targets or not all(isinstance(t, str) and t in allowed_targets for t in targets):
            sys.exit("rulesync.jsonc targets list must contain only supported target names")
        feats = cfg.get("features")
        if feats is not None:
            if not isinstance(feats, list) or not all(isinstance(f, str) and f in allowed_feats for f in feats):
                sys.exit("rulesync.jsonc features must only contain rules, mcp, or skills")
            if "zed" in targets and "mcp" in feats:
                sys.exit("rulesync.jsonc target zed must not enable mcp")
            active_count = len(targets) if feats else 0
        else:
            active_count = len(targets)
    elif isinstance(targets, dict):
        if not targets:
            sys.exit("rulesync.jsonc targets object must be non-empty")
        if "features" in cfg:
            sys.exit("rulesync.jsonc must not mix top-level features with object targets")
        for name, val in targets.items():
            if not isinstance(name, str) or name not in allowed_targets:
                sys.exit(f"rulesync.jsonc unsupported target name: {name!r}")
            if isinstance(val, bool):
                if val:
                    active_count += 1
                continue
            if isinstance(val, list):
                if not all(isinstance(f, str) and f in allowed_feats for f in val):
                    sys.exit(f"rulesync.jsonc target {name} contains disallowed feature")
                if name == "zed" and "mcp" in val:
                    sys.exit("rulesync.jsonc target zed must not enable mcp")
                if val:
                    active_count += 1
                continue
            if isinstance(val, dict):
                enabled_any = False
                for fk, fv in val.items():
                    if fk in ("hooks", "permissions"):
                        if fv is not False:
                            sys.exit(f"rulesync.jsonc target {name} must not enable {fk}")
                    elif fk in allowed_feats:
                        if not isinstance(fv, bool):
                            sys.exit(f"rulesync.jsonc target {name}.{fk} must be boolean")
                        if name == "zed" and fk == "mcp" and fv:
                            sys.exit("rulesync.jsonc target zed must not enable mcp")
                        if fv:
                            enabled_any = True
                    else:
                        sys.exit(f"rulesync.jsonc target {name} contains unsupported feature: {fk}")
                if enabled_any:
                    active_count += 1
                continue
            sys.exit(f"rulesync.jsonc target {name} must be boolean, array, or object")
    else:
        sys.exit("rulesync.jsonc targets must be a non-empty array or object")
    if active_count == 0:
        sys.exit("rulesync.jsonc must enable at least one target feature")

def add_file(full_p):
    global total_bytes
    rel_p = os.path.relpath(full_p, repo_root).replace(os.sep, "/")
    if ".." in rel_p.split("/") or "\\" in rel_p:
        sys.exit(f"unsafe relative path: {rel_p}")
    st = os.lstat(full_p)
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
        sys.exit(f"refusing non-regular or symlink file: {rel_p}")
    if st.st_size > max_file_bytes:
        sys.exit(f"file exceeds {max_file_bytes} bytes: {rel_p}")
    total_bytes += st.st_size
    if total_bytes > max_total_bytes:
        sys.exit(f"rules pack exceeds {max_total_bytes} bytes total")
    # Strict syntax validation for XML/JSON/JSONC rule assets.
    if rel_p.endswith(".xml"):
        ET.parse(full_p)
    elif rel_p.endswith(".jsonc"):
        cfg = load_strict_json(full_p, rel_p, is_jsonc=True)
        if rel_p == "rulesync.jsonc":
            validate_rulesync_config(cfg)
    elif rel_p.endswith(".json"):
        load_strict_json(full_p, rel_p, is_jsonc=False)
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

for req in required_files:
    full_req = os.path.join(repo_root, req)
    if not os.path.lexists(full_req) or os.path.islink(full_req) or not os.path.isfile(full_req):
        sys.exit(f"missing required file: {req}")

for rel_file in include_files:
    add_file(os.path.join(repo_root, rel_file))

rules_dir = os.path.join(repo_root, ".rulesync", "rules")
if not os.path.isdir(rules_dir) or not any(
    name.endswith(".md") and not os.path.islink(os.path.join(rules_dir, name)) and os.path.isfile(os.path.join(rules_dir, name))
    for name in os.listdir(rules_dir)
):
    sys.exit("missing required regular .rulesync/rules/*.md file")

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
            add_file(os.path.join(cur_dir, name))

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
