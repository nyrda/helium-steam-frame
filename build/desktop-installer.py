# Installer that build/release.sh writes into Install-Helium-Frame.desktop.
#
# The .desktop file holds a #@ line of JSON (the release address and the
# public release key) and this script in #> lines. Lines that begin with #
# are comments to the desktop entry. Its Exec line runs python3 on the #>
# lines and passes the path of the file (%k), so a click in Plasma's file
# manager or in the browser's downloads installs Helium without a terminal.
# The Exec trick comes from VideoFrameVR's installer.
#
# The script fetches the newest release the way frame/update.sh does:
# helium-frame.release and its signature first, checked against the key in
# the #@ line, then the installer and the build, checked against the SHA-256
# sums the signed file names. The work is done by frame/install.sh and
# ~/.local/share/helium-frame/uninstall.sh, as from a terminal. The dialogs
# are zenity's.
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

TITLE = "Helium for the Steam Frame"
NAMESPACE = "helium-frame-release"
HOME = os.path.expanduser("~")
STATE = os.path.join(HOME, ".local", "share", "helium-frame")
LOG = os.path.join(HOME, ".cache", "helium-frame", "install.log")


def zenity(*args):
    return subprocess.run(["zenity", "--title", TITLE, "--width", "460", "--no-markup", *args],
                          capture_output=True, text=True)


def fail(text):
    zenity("--error", "--text", text)
    sys.exit(1)


def save_log(output):
    os.makedirs(os.path.dirname(LOG), exist_ok=True)
    with open(LOG, "w") as log:
        log.write(output)


def log_tail(output, lines=12):
    return "\n".join(output.strip().splitlines()[-lines:])


def installed_version():
    current = os.path.join(HOME, "helium-frame", "current")
    if os.path.isfile(os.path.join(STATE, "uninstall.sh")) and os.path.islink(current):
        return os.path.basename(os.readlink(current))
    return None


def update_answered():
    try:
        with open(os.path.join(STATE, "update.conf")) as conf:
            return any(line.startswith("auto=") and line.strip() != "auto=" for line in conf)
    except OSError:
        return False


class Progress:
    """A zenity progress window, fed through its standard input."""

    def __init__(self, text):
        self.window = subprocess.Popen(
            ["zenity", "--progress", "--auto-close", "--no-cancel", "--title", TITLE,
             "--width", "460", "--text", text], stdin=subprocess.PIPE, text=True)

    def send(self, line):
        try:
            self.window.stdin.write(line + "\n")
            self.window.stdin.flush()
        except (BrokenPipeError, OSError):
            pass

    def text(self, text):
        self.send("# " + text)

    def percent(self, value):
        self.send(str(max(0, min(99, int(value)))))

    def pulsate(self):
        self.send("pulsate:true")

    def close(self):
        if self.window.stdin.closed:
            return
        self.send("100")
        try:
            self.window.stdin.close()
        except OSError:
            pass
        self.window.wait()


def download(url, target, progress=None, label=""):
    request = urllib.request.Request(url, headers={"User-Agent": "helium-frame-installer"})
    with urllib.request.urlopen(request, timeout=60) as response, open(target, "wb") as out:
        total = int(response.headers.get("Content-Length") or 0)
        done = 0
        shown = -1
        while chunk := response.read(1 << 16):
            out.write(chunk)
            done += len(chunk)
            if progress is not None and total:
                percent = done * 100 // total
                if percent != shown:
                    shown = percent
                    progress.percent(percent)
                    progress.text(f"{label} ({done >> 20} of {total >> 20} MB)")


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as source:
        while chunk := source.read(1 << 20):
            digest.update(chunk)
    return digest.hexdigest()


def fetch_release(meta, workdir, progress):
    """Downloads and checks the newest release, returns (id, archive path)."""
    url = meta["url"].rstrip("/")
    manifest = os.path.join(workdir, "helium-frame.release")
    progress.text("Looking for the newest version")
    download(f"{url}/helium-frame.release", manifest)
    download(f"{url}/helium-frame.release.sig", manifest + ".sig")
    signers = os.path.join(workdir, "allowed_signers")
    with open(signers, "w") as out:
        out.write(f'{NAMESPACE} namespaces="{NAMESPACE}" {meta["key"]}\n')
    with open(manifest, "rb") as source:
        check = subprocess.run(["ssh-keygen", "-Y", "verify", "-f", signers, "-I", NAMESPACE,
                                "-n", NAMESPACE, "-s", manifest + ".sig"],
                               stdin=source, capture_output=True, text=True)
    if check.returncode != 0:
        raise RuntimeError("The signature of the release does not match this project's key, "
                           "so nothing was installed.")
    fields = {}
    with open(manifest) as source:
        for line in source:
            key, _, value = line.partition(": ")
            fields[key] = value.split()
    try:
        release_id = fields["id"][0]
        archive_name, archive_sum = fields["archive"]
        installer_name, installer_sum = fields["installer"]
    except (KeyError, ValueError, IndexError):
        raise RuntimeError("The release description is not in the expected form.")
    for name in (archive_name, installer_name):
        if "/" in name or name.startswith("."):
            raise RuntimeError("The release names an unexpected file.")

    installer = os.path.join(workdir, installer_name)
    download(f"{url}/{installer_name}", installer)
    archive = os.path.join(workdir, archive_name)
    progress.percent(0)
    download(f"{url}/{archive_name}", archive, progress, f"Downloading Helium {release_id}")
    progress.pulsate()
    progress.text("Checking the download")
    if sha256(installer) != installer_sum or sha256(archive) != archive_sum:
        raise RuntimeError("The download does not match the signed release. Try again later.")
    with tarfile.open(installer) as tar:
        tar.extractall(workdir, filter="data")
    return release_id, archive


def newest_id(meta, workdir):
    """The id of the newest release, unchecked, only for the first question."""
    target = os.path.join(workdir, "peek.release")
    try:
        download(meta["url"].rstrip("/") + "/helium-frame.release", target)
        with open(target) as source:
            for line in source:
                if line.startswith("id: "):
                    return line[4:].strip()
    except OSError:
        return None
    return None


def uninstall(have):
    answer = zenity("--question", "--ok-label", "Uninstall", "--cancel-label", "Cancel",
                    "--extra-button", "Uninstall and delete the profile",
                    "--text", f"Remove Helium {have} from this Frame?\n\n"
                    "The Steam library entry, the menu entry and the update timer go too. "
                    "Your profile (bookmarks, passwords, history) stays in "
                    "~/.config/helium-frame unless you delete it too.")
    if answer.returncode == 0:
        args = []
    elif answer.stdout.strip() == "Uninstall and delete the profile":
        args = ["--remove-profile"]
    else:
        return
    result = subprocess.run(["bash", os.path.join(STATE, "uninstall.sh"), *args],
                            stdin=subprocess.DEVNULL, capture_output=True, text=True)
    output = result.stdout + result.stderr
    if result.returncode == 3:
        fail("Helium is open. Close it and open this installer again.")
    if result.returncode != 0:
        save_log(output)
        fail(f"Uninstalling failed:\n\n{log_tail(output)}\n\nThe whole output is in {LOG}.")
    zenity("--info", "--text", log_tail(output, 3))


def main():
    if shutil.which("zenity") is None:
        subprocess.run(["notify-send", TITLE, "This installer needs zenity, which is missing."])
        sys.exit(1)
    meta = None
    with open(sys.argv[1], "rb") as source:
        for line in source:
            if line.startswith(b"#@"):
                meta = json.loads(line[2:])
                break
    if meta is None:
        fail("The installer file is damaged. Download it again.")
    if os.uname().machine != "aarch64":
        fail("This installer is for the Steam Frame only.")

    with tempfile.TemporaryDirectory(prefix="helium-frame-install.") as workdir:
        have = installed_version()
        want = newest_id(meta, workdir)
        if want is None:
            fail("Could not reach the release page. Check the network and try again.")
        if have is None:
            text = (f"Install Helium {want}?\n\n"
                    "It downloads about 115 MB and goes into your home folder beside any other "
                    "browser, with a profile of its own. It gets an entry in the Steam library "
                    "and the application menu, and does not become the default browser.")
            ok = "Install"
        elif have == want:
            text = f"Helium {want} is installed, the newest version."
            ok = "Reinstall"
        else:
            text = f"Helium {have} is installed. Update it to {want}?"
            ok = "Update"
        args = ["--question", "--ok-label", ok, "--cancel-label", "Cancel", "--text", text]
        if have is not None:
            args += ["--extra-button", "Uninstall"]
        answer = zenity(*args)
        if answer.returncode != 0:
            if answer.stdout.strip() == "Uninstall":
                uninstall(have)
            return

        auto = None
        if not update_answered():
            auto = zenity("--question", "--ok-label", "Yes", "--cancel-label", "No",
                          "--text", "Look for new versions of Helium once a day and install "
                          "them?\n\nNew versions are checked against this project's signing "
                          "key before they are installed. While Helium is open, a new version "
                          "waits for its next start.").returncode == 0

        progress = Progress("Looking for the newest version")
        try:
            try:
                release_id, archive = fetch_release(meta, workdir, progress)
            except RuntimeError as error:
                progress.close()
                fail(str(error))
            except OSError as error:
                progress.close()
                fail(f"The download failed: {error}\n\nCheck the network and try again.")
            progress.text(f"Installing Helium {release_id}")
            command = ["bash", os.path.join(workdir, "frame", "install.sh"), archive]
            if auto is not None:
                command.append("--auto-update" if auto else "--no-auto-update")
            result = subprocess.run(command, stdin=subprocess.DEVNULL,
                                    capture_output=True, text=True)
        finally:
            progress.close()

    output = result.stdout + result.stderr
    save_log(output)
    if result.returncode != 0:
        fail(f"Installing failed:\n\n{log_tail(output)}\n\nThe whole output is in {LOG}.")
    lines = [f"Helium {release_id} is installed. Start it from the Steam library or the "
             "application menu."]
    if "Helium is running" in output:
        lines = [f"Helium {release_id} is installed. Helium is open, so the new version "
                 "starts the next time you open it."]
    if "Could not add the Steam library entry" in output:
        lines.append("The Steam library entry could not be added. In Steam, use Games > "
                     "Add a Non-Steam Game to My Library and pick Helium.")
    zenity("--info", "--text", "\n\n".join(lines))


main()
