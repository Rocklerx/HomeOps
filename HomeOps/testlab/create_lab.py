"""Create the isolated HomeOps WSL test lab distro.

Downloads the official Ubuntu Base 24.04 rootfs, verifies its SHA-256 against
Canonical's SHA256SUMS, and imports it as a new WSL distro named HomeOpsTestLab.
The user's existing WSL distros are not touched.
Remove the lab at any time with:  wsl --unregister HomeOpsTestLab
"""
import hashlib
import os
import subprocess
import sys
import urllib.request

BASE = "https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/"
TARBALL = "ubuntu-base-24.04.5-base-amd64.tar.gz"
LAB_DIR = os.path.join(os.environ["USERPROFILE"], "homeops-toolchain", "testlab")
DISTRO = "HomeOpsTestLab"


def main():
    os.makedirs(LAB_DIR, exist_ok=True)
    tar_path = os.path.join(LAB_DIR, TARBALL)
    sums = urllib.request.urlopen(BASE + "SHA256SUMS", timeout=60).read().decode()
    expected = None
    for line in sums.splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[1].lstrip("*") == TARBALL:
            expected = parts[0]
    if not expected:
        sys.exit("checksum for tarball not found")
    if not os.path.exists(tar_path):
        print("downloading", TARBALL, flush=True)
        urllib.request.urlretrieve(BASE + TARBALL, tar_path)
    digest = hashlib.sha256(open(tar_path, "rb").read()).hexdigest()
    if digest != expected:
        os.remove(tar_path)
        sys.exit(f"SHA-256 mismatch: {digest} != {expected}")
    print("rootfs verified", digest, flush=True)
    existing = subprocess.run(["wsl", "-l", "-q"], capture_output=True).stdout.decode("utf-16-le", "ignore")
    if DISTRO in existing:
        print("distro already exists", flush=True)
    else:
        vhd_dir = os.path.join(LAB_DIR, "vhd")
        os.makedirs(vhd_dir, exist_ok=True)
        r = subprocess.run(["wsl", "--import", DISTRO, vhd_dir, tar_path, "--version", "2"], capture_output=True)
        print("import exit", r.returncode, r.stdout.decode("utf-16-le", "ignore"), r.stderr.decode("utf-16-le", "ignore"), flush=True)
        if r.returncode != 0:
            sys.exit(1)
    print("LAB_CREATED", flush=True)


if __name__ == "__main__":
    main()
