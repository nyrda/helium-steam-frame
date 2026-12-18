#!/usr/bin/env python3
"""Check that patches/series applies to a Helium release, in minutes.

Without a Chromium tree: it fetches imputnet/helium-linux at the release
(with imputnet/helium as its submodule, both shallow), reads the Chromium
version Helium is on, and downloads only the files our series changes, at
that Chromium tag. On these files it does what Helium's build does to them:
the hunks of Helium's own patches that touch them, in Helium's order, then
the domain substitution if a file is in domain_substitution.list. Then our
series goes on with git apply, as build/build.sh applies it.

  build/check-patches.py              the release in helium-linux.version
  build/check-patches.py 0.24.1.1     another release

It reports which of Helium's patches touch the same files as ours. That is
no error, but such a patch is the first place to look when ours stops
applying. Exit status 0 when the whole series applies, 1 when not.
A file that cannot be fetched is an error (2), not a pass.
"""

import argparse
import base64
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request

HELIUM_LINUX = "https://github.com/imputnet/helium-linux.git"
REPO = Path(__file__).resolve().parents[1]


def git(*args, cwd=None, check=True):
    return subprocess.run(["git", *args], cwd=cwd, check=check,
                          capture_output=True, text=True)


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "check-patches"})
    with urllib.request.urlopen(request, timeout=60) as response:
        return response.read()


def chromium_file(version, name):
    """A file of Chromium at a release tag, from Gitiles or GitHub's mirror."""
    try:
        return base64.b64decode(fetch(
            f"https://chromium.googlesource.com/chromium/src/+/refs/tags/{version}/{name}?format=TEXT"),
            validate=True)
    except (urllib.error.URLError, TimeoutError, ValueError) as error:
        reason = error
    print(f"  {name}: Gitiles failed ({reason}), trying Chromium's GitHub mirror", flush=True)
    return fetch(f"https://raw.githubusercontent.com/chromium/chromium/refs/tags/{version}/{name}")


def touched(patch_text):
    """The paths a patch changes, as git apply sees them (a/ and b/ stripped)."""
    files = []
    for line in patch_text.splitlines():
        match = re.match(r"^\+\+\+ (?:b/)?(\S+)", line)
        if match and match.group(1) != "/dev/null" and match.group(1) not in files:
            files.append(match.group(1))
    return files


def series(directory):
    lines = (directory / "series").read_text().splitlines()
    return [l.strip() for l in lines if l.strip() and not l.lstrip().startswith("#")]


def fetch_helium(release, into):
    """helium-linux at the release with its helium-chromium submodule, shallow."""
    git("clone", "-q", "--depth", "1", "--branch", release, HELIUM_LINUX, str(into))
    git("submodule", "update", "-q", "--init", "--depth", "1", cwd=into)
    return into / "helium-chromium"


def apply(tree, patch, *extra):
    """git apply in tree, checked first, so that a patch goes in whole or not at all."""
    check = git("apply", "--check", *extra, str(patch), cwd=tree, check=False)
    if check.returncode != 0:
        return check.stderr.strip()
    git("apply", *extra, str(patch), cwd=tree)
    return None


def main():
    pinned = (REPO / "helium-linux.version").read_text().strip()
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("release", nargs="?", default=pinned,
                        help=f"a helium-linux release tag (default {pinned})")
    args = parser.parse_args()
    if not re.fullmatch(r"\d+(\.\d+)+", args.release):
        parser.error("release must look like 0.23.4.1")

    ours = series(REPO / "patches")
    our_files = []
    for name in ours:
        for path in touched((REPO / "patches" / name).read_text()):
            if path not in our_files:
                our_files.append(path)

    with tempfile.TemporaryDirectory(prefix="helium-check-") as directory:
        work = Path(directory)
        try:
            helium = fetch_helium(args.release, work / "helium-linux")
        except subprocess.CalledProcessError as error:
            print(f"helium-linux {args.release}: cannot fetch it: {error.stderr.strip()}")
            return 2
        chromium = (helium / "chromium_version.txt").read_text().strip()
        print(f"helium-linux {args.release} is on Chromium {chromium}", flush=True)

        tree = work / "tree"
        git("init", "-q", str(tree))
        for path in our_files:
            try:
                data = chromium_file(chromium, path)
            except (urllib.error.URLError, TimeoutError) as error:
                print(f"{path}: cannot fetch it at {chromium}: {error}")
                return 2
            target = tree / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)

        # Helium's patches on these files, as its build applies them first.
        failed = False
        overlaps = []
        for name in series(helium / "patches"):
            patch = helium / "patches" / name
            common = [p for p in touched(patch.read_text(errors="replace")) if p in our_files]
            if not common:
                continue
            overlaps.append((name, common))
            include = [f"--include={p}" for p in common]
            error = apply(tree, patch, *include)
            if error:
                print(f"Helium's {name} does not apply to {', '.join(common)} here: {error}")
                failed = True

        # Helium's domain substitution, on the files it lists.
        listed = set((helium / "domain_substitution.list").read_text().split())
        regexes = []
        for line in (helium / "domain_regex.list").read_text().splitlines():
            if line:
                pattern, replacement = line.split("#")
                regexes.append((re.compile(pattern), replacement))
        for path in our_files:
            if path not in listed:
                continue
            text = (tree / path).read_text()
            changed = 0
            for pattern, replacement in regexes:
                text, count = pattern.subn(replacement, text)
                changed += count
            (tree / path).write_text(text)
            print(f"{path}: in Helium's domain substitution, {changed} replacements", flush=True)

        if overlaps:
            for name, common in overlaps:
                print(f"Helium's {name} changes {', '.join(common)} too", flush=True)
        else:
            print("No patch of Helium changes a file of our series", flush=True)

        for name in ours:
            error = apply(tree, REPO / "patches" / name)
            if error:
                print(f"{name}: does NOT apply to Helium {args.release}:\n{error}")
                failed = True
                break
            print(f"{name}: applies", flush=True)
        if not failed:
            # build.sh takes the series out again in reverse order when it changes.
            for name in reversed(ours):
                error = apply(tree, REPO / "patches" / name, "--reverse")
                if error:
                    print(f"{name}: does not come out again: {error}")
                    failed = True
                    break

    if failed:
        return 1
    print(f"The series ({len(ours)} patches) applies to Helium {args.release} (Chromium {chromium})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
