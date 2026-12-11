#!/usr/bin/env python3
"""Prepare RR custom-kernel archives for the tested DSM 7.4 i915 backport."""

import argparse
import hashlib
import shutil
import tarfile
import tempfile
from pathlib import Path


MODULE_ARCHIVE = "modules-epyc7002-7.4-5.10.55.tgz"
FIRMWARE_ARCHIVE = "firmware.tgz"
RELEASE_SHA256 = "176706406714a593d470c983d4c96fb52de9811e6cf8ffad21efe74c07defd88"
BUILTIN_HELPERS = {"hdmi.ko", "drm_panel_orientation_quirks.ko"}


def unpack(archive, directory):
    directory.mkdir()
    with tarfile.open(archive, "r:gz") as source:
        source.extractall(directory, filter="data")


def overlay(files, directory):
    if directory.is_symlink():
        raise ValueError(f"Unexpected symlink in archive: {directory.name}")
    directory.mkdir(exist_ok=True)
    for source in sorted(files):
        if not source.is_file() or source.is_symlink():
            raise ValueError(f"Expected a regular release file: {source.name}")
        target = directory / source.name
        # Replace a previous link or hardlink without changing its target.
        target.unlink(missing_ok=True)
        shutil.copyfile(source, target)


def prepare(release, cks, output):
    if output.exists() or output.is_symlink():
        raise ValueError("Output directory already exists")
    with release.open("rb") as source:
        if hashlib.file_digest(source, "sha256").hexdigest() != RELEASE_SHA256:
            raise ValueError("Published DSM 7.4 epyc7002 i915 archive checksum mismatch")
        source.seek(0)
        with tempfile.TemporaryDirectory(dir=output.parent) as staging:
            staging = Path(staging)
            bundle = staging / "release"
            bundle.mkdir()
            with tarfile.open(fileobj=source, mode="r:gz") as archive:
                archive.extractall(bundle, filter="data")
            modules = staging / "modules"
            firmware = staging / "firmware"
            unpack(cks / MODULE_ARCHIVE, modules)
            unpack(cks / FIRMWARE_ARCHIVE, firmware)

            update = modules / "update"
            if update.is_symlink() or not (update / "i915.ko").is_file():
                raise ValueError("Expected an existing RR update/i915.ko module")
            for directory in (modules, update):
                if any((directory / name).exists() or (directory / name).is_symlink()
                       for name in BUILTIN_HELPERS):
                    raise ValueError("Existing bundle contains a helper expected to be built into DSM")

            drivers = [file for file in (bundle / "modules").glob("*.ko")
                       if file.name not in BUILTIN_HELPERS]
            overlay(drivers, update)
            overlay((bundle / "firmware").iterdir(), firmware / "i915")

            ready = staging / "ready"
            ready.mkdir()
            for name, tree in ((MODULE_ARCHIVE, modules), (FIRMWARE_ARCHIVE, firmware)):
                with tarfile.open(ready / name, "w:gz") as archive:
                    archive.add(tree, arcname=".")
            if output.exists() or output.is_symlink():
                raise ValueError("Output directory already exists")
            ready.rename(output)
    return sorted(f"update/{file.stem}" for file in drivers)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("release", type=Path, help="published DSM 7.4 epyc7002 release tarball")
    parser.add_argument("cks", type=Path, help="directory containing copies of RR CKS archives")
    parser.add_argument("output", type=Path, help="new directory for the staged archives")
    args = parser.parse_args()
    try:
        keys = prepare(args.release, args.cks, args.output)
    except (OSError, ValueError, tarfile.TarError) as error:
        parser.exit(1, f"{error}\n")
    print("Prepared RR archives. Ensure these module keys are enabled:")
    print("\n".join(keys))
    print("Set i915.enable_guc=3 for the documented N100 setup before rebuilding.")


if __name__ == "__main__":
    main()
