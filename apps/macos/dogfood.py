"""Stage the merged Mac app and optionally register the local login service."""

import argparse
import fcntl
import hashlib
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SUPPORT = Path.home() / "Library/Application Support/UFB/Dogfood"
CURRENT = SUPPORT / "Current.app"
LABEL = "com.fulbloom.ufb.composer"
PLIST = Path.home() / "Library/LaunchAgents" / (LABEL + ".plist")
INPUTS = ["apps/macos", "apps/safari", "swift", "extension", "web"]


def run(*args, **options):
    subprocess.run(args, cwd=ROOT, check=True, **options)


def stage(revision=None):
    revision = revision or subprocess.check_output(["git", "rev-parse", "origin/main"], cwd=ROOT).decode().strip()
    tree = subprocess.check_output(["git", "ls-tree", "-r", revision, "--", *INPUTS], cwd=ROOT)
    target = SUPPORT / (hashlib.sha256(tree).hexdigest() + ".app")
    if CURRENT.resolve() == target and target.is_dir():
        print("Mac app up to date")
        return
    if not target.exists():
        with tempfile.TemporaryDirectory(dir=SUPPORT) as scratch:
            work = Path(scratch)
            archive = work / "sources.tar"
            run("git", "archive", "-o", archive, revision, "--", *INPUTS)
            run("tar", "-xf", archive, "-C", work)
            app = work / "apps/macos"
            if (app / "PreviewTests").exists():
                shutil.copy(app / "PreviewTests/Package.resolved", app / "Package.resolved")
                results = SUPPORT / "swiftbook"
                log = SUPPORT / "swiftbook.log"
                env = dict(os.environ, UFB_SWIFTBOOK="1", SWIFTBOOK_CAPTURE="emulated",
                           SWIFTBOOK_RECORD="never", SWIFTBOOK_ARTIFACTS=str(results))
                with log.open("w") as output:
                    run("swift", "test", "--package-path", app, "--disable-automatic-resolution",
                        "--filter", "SwiftBookSnapshots", env=env, stdout=output, stderr=subprocess.STDOUT)
                if 'Test "Snapshot" with ' not in log.read_text():
                    raise RuntimeError("SwiftBook did not run any preview cases")
            run(os.getenv("XCODEGEN", "xcodegen"), "generate", "--spec", app / "project.yml")
            run("xcodebuild", "-project", app / "Feedback.xcodeproj", "-scheme", "Feedback",
                "-configuration", "Debug", "-destination", "platform=macOS",
                "-derivedDataPath", work / "build", "CODE_SIGN_IDENTITY=-", "build")
            product = work / "build/Build/Products/Debug/Feedback.app"
            run("codesign", "--verify", "--deep", product)
            product.rename(target)
    with tempfile.TemporaryDirectory(dir=SUPPORT) as scratch:
        link = Path(scratch) / "app"
        link.symlink_to(target)
        link.replace(CURRENT)
    print(f"Staged {revision} for the next idle restart")


def install(port, directory):
    if not 49152 <= port <= 65535 or not directory.is_absolute() or directory.stat().st_mode & 0o077:
        raise ValueError("Expected a high loopback port and a private absolute feedback directory")
    args = [str(CURRENT / "Contents/MacOS/Feedback"), "-UFBManagedBuild", str(CURRENT),
            "-UFBPort", str(port), "-UFBApprovalDirectory", str(directory / "approved")]
    job = dict(Label=LABEL, ProgramArguments=args, KeepAlive=True, RunAtLoad=True,
               LimitLoadToSessionType="Aqua", ThrottleInterval=3)
    PLIST.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=PLIST.parent, delete=False) as output:
        plistlib.dump(job, output)
    Path(output.name).replace(PLIST)
    domain = f"gui/{os.getuid()}"
    if subprocess.run(["launchctl", "print", f"{domain}/{LABEL}"],
                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
        run("launchctl", "bootstrap", domain, PLIST)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--install", action="store_true")
    parser.add_argument("--port", type=int)
    parser.add_argument("--directory", type=Path)
    parser.add_argument("--verified-tree")
    args = parser.parse_args()
    if args.verified_tree:
        ROOT = Path.cwd()
    if args.install and not (args.port and args.directory):
        parser.error("--install requires --port and --directory")
    SUPPORT.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (SUPPORT / "stage.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        stage(args.verified_tree)
        if args.install:
            install(args.port, args.directory)
