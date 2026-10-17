"""Run a command with a keystore password passed by file, never on the command line.

Usage: with_password_file.py NAME -- COMMAND [ARG ...]

The password is read from the environment variable NAME. Each {PWFILE} in the command is replaced by
the path of a private, short-lived file that holds it. The child does not inherit NAME.
"""

import os
import subprocess
import sys
import tempfile


def run(name, command, environ):
    # /dev/shm is memory-backed where it exists, so the password never reaches a disk.
    directory = "/dev/shm" if os.path.isdir("/dev/shm") else None
    descriptor, path = tempfile.mkstemp(dir=directory)  # mode 0600
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            handle.write(environ.get(name, ""))
        child_env = {key: value for key, value in environ.items() if key != name}
        return subprocess.call([path if part == "{PWFILE}" else part for part in command], env=child_env)
    finally:
        os.unlink(path)


def main(argv):
    if len(argv) < 3 or argv[1] != "--":
        print(__doc__, file=sys.stderr)
        return 2
    return run(argv[0], argv[2:], dict(os.environ))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
