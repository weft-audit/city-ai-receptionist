from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import zipfile
from datetime import datetime
from pathlib import Path


PROJECT_ROOT = Path(__file__).resolve().parents[2]
WINDOWS_REQUIREMENTS = PROJECT_ROOT / "runtime" / "requirements-windows.lock"
DEFAULT_BASE = (
    PROJECT_ROOT
    / "demo"
    / "release"
    / "windows-self-contained-general-fallback-20261124"
    / "SAIG-City-Agent-Windows-SelfContained"
)
REQUIRED_RUNTIME_IMPORTS = (
    "anyio",
    "certifi",
    "fastapi",
    "h11",
    "httpcore",
    "httpx",
    "idna",
    "pydantic",
    "pydantic_core",
    "starlette",
    "typing_extensions",
    "tzdata",
    "uvicorn",
    "websockets",
)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def copy_file(source: Path, target: Path) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, target)


def copy_runtime(source: Path, target: Path) -> None:
    copy_file(source / "run.py", target / "run.py")
    copy_file(source / "requirements.txt", target / "requirements.txt")
    copy_file(
        source / "requirements-windows.lock",
        target / "requirements-windows.lock",
    )

    host_target = target / "saig_host"
    for item in sorted((source / "saig_host").glob("*.py")):
        if item.name.startswith(".") or ".bak-" in item.name:
            continue
        copy_file(item, host_target / item.name)

    data_target = target / "data"
    for item in sorted((source / "data").glob("*.json")):
        copy_file(item, data_target / item.name)

    web_target = target / "web"
    for item in sorted((source / "web").rglob("*")):
        if not item.is_file():
            continue
        relative = item.relative_to(source / "web")
        if ".bak-" in item.name or "__pycache__" in relative.parts:
            continue
        copy_file(item, web_target / relative)

    voice_target = target / "voice"
    for item in sorted((source / "voice").glob("*")):
        if item.is_file() and ".bak-" not in item.name:
            copy_file(item, voice_target / item.name)


def prune_python_runtime(python_root: Path) -> None:
    site_packages = python_root / "Lib" / "site-packages"
    for item in sorted(
        python_root.rglob("*"),
        key=lambda path: len(path.parts),
        reverse=True,
    ):
        if not item.exists():
            continue
        if item.is_dir() and item.name.casefold() == "__pycache__":
            shutil.rmtree(item)
            continue
        if item.is_file() and item.suffix.casefold() == ".pyc":
            item.unlink()
            continue
        if (
            site_packages in item.parents
            and item.is_dir()
            and item.name.casefold() in {"test", "tests"}
        ):
            shutil.rmtree(item)


def _python_minor_version(executable: Path, *, python_home: Path | None = None) -> str:
    environment = os.environ.copy()
    if python_home is not None:
        environment["PYTHONHOME"] = str(python_home)
    environment["PYTHONNOUSERSITE"] = "1"
    environment["PYTHONPATH"] = ""
    completed = subprocess.run(
        [
            str(executable),
            "-s",
            "-c",
            "import sys; print(f'{sys.version_info.major}.{sys.version_info.minor}')",
        ],
        cwd=executable.parent,
        env=environment,
        text=True,
        capture_output=True,
        check=False,
    )
    if completed.returncode != 0:
        raise RuntimeError(
            "cannot read bundled Python version: "
            + (completed.stderr.strip() or completed.stdout.strip())
        )
    return completed.stdout.strip()


def install_runtime_requirements(
    package_root: Path,
    requirements_path: Path,
    *,
    wheelhouse: Path | None = None,
) -> None:
    python_root = package_root / "python"
    python_executable = python_root / "python.exe"
    if not python_executable.is_file():
        raise RuntimeError("cannot install runtime dependencies without bundled Python")
    build_minor = f"{sys.version_info.major}.{sys.version_info.minor}"
    bundled_minor = _python_minor_version(
        python_executable,
        python_home=python_root,
    )
    if build_minor != bundled_minor:
        raise RuntimeError(
            "build Python and bundled Python must have the same major/minor "
            f"version: build={build_minor}, bundled={bundled_minor}"
        )

    site_packages = python_root / "Lib" / "site-packages"
    if site_packages.exists():
        shutil.rmtree(site_packages)
    site_packages.mkdir(parents=True)

    command = [
        sys.executable,
        "-m",
        "pip",
        "install",
        "--disable-pip-version-check",
        "--no-input",
        "--no-deps",
        "--only-binary=:all:",
        "--target",
        str(site_packages),
        "--requirement",
        str(requirements_path),
    ]
    if wheelhouse is not None:
        command.extend(["--no-index", "--find-links", str(wheelhouse)])
    completed = subprocess.run(
        command,
        cwd=PROJECT_ROOT,
        text=True,
        capture_output=True,
        check=False,
    )
    if completed.returncode != 0:
        raise RuntimeError(
            "runtime dependency installation failed:\n"
            + (completed.stderr.strip() or completed.stdout.strip())
        )


def verify_runtime_package(package_root: Path) -> None:
    python_root = package_root / "python"
    python_executable = python_root / "python.exe"
    environment = os.environ.copy()
    environment["PYTHONHOME"] = str(python_root)
    environment["PYTHONNOUSERSITE"] = "1"
    environment["PYTHONPATH"] = ""
    environment["PYTHONUTF8"] = "1"
    environment["PYTHONDONTWRITEBYTECODE"] = "1"
    imports = "; ".join(f"import {name}" for name in REQUIRED_RUNTIME_IMPORTS)
    code = (
        f"{imports}; "
        "from zoneinfo import ZoneInfo; "
        "from runtime.saig_host.server import create_app; "
        "zone=ZoneInfo('Asia/Shanghai'); "
        "assert zone.key == 'Asia/Shanghai'; "
        "assert callable(create_app); "
        "print('RUNTIME_VERIFY_OK')"
    )
    completed = subprocess.run(
        [str(python_executable), "-s", "-c", code],
        cwd=package_root,
        env=environment,
        text=True,
        capture_output=True,
        check=False,
    )
    if completed.returncode != 0 or "RUNTIME_VERIFY_OK" not in completed.stdout:
        raise RuntimeError(
            "bundled runtime verification failed:\n"
            + (completed.stderr.strip() or completed.stdout.strip())
        )


def build_manifest(package_root: Path) -> Path:
    manifest = package_root / "FILE_MANIFEST.sha256"
    lines: list[str] = []
    for item in sorted(package_root.rglob("*")):
        if not item.is_file() or item == manifest:
            continue
        relative = item.relative_to(package_root).as_posix()
        lines.append(f"{sha256_file(item)}  {relative}")
    manifest.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return manifest


def zip_package(staging_root: Path, zip_path: Path) -> None:
    with zipfile.ZipFile(
        zip_path,
        "w",
        compression=zipfile.ZIP_DEFLATED,
        compresslevel=6,
    ) as archive:
        for item in sorted(staging_root.rglob("*")):
            if not item.is_file():
                continue
            archive.write(
                item,
                (
                    Path(staging_root.name)
                    / item.relative_to(staging_root)
                ).as_posix(),
            )


def assert_clean_package(package_root: Path) -> None:
    forbidden_names = {
        ".credentials.yaml",
        ".env",
    }
    forbidden_parts = {
        "e2e",
        "evidence",
        "logs",
        "sessions",
        "tests",
    }
    offenders: list[str] = []
    for item in package_root.rglob("*"):
        relative = item.relative_to(package_root)
        if ".bak-" in item.name or item.name in forbidden_names:
            offenders.append(relative.as_posix())
        if (
            item.suffix.casefold() == ".pyc"
            or "__pycache__" in relative.parts
        ):
            offenders.append(relative.as_posix())
        if (
            relative.parts
            and relative.parts[0] in {"content", "runtime", "tools"}
            and any(part in forbidden_parts for part in relative.parts)
        ):
            offenders.append(relative.as_posix())
    if offenders:
        raise RuntimeError(
            "clean package contains forbidden paths: " + ", ".join(offenders)
        )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--version", default="1.1.74-windows")
    parser.add_argument("--base-package", type=Path, default=DEFAULT_BASE)
    parser.add_argument(
        "--requirements",
        type=Path,
        default=WINDOWS_REQUIREMENTS,
    )
    parser.add_argument("--wheelhouse", type=Path)
    parser.add_argument("--output-root", type=Path)
    args = parser.parse_args()

    base_package = args.base_package.resolve()
    if not (base_package / "python" / "python.exe").is_file():
        raise RuntimeError("base package missing bundled python")

    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    output_root = (
        args.output_root.resolve()
        if args.output_root is not None
        else PROJECT_ROOT / "demo" / "release" / f"windows-product-{stamp}"
    )
    if output_root.exists():
        raise RuntimeError(f"output already exists: {output_root}")

    package_name = "SAIG-City-Agent-Windows"
    staging_root = output_root / package_name
    staging_root.mkdir(parents=True)

    shutil.copytree(base_package / "python", staging_root / "python")
    shutil.copytree(PROJECT_ROOT / "content", staging_root / "content")
    copy_runtime(PROJECT_ROOT / "runtime", staging_root / "runtime")
    install_runtime_requirements(
        staging_root,
        args.requirements.resolve(),
        wheelhouse=args.wheelhouse.resolve() if args.wheelhouse else None,
    )
    prune_python_runtime(staging_root / "python")
    copy_file(
        PROJECT_ROOT / "tools" / "release" / "run_release.py",
        staging_root / "tools" / "release" / "run_release.py",
    )
    copy_file(
        PROJECT_ROOT / "tools" / "release" / "README-WINDOWS.md",
        staging_root / "README-WINDOWS.md",
    )
    for name in (
        "LICENSE",
        "LICENSE-INVENTORY.md",
        "NOTICE",
        "THIRD_PARTY_NOTICES.md",
        "ASSET-RIGHTS.md",
        "COMMERCIAL-LICENSE.md",
    ):
        copy_file(
            PROJECT_ROOT / name,
            staging_root / name,
        )
    copy_file(
        PROJECT_ROOT / "tools" / "windows-launcher" / "SAIG-City-Agent.exe",
        staging_root / "SAIG-City-Agent.exe",
    )
    (staging_root / "VERSION.txt").write_text(
        (
            f"product=SAIG City AI Receptionist\n"
            f"version={args.version}\n"
            f"built_at={datetime.now().astimezone().isoformat()}\n"
            f"contains_project_source=false\n"
            f"contains_runtime_modules=true\n"
            f"contains_api_key=false\n"
        ),
        encoding="utf-8",
    )

    assert_clean_package(staging_root)
    verify_runtime_package(staging_root)
    prune_python_runtime(staging_root / "python")
    build_manifest(staging_root)

    zip_path = output_root / f"SAIG-City-Agent-Windows-{args.version}.zip"
    zip_package(staging_root, zip_path)
    zip_hash = sha256_file(zip_path)
    hash_path = output_root / f"{zip_path.name}.sha256"
    hash_path.write_text(
        f"{zip_hash}  {zip_path.name}\n",
        encoding="ascii",
    )

    package_bytes = sum(
        item.stat().st_size
        for item in staging_root.rglob("*")
        if item.is_file()
    )
    print(f"PACKAGE_DIR={staging_root}")
    print(f"ZIP_PATH={zip_path}")
    print(f"ZIP_BYTES={zip_path.stat().st_size}")
    print(f"ZIP_SHA256={zip_hash}")
    print(f"STAGING_BYTES={package_bytes}")
    print(f"HASH_FILE={hash_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
