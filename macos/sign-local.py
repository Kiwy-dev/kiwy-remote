"""Sign the private Mac build without passing key data in arguments, files or logs."""
import base64
import hashlib
import os
from pathlib import Path
import re
import stat
import subprocess
import sys


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def sign(app):
    home = Path.home()
    tool = home / ".local/libexec/kiwy-remote/rcodesign"
    source = home / ".credentials/kiwy-remote-signing.env"
    require(tool.is_file(), "Falta rcodesign en ~/.local/libexec/kiwy-remote/.")
    # Check the signer before reading the key. This build uses the official arm64 release.
    verify = ["/usr/bin/codesign", "--verify", "--strict"]
    subprocess.run(verify + ['-R=anchor apple generic and certificate leaf[subject.OU] = "MK22MZP987"', tool],
                   check=True)
    require(app.is_dir() and not app.is_symlink() and app.name == "Kiwy Remote.app",
            "Se requiere el paquete de Kiwy Remote.")
    for path in (source.parent, source):
        meta = path.lstat()
        require(meta.st_uid == os.getuid() and meta.st_mode & 0o077 == 0 and not stat.S_ISLNK(meta.st_mode),
                "Revisa el propietario y los permisos privados de la firma local.")
    with os.fdopen(os.open(source, os.O_RDONLY | os.O_NOFOLLOW), "rb") as handle:
        lines = [line.partition(b"=")[2].strip() for line in handle if line.startswith(b"KIWY_REMOTE_SIGNING_PEM_B64=")]
    require(len(lines) == 1, "Falta la identidad local de Kiwy Remote o está duplicada.")
    pem = base64.b64decode(lines[0], validate=True)
    certificates = re.findall(rb"-----BEGIN CERTIFICATE-----(.*?)-----END CERTIFICATE-----", pem, re.S)
    require(len(certificates) == 1 and pem.count(b"-----BEGIN PRIVATE KEY-----") == 1,
            "Firma local incompleta.")
    # macOS encodes certificate fingerprints in designated requirements using SHA-1.
    fingerprint = hashlib.sha1(base64.b64decode(certificates[0])).hexdigest()
    result = subprocess.run([tool, "-C", "/dev/null", "sign", "--timestamp-url", "none",
                             "--binary-identifier", "Contents/MacOS/dev.kiwy.remote.input:dev.kiwy.remote.input",
                             "--pem-file", "/dev/stdin", app], input=pem, capture_output=True,
                            env={"HOME": str(home), "PATH": "/usr/bin:/bin"})
    require(result.returncode == 0, "rcodesign no pudo firmar el paquete local.")
    helper = app / "Contents/MacOS/dev.kiwy.remote.input"
    helper_requirement = 'identifier "dev.kiwy.remote.input" and certificate leaf = H"' + fingerprint + '"'
    subprocess.run(verify + ["-R=" + helper_requirement, helper], check=True)
    requirement = 'identifier "dev.kiwy.remote" and certificate leaf = H"' + fingerprint + '"'
    subprocess.run(verify + ["-R=" + requirement, app], check=True)
    description = subprocess.check_output(["/usr/bin/codesign", "-dr", "-", app], stderr=subprocess.STDOUT)
    dr = description.decode().split("designated => ")[-1].strip().lower()
    require('identifier "dev.kiwy.remote"' in dr and fingerprint in dr and 'cdhash' not in dr,
            "La firma local no tiene una identidad estable.")
    subprocess.run(verify + ["--deep", app], check=True)


if __name__ == "__main__":
    sign(Path(sys.argv[1]).absolute())
