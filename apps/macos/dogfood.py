"""Stage the merged Mac app and local receiver, and optionally keep them running and updated."""

import argparse
import fcntl
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
REMOTE = "https://github.com/brandonbloom/universal-feedback.git"
SUPPORT = Path.home() / "Library/Application Support/UFB/Dogfood"
APP = SUPPORT / "Current.app"
RECEIVER = SUPPORT / "Current.ufb"
AGENTS = Path.home() / "Library/LaunchAgents"
COMPOSER_JOB = "com.fulbloom.ufb.composer"
RECEIVER_JOB = "com.fulbloom.ufb.receiver"
UPDATER_JOB = "com.fulbloom.ufb.updater"
APP_INPUTS = ["apps/macos", "apps/safari", "cli", "swift", "extension", "web"]
GO_INPUTS = {"go.mod", "go.sum", "cmd", "receiver", "sink"}
STUDIO_INPUTS = ["apps/web", "web"]
# macOS ties Screen Recording and folder permissions to the signature. An
# ad-hoc one changes with every build, so each update would ask again.
IDENTITY = os.getenv("UFB_SIGN_IDENTITY", "-")


def run(*args, **options):
    subprocess.run(args, cwd=ROOT, check=True, **options)


def output(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True)


def sign(path, option):
    run("codesign", "--force", "--sign", IDENTITY, option, path)


def build_app(work):
    app = work / "apps/macos"
    if (app / "PreviewTests").exists() and not os.getenv("UFB_SKIP_SNAPSHOTS"):
        shutil.copy(app / "PreviewTests/Package.resolved", app / "Package.resolved")
        results = SUPPORT / "swiftbook"
        log = SUPPORT / "swiftbook.log"
        env = dict(os.environ, UFB_SWIFTBOOK="1", SWIFTBOOK_CAPTURE="windowServer",
                   SWIFTBOOK_RECORD="never", SWIFTBOOK_ARTIFACTS=str(results))
        with log.open("w") as out:
            run("swift", "test", "--package-path", app, "--disable-automatic-resolution",
                "--filter", "SwiftBookSnapshots", env=env, stdout=out, stderr=subprocess.STDOUT)
        if 'Test "Snapshot" with ' not in log.read_text():
            raise RuntimeError("SwiftBook did not run any preview cases")
    run(os.getenv("XCODEGEN", "xcodegen"), "generate", "--spec", app / "project.yml")
    run("xcodebuild", "-quiet", "-project", app / "Feedback.xcodeproj", "-scheme", "Feedback",
        "-configuration", "Debug", "-destination", "platform=macOS",
        "-derivedDataPath", work / "build", "CODE_SIGN_IDENTITY=-", "build")
    product = work / "build/Build/Products/Debug/Feedback.app"
    if IDENTITY != "-":
        # Sign from the inside out, because each signature covers its contents.
        nested = [*product.rglob("*.dylib"), *product.glob("Contents/PlugIns/*.appex")]
        for path in [*nested, product]:
            sign(path, "--preserve-metadata=identifier,entitlements,flags")
    run("codesign", "--verify", "--deep", "--strict", product)
    # Privacy settings show the file's name, so keep it readable.
    folder = work / "app"
    folder.mkdir()
    product.rename(folder / product.name)
    return folder


def build_receiver(work):
    """Pair the receiver with Bundle Studio, which it serves at /app/."""
    product = work / "receiver.build"
    site = product / "site"
    for source, target, pattern in [("apps/web", "app", "*.*"), ("web", "web", "*.js"), ("web/vendor", "web/vendor", "*.js")]:
        (site / target).mkdir(parents=True)
        for asset in (work / source).glob(pattern):
            if asset.suffix in {".html", ".css", ".js"}:
                shutil.copy(asset, site / target, follow_symlinks=False)
    binary = product / "ufb"
    run("go", "-C", work, "build", "-o", binary, "./cmd/ufb-server")
    sign(binary, "--identifier=" + RECEIVER_JOB)
    return product


def prepare(revision, inputs, suffix, build):
    tree = output("git", "ls-tree", "-r", revision, "--", *inputs)
    target = SUPPORT / (hashlib.sha256((IDENTITY + "\n" + tree).encode()).hexdigest() + suffix)
    if not target.exists():
        with tempfile.TemporaryDirectory(dir=SUPPORT) as scratch:
            work = Path(scratch)
            archive = work / "sources.tar"
            run("git", "archive", "-o", archive, revision, "--", *inputs)
            run("tar", "-xf", archive, "-C", work)
            build(work).rename(target)
    return target


def point(link, target):
    if link.resolve() == target:
        return
    with tempfile.TemporaryDirectory(dir=SUPPORT) as scratch:
        fresh = Path(scratch) / "link"
        fresh.symlink_to(target)
        fresh.replace(link)
    print(f"Staged {link.name} for the next idle restart")


def stage(revision=None):
    revision = output("git", "rev-parse", (revision or "origin/main") + "^{commit}").strip()
    root = output("git", "ls-tree", "--name-only", revision).splitlines()
    go = [name for name in root if name in GO_INPUTS or name.endswith(".go")]
    # The app watches its link, so finish both builds before moving either one.
    receiver = prepare(revision, go + STUDIO_INPUTS, ".ufb", build_receiver)
    app = prepare(revision, APP_INPUTS, "-app", build_app) / "Feedback.app"
    point(RECEIVER, receiver)
    point(APP, app)
    return revision


def signing_identity():
    if IDENTITY != "-":
        return IDENTITY
    found = re.search(r'([0-9A-F]{40}) "Apple Development', output("security", "find-identity", "-v", "-p", "codesigning"))
    if not found:
        print("No Apple Development certificate found. macOS may ask for permissions again after each update.")
    return found[1] if found else "-"


def job_target(label):
    return f"gui/{os.getuid()}/{label}"


def loaded(label):
    return not subprocess.run(["launchctl", "print", job_target(label)],
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode


def check_tools():
    for tool in ("git", "gh", "go", "xcodebuild", os.getenv("XCODEGEN", "xcodegen")):
        if not shutil.which(tool):
            raise ValueError(f"Install {tool} first")
    run("gh", "api", "repos/brandonbloom/universal-feedback", "--silent")


def check_receiver(port, directory):
    if not 49152 <= port <= 65535 or not directory.is_absolute() or directory.stat().st_mode & 0o077:
        raise ValueError("Expected a high loopback port and a private absolute feedback directory")
    listener = subprocess.run(["lsof", "-nP", f"-iTCP:{port}", "-sTCP:LISTEN", "-t"],
                              capture_output=True, text=True).stdout.split()
    if listener and not loaded(RECEIVER_JOB):
        command = output("ps", "-o", "command=", "-p", listener[0]).strip()
        raise ValueError(f"Stop the receiver on port {port} first (process {listener[0]}): {command}")


def register(label, args, **options):
    AGENTS.mkdir(parents=True, exist_ok=True)
    plist = AGENTS / (label + ".plist")
    job = dict(Label=label, ProgramArguments=args, RunAtLoad=True, **options)
    with tempfile.NamedTemporaryFile(dir=AGENTS, delete=False) as out:
        plistlib.dump(job, out)
    Path(out.name).replace(plist)
    # Leave a loaded job alone. The composer may hold an open draft.
    if not loaded(label):
        run("launchctl", "bootstrap", f"gui/{os.getuid()}", plist)


def install_composer(*options):
    register(COMPOSER_JOB, [str(APP / "Contents/MacOS/Feedback"), "-UFBManagedBuild", str(APP), *options],
             KeepAlive=True, ThrottleInterval=3, LimitLoadToSessionType="Aqua")


def install_receiver(port, directory, local_sender):
    approved = directory / "approved"
    serve = [str(RECEIVER / "ufb"), "serve", "--site", str(RECEIVER / "site"), "--port", str(port), "--dir", str(directory / "feedback")]
    if port == 57704:
        serve.append("--docs-feedback")
    if local_sender:
        approved.mkdir(mode=0o700, exist_ok=True)
        serve += ["--local-sender-dir", str(approved)]
    logs = dict(StandardOutPath=str(SUPPORT / "receiver.log"), StandardErrorPath=str(SUPPORT / "receiver.log"))
    register(RECEIVER_JOB, serve, KeepAlive=True, ThrottleInterval=3, **logs)
    install_composer("-UFBPort", str(port), "-UFBApprovalDirectory", str(approved))


def install_updater(revision):
    # Updates get their own clone, so they never touch a working checkout.
    source = SUPPORT / "source"
    if not source.exists():
        run("git", "clone", "--quiet", "--no-checkout", "--config", "credential.helper=",
            "--config", "credential.helper=!gh auth git-credential", REMOTE, source)
    for name in ("trusted_build.py", "update.py"):
        # Replacing the trust gate stays a manual step. See docs/contribute-apple.md.
        if name == "update.py" or not (SUPPORT / name).exists():
            (SUPPORT / name).write_text(output("git", "show", f"{revision}:apps/macos/{name}"))
    # Whoever installs this revision by hand vouches for it. Later ones must pass the gate.
    (SUPPORT / "verified-main").write_text(revision)
    env = {name: os.environ[name] for name in ("PATH", "XCODEGEN") if name in os.environ}
    log = str(SUPPORT / "update.log")
    register(UPDATER_JOB, ["/usr/bin/python3", "-I", str(SUPPORT / "update.py")], StartInterval=60,
             ProcessType="Background", LowPriorityIO=True, Nice=10, LimitLoadToSessionType="Aqua",
             EnvironmentVariables=dict(env, UFB_SIGN_IDENTITY=IDENTITY),
             StandardOutPath=log, StandardErrorPath=log)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--install", action="store_true")
    parser.add_argument("--port", type=int)
    parser.add_argument("--directory", type=Path)
    parser.add_argument("--tracker", help="send to this private tracker instead of a receiver on this Mac")
    parser.add_argument("--local-sender", action="store_true",
                        help="treat messages from local docs and Studio as your own (see docs/receiver.md)")
    parser.add_argument("--verified-tree")
    args = parser.parse_args()
    if args.verified_tree:
        ROOT = Path.cwd()
    if args.install and bool(args.tracker) == bool(args.port and args.directory):
        parser.error("--install requires either --tracker, or --port and --directory")
    if args.tracker and not re.fullmatch(r"https://[^/?#@\s]+/([^?#\s]+/)?", args.tracker):
        parser.error("--tracker needs an HTTPS address that ends in a slash")
    SUPPORT.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (SUPPORT / "stage.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if args.install:
            check_tools()
            if not args.tracker:
                check_receiver(args.port, args.directory)
            IDENTITY = signing_identity()
            # Like automatic updates, don't let a changed screenshot block the build.
            os.environ["UFB_SKIP_SNAPSHOTS"] = "1"
        staged = stage(args.verified_tree)
        if args.install:
            if args.tracker:
                install_composer("-UFBTracker", args.tracker)
            else:
                install_receiver(args.port, args.directory, args.local_sender)
            install_updater(staged)
