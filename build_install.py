#!/usr/bin/env python3
"""Build, test, sign and install MatrixWallpaper; roll back a failed activation."""
import argparse
import datetime
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
import time
import platform
import sys
import signal


ROOT = Path(__file__).resolve().parent
LABEL = "local.matrixwallpaper"
DOMAIN = f"gui/{os.getuid()}"
SERVICE = f"{DOMAIN}/{LABEL}"


def run(*args, quiet=False, env=None):
    result = subprocess.run([str(arg) for arg in args], capture_output=quiet,
                            text=True, env=env)
    if result.returncode:
        raise RuntimeError(f"Command failed: {args[0]}\n{result.stderr or ''}")
    return result


def service_status():
    result = subprocess.run(["launchctl", "print", SERVICE], capture_output=True, text=True)
    match = re.search(r"^\s*pid = (\d+)\s*$", result.stdout, re.MULTILINE)
    return result.returncode == 0, int(match[1]) if match else None


def wait_for_start():
    candidate = None
    stable_since = time.monotonic()
    deadline = stable_since + 10
    while time.monotonic() < deadline:
        loaded, pid = service_status()
        if loaded and pid:
            if candidate == pid and time.monotonic() - stable_since >= 1:
                return pid
            if candidate != pid:
                candidate, stable_since = pid, time.monotonic()
        else:
            candidate, stable_since = None, time.monotonic()
        time.sleep(0.1)
    raise RuntimeError("LaunchAgent did not keep a process running")


def replace_directory(staged, target, previous, changes):
    if target.exists():
        target.rename(previous)
        changes.append((target, previous))
    else:
        changes.append((target, None))
    staged.rename(target)


def copy_localizations(destination):
    destination.mkdir(parents=True, exist_ok=True)
    for language in (ROOT / "Resources").glob("*.lproj"):
        shutil.copytree(language, destination / language.name)


def build(stage, sanitize, universal=False):
    common = ["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
              "-mmacosx-version-min=12.0", "-framework", "Cocoa", "-framework", "CoreText",
              "-framework", "ScreenSaver", "-framework", "IOKit"]
    tests = stage / "MatrixWallpaperTests"
    test_flags = ["-O1", "-g", "-fsanitize=address,undefined"] if sanitize else ["-O2"]
    shared = [ROOT / "MatrixCore.m", ROOT / "MatrixSettings.m", ROOT / "MatrixLocalization.m"]
    common += ["-I", str(ROOT), f"-ffile-prefix-map={ROOT}=.", f"-fdebug-prefix-map={ROOT}=."]
    product_flags = ["-arch", "arm64", "-arch", "x86_64"] if universal else []
    copy_localizations(stage)
    run(*common, *test_flags, ROOT / "tests/MatrixWallpaperTests.m", *shared, "-o", tests)
    environment = {**os.environ, "MW_TEST_MODE": "1"}
    if sanitize:
        # AppKit owns process-lifetime caches; retain address/UB checks.
        environment["ASAN_OPTIONS"] = "detect_leaks=0"
    run(tests, env=environment)

    bundle = stage / "MatrixWallpaper.app"
    executable = bundle / "Contents/MacOS/MatrixWallpaper"
    executable.parent.mkdir(parents=True)
    shutil.copy2(ROOT / "Info.plist", bundle / "Contents/Info.plist")
    copy_localizations(bundle / "Contents/Resources")
    run("plutil", "-lint", bundle / "Contents/Info.plist")
    run(*common, *product_flags, "-O2", ROOT / "MatrixWallpaper.m", ROOT / "MatrixInstaller.m", *shared, "-o", executable)
    executable.chmod(0o755)
    saver = stage / "Matrix.saver"
    saver_executable = saver / "Contents/MacOS/Matrix"
    saver_executable.parent.mkdir(parents=True)
    app_info = plistlib.loads((ROOT / "Info.plist").read_bytes())
    saver_info = {
        "CFBundleExecutable": "Matrix", "CFBundleIdentifier": "local.matrixscreensaver",
        "CFBundleInfoDictionaryVersion": "6.0", "CFBundleName": "Matrix",
        "CFBundleDisplayName": "Matrix", "CFBundlePackageType": "BNDL",
        "CFBundleShortVersionString": app_info["CFBundleShortVersionString"], "CFBundleVersion": app_info["CFBundleVersion"],
        "CFBundleDevelopmentRegion": "en", "CFBundleLocalizations": ["en", "ru"],
        "LSMinimumSystemVersion": "12.0", "NSPrincipalClass": "MWMatrixScreenSaverView",
    }
    (saver / "Contents/Info.plist").write_bytes(plistlib.dumps(saver_info))
    copy_localizations(saver / "Contents/Resources")
    run(*common, *product_flags, "-O2", "-bundle", ROOT / "MatrixScreenSaver.m", *shared, "-o", saver_executable)
    run("codesign", "--force", "--sign", "-", "--timestamp=none", saver)
    run("codesign", "--verify", "--strict", "--verbose=2", saver)
    saver_tests = stage / "MatrixSaverTests"
    run(*common, "-O2", ROOT / "tests/MatrixSaverTests.m", "-o", saver_tests)
    run(saver_tests, saver, env=environment)
    shutil.copytree(saver, bundle / "Contents/Resources/Matrix.saver", symlinks=True)
    run("codesign", "--force", "--sign", "-", "--timestamp=none", bundle)
    run("codesign", "--verify", "--strict", "--verbose=2", bundle)
    # Exercise the actual bundle metadata and application entry point too.
    # Unit tests run without an app bundle and cannot catch launch-policy bugs.
    smoke = subprocess.Popen([str(executable), "--agent", "--smoke-test"], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, env=environment)
    try:
        time.sleep(1.5)
        if smoke.poll() is not None:
            diagnostic = smoke.stderr.read().decode(errors="replace")
            raise RuntimeError(f"Packaged app exited during smoke test: {smoke.returncode}\n{diagnostic}")
    finally:
        if smoke.poll() is None:
            smoke.terminate()
        smoke.communicate(timeout=8)
    installer_tests = stage / "MatrixInstallerTests"
    run(*common, *test_flags, "-DMATRIX_INSTALLER_TESTING=1", ROOT / "tests/MatrixInstallerTests.m",
        ROOT / "MatrixInstaller.m", "-o", installer_tests)
    run(installer_tests, bundle, saver, env=environment)
    return bundle, saver


def saver_hosts(executable):
    """Find only legacy hosts that loaded this screen saver, not other savers."""
    result = subprocess.run(["/usr/sbin/lsof", "-t", str(executable)], capture_output=True, text=True)
    hosts = []
    for value in set(result.stdout.split()):
        if not value.isdigit():
            continue
        process = subprocess.run(["ps", "-p", value, "-o", "uid=,comm="], capture_output=True, text=True)
        fields = process.stdout.strip().split(maxsplit=1)
        if len(fields) == 2 and fields[0] == str(os.getuid()) and fields[1].endswith("/legacyScreenSaver"):
            hosts.append(int(value))
    return hosts


def install(bundle, saver, stage):
    applications = Path.home() / "Applications"
    agents = Path.home() / "Library/LaunchAgents"
    applications.mkdir(exist_ok=True)
    agents.mkdir(parents=True, exist_ok=True)
    savers = Path.home() / "Library/Screen Savers"
    savers.mkdir(parents=True, exist_ok=True)
    saver_target = savers / "Matrix.saver"
    legacy_saver = savers / "MatrixScreensaver.saver"
    previous_hosts = saver_hosts(saver_target / "Contents/MacOS/Matrix")
    target = applications / "MatrixWallpaper.app"
    plist_path = agents / f"{LABEL}.plist"
    previous_plist = plist_path.read_bytes() if plist_path.exists() else None
    was_loaded, old_pid = service_status()

    backup = (Path.home() / "Library/Application Support/MatrixWallpaper/Backups" /
              datetime.datetime.now().strftime("%Y%m%d-%H%M%S-%f"))
    backup.mkdir(parents=True)
    if previous_plist is not None:
        (backup / plist_path.name).write_bytes(previous_plist)
    for path, name in [(target, "Installed.app"),
                       (saver_target, "Installed.saver"), (legacy_saver, "Legacy.saver")]:
        if path.exists():
            shutil.copytree(path, backup / name, symlinks=True)
    for source in ROOT.iterdir():
        if source.is_file() and source.suffix in (".m", ".h", ".plist", ".py"):
            shutil.copy2(source, backup / source.name)
    wallpaper_index = Path.home() / "Library/Application Support/com.apple.wallpaper/Store/Index.plist"
    if wallpaper_index.exists():
        shutil.copy2(wallpaper_index, backup / "WallpaperIndex.plist")

    auto_start = plistlib.loads(previous_plist).get("RunAtLoad", True) if previous_plist else True
    launch_config = {
        "Label": LABEL,
        "ProgramArguments": [str(target / "Contents/MacOS/MatrixWallpaper"), "--agent"],
        "RunAtLoad": auto_start,
        "KeepAlive": auto_start,
        "LimitLoadToSessionType": "Aqua",
        "ThrottleInterval": 30,
    }
    # Diagnostics use unified logging; there are no shared /tmp log files.
    new_plist_bytes = plistlib.dumps(launch_config, sort_keys=False)
    plist_fd, plist_temporary_name = tempfile.mkstemp(prefix=f".{LABEL}-", suffix=".plist", dir=agents)
    new_plist = Path(plist_temporary_name)
    with os.fdopen(plist_fd, "wb") as output:
        output.write(new_plist_bytes)
    new_plist.chmod(0o644)
    run("plutil", "-lint", new_plist)

    changes = []
    stopped = False
    plist_changed = False
    try:
        with tempfile.TemporaryDirectory(prefix=".MatrixWallpaper-", dir=applications) as app_staging, \
             tempfile.TemporaryDirectory(prefix=".Matrix-", dir=savers) as saver_staging:
            saver_staging = Path(saver_staging)
            staged_saver = saver_staging / "Matrix.saver"
            shutil.copytree(saver, staged_saver, symlinks=True)
            run("codesign", "--verify", "--strict", staged_saver)
            app_staging = Path(app_staging)
            staged_app = app_staging / "MatrixWallpaper.app"
            shutil.copytree(bundle, staged_app, symlinks=True)
            run("codesign", "--verify", "--strict", staged_app)
            try:
                if was_loaded:
                    run("launchctl", "bootout", SERVICE)
                stopped = True
                if old_pid:
                    deadline = time.monotonic() + 8
                    while time.monotonic() < deadline:
                        try:
                            os.kill(old_pid, 0)
                        except ProcessLookupError:
                            break
                        time.sleep(0.1)
                    else:
                        raise RuntimeError("Previous process did not stop; installation cancelled")
                replace_directory(staged_app, target, app_staging / "Previous.app", changes)
                replace_directory(staged_saver, saver_target, saver_staging / "Previous.saver", changes)
                if legacy_saver.exists():
                    previous_legacy = saver_staging / "PreviousLegacy.saver"
                    legacy_saver.rename(previous_legacy)
                    changes.append((legacy_saver, previous_legacy))
                os.replace(new_plist, plist_path)
                plist_changed = True
                run("launchctl", "bootstrap", DOMAIN, plist_path)
                if not auto_start:
                    run("launchctl", "kickstart", SERVICE)
                pid = wait_for_start()
            except Exception:
                if stopped:
                    if service_status()[0]:
                        subprocess.run(["launchctl", "bootout", SERVICE], capture_output=True)
                    for installed, previous in reversed(changes):
                        if installed.exists():
                            shutil.rmtree(installed)
                        if previous is not None and previous.exists():
                            previous.rename(installed)
                    if plist_changed:
                        if previous_plist is None:
                            plist_path.unlink(missing_ok=True)
                        else:
                            rollback_plist = agents / f".{LABEL}-rollback-{os.getpid()}.plist"
                            rollback_plist.write_bytes(previous_plist)
                            rollback_plist.chmod(0o644)
                            os.replace(rollback_plist, plist_path)
                    if was_loaded:
                        run("launchctl", "bootstrap", DOMAIN, plist_path)
                        if not auto_start:
                            run("launchctl", "kickstart", SERVICE)
                raise
    finally:
        new_plist.unlink(missing_ok=True)
    for host in previous_hosts:
        try:
            os.kill(host, signal.SIGTERM)
        except ProcessLookupError:
            pass
    print(f"Installed: {target}\nScreen saver: {saver_target}\nRunning PID: {pid}\nBackup: {backup}")


def uninstall():
    paths = [Path.home() / "Applications/MatrixWallpaper.app",
             Path.home() / "Library/Screen Savers/Matrix.saver",
             Path.home() / "Library/LaunchAgents/local.matrixwallpaper.plist"]
    backup = (Path.home() / "Library/Application Support/MatrixWallpaper/Backups" /
              ("uninstall-" + datetime.datetime.now().strftime("%Y%m%d-%H%M%S-%f")))
    backup.mkdir(parents=True)
    for path in paths:
        if path.is_dir():
            shutil.copytree(path, backup / path.name, symlinks=True)
        elif path.exists():
            shutil.copy2(path, backup / path.name)
    if service_status()[0]:
        run("launchctl", "bootout", SERVICE)
    for path in paths:
        if path.is_dir():
            shutil.rmtree(path)
        else:
            path.unlink(missing_ok=True)
    print(f"Uninstalled. Preferences retained. Backup: {backup}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    operation = parser.add_mutually_exclusive_group()
    operation.add_argument("--check", action="store_true", help="build and test without installing or changing preferences")
    operation.add_argument("--build-only", action="store_true", help="build and test; save bundles in build/ without installing")
    operation.add_argument("--uninstall", action="store_true", help="remove installed bundles and agent; keep preferences and a backup")
    parser.add_argument("--sanitize", action="store_true", help="run tests with address and UB sanitizers")
    parser.add_argument("--universal", action="store_true", help="build app and saver for Apple silicon and Intel")
    args = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("MatrixWallpaper requires macOS")
    if args.uninstall:
        uninstall()
        return
    with tempfile.TemporaryDirectory(prefix="matrix-wallpaper-build-") as temporary:
        stage = Path(temporary)
        bundle, saver = build(stage, args.sanitize, args.universal)
        if args.build_only:
            output = ROOT / "build"
            output.mkdir(exist_ok=True)
            for product in (bundle, saver):
                destination = output / product.name
                if destination.exists():
                    shutil.rmtree(destination)
                shutil.copytree(product, destination, symlinks=True)
            print(f"Built bundles: {output} ({'universal' if args.universal else platform.machine()})")
        elif not args.check:
            install(bundle, saver, stage)


if __name__ == "__main__":
    main()
