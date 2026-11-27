from __future__ import annotations

import argparse
import hashlib
import zipfile
from pathlib import Path, PurePosixPath


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("zip_path", type=Path)
    args = parser.parse_args()

    failures: list[str] = []
    with zipfile.ZipFile(args.zip_path) as archive:
        files = {
            name: info
            for name, info in ((item.filename, item) for item in archive.infolist())
            if not info.is_dir()
        }
        roots = {PurePosixPath(name).parts[0] for name in files}
        if len(roots) != 1:
            failures.append(f"expected one package root, found {sorted(roots)}")
            root = sorted(roots)[0] if roots else ""
        else:
            root = next(iter(roots))

        manifest_name = f"{root}/FILE_MANIFEST.sha256"
        if manifest_name not in files:
            failures.append("FILE_MANIFEST.sha256 missing")
            manifest_text = ""
        else:
            manifest_text = archive.read(manifest_name).decode("utf-8")

        expected: dict[str, str] = {}
        for line in manifest_text.splitlines():
            digest, separator, relative = line.partition("  ")
            if not separator or len(digest) != 64:
                failures.append(f"invalid manifest line: {line[:80]}")
                continue
            expected[f"{root}/{relative}"] = digest.lower()

        forbidden_parts = {
            "__pycache__",
            "tests",
            "test",
            "evidence",
            "logs",
            "sessions",
        }
        for name in files:
            path = PurePosixPath(name)
            if any(part in forbidden_parts for part in path.parts):
                failures.append(f"forbidden path: {name}")
            if ".bak-" in path.name or path.name in {".env", ".credentials.yaml"}:
                failures.append(f"forbidden file: {name}")

        actual_names = set(files) - {manifest_name}
        if actual_names != set(expected):
            missing = sorted(set(expected) - actual_names)
            extra = sorted(actual_names - set(expected))
            failures.extend(f"missing: {name}" for name in missing[:20])
            failures.extend(f"extra: {name}" for name in extra[:20])
            if len(missing) > 20 or len(extra) > 20:
                failures.append(
                    f"entry diff truncated: missing={len(missing)} extra={len(extra)}"
                )

        for name, expected_digest in expected.items():
            if name not in files:
                continue
            digest = hashlib.sha256(archive.read(name)).hexdigest()
            if digest != expected_digest:
                failures.append(f"hash mismatch: {name}")

    print(f"ZIP_PATH={args.zip_path}")
    print(f"ZIP_ENTRIES={len(files)}")
    print(f"MANIFEST_ENTRIES={len(expected)}")
    if failures:
        for failure in failures[:50]:
            print(f"FAIL={failure}")
        print("WINDOWS_ZIP_MANIFEST=FAIL")
        return 1
    print("WINDOWS_ZIP_MANIFEST=PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
