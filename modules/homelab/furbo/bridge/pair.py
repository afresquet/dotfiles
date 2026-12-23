"""Pair interactively without replacing a working session on failure."""

import asyncio
import builtins
import getpass
import os
import sys
import warnings

import furbo_p2p as fp
from settings import camera_id, configure, credentials


def verification_code(_prompt):
    code = getpass.getpass("Emailed Furbo verification code (hidden): ").strip()
    if not code:
        raise KeyboardInterrupt
    return code


def pair():
    os.umask(0o077)
    warnings.simplefilter("error", getpass.GetPassWarning)
    if not sys.stdin.isatty():
        sys.exit("Pair from an interactive terminal")
    value = credentials()
    configure(fp, value)
    original = fp.SESSION_FILE
    candidate = original.with_name("pairing.json")
    fp.SESSION_FILE = candidate
    fp.PENDING_FILE = original.with_name("pairing.pending.json")
    builtins.input = verification_code
    try:
        session = asyncio.run(fp.cloud_login())
        camera_id(session["devices"])
        candidate.replace(original)
    finally:
        candidate.unlink(missing_ok=True)
    print("Paired one Furbo 360.")


if __name__ == "__main__":
    try:
        pair()
    except (KeyboardInterrupt, EOFError):
        sys.exit("Pairing cancelled")
    except Exception as exc:
        sys.exit(f"Pairing failed ({type(exc).__name__}). Check credentials, MFA and camera count.")
