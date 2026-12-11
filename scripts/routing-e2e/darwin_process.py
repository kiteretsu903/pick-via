"""Minimal macOS process inspection and identity helpers for routing-e2e drivers."""

from __future__ import annotations

import ctypes
import dataclasses
import errno
import hashlib
import os
import pathlib
import signal
import struct
import subprocess
import sys
import time


_SCRIPT_DIR = pathlib.Path(__file__).resolve().parent
_REPOSITORY_ROOT = _SCRIPT_DIR.parent.parent


class _IdentityInspectionError(RuntimeError):
    pass


class _ProcessDisappeared(Exception):
    pass


@dataclasses.dataclass(frozen=True)
class ProcessIdentity:
    pid: int
    parent_pid: int
    start_seconds: int
    start_microseconds: int
    executable: pathlib.Path

    @property
    def generation_key(self):
        return (
            self.pid,
            self.start_seconds,
            self.start_microseconds,
            self.executable,
        )


class _ProcBSDInfo(ctypes.Structure):
    _fields_ = [
        ("pbi_flags", ctypes.c_uint32),
        ("pbi_status", ctypes.c_uint32),
        ("pbi_xstatus", ctypes.c_uint32),
        ("pbi_pid", ctypes.c_uint32),
        ("pbi_ppid", ctypes.c_uint32),
        ("pbi_uid", ctypes.c_uint32),
        ("pbi_gid", ctypes.c_uint32),
        ("pbi_ruid", ctypes.c_uint32),
        ("pbi_rgid", ctypes.c_uint32),
        ("pbi_svuid", ctypes.c_uint32),
        ("pbi_svgid", ctypes.c_uint32),
        ("rfu_1", ctypes.c_uint32),
        ("pbi_comm", ctypes.c_char * 16),
        ("pbi_name", ctypes.c_char * 32),
        ("pbi_nfiles", ctypes.c_uint32),
        ("pbi_pgid", ctypes.c_uint32),
        ("pbi_pjobc", ctypes.c_uint32),
        ("e_tdev", ctypes.c_uint32),
        ("e_tpgid", ctypes.c_uint32),
        ("pbi_nice", ctypes.c_int32),
        ("pbi_start_tvsec", ctypes.c_uint64),
        ("pbi_start_tvusec", ctypes.c_uint64),
    ]


def _load_libproc():
    library = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True)
    library.proc_pidpath.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32]
    library.proc_pidpath.restype = ctypes.c_int
    library.proc_pidinfo.argtypes = [
        ctypes.c_int,
        ctypes.c_int,
        ctypes.c_uint64,
        ctypes.c_void_p,
        ctypes.c_int,
    ]
    library.proc_pidinfo.restype = ctypes.c_int
    return library


def _raise_identity_query_failure(pid):
    error_number = ctypes.get_errno()
    if error_number == errno.ESRCH:
        raise _ProcessDisappeared
    if error_number == 0:
        try:
            os.kill(pid, 0)
        except ProcessLookupError as error:
            raise _ProcessDisappeared from error
        except PermissionError:
            pass
        except OSError as error:
            if error.errno == errno.ESRCH:
                raise _ProcessDisappeared from error
            raise _IdentityInspectionError from error
    raise _IdentityInspectionError


def process_invocation(pid):
    # XNU returns argc, the executable path, alignment padding, then NUL-delimited argv and environment.
    sysctl = ctypes.CDLL(None, use_errno=True).sysctl
    sysctl.argtypes = [
        ctypes.POINTER(ctypes.c_int),
        ctypes.c_uint,
        ctypes.c_void_p,
        ctypes.POINTER(ctypes.c_size_t),
        ctypes.c_void_p,
        ctypes.c_size_t,
    ]
    mib = (ctypes.c_int * 3)(1, 49, pid)  # CTL_KERN, KERN_PROCARGS2
    size = ctypes.c_size_t()
    if sysctl(mib, len(mib), None, ctypes.byref(size), None, 0) != 0 or not size.value:
        raise OSError("Could not size the process argument vector.")
    buffer = ctypes.create_string_buffer(size.value)
    if sysctl(mib, len(mib), buffer, ctypes.byref(size), None, 0) != 0:
        raise OSError("Could not read the process argument vector.")
    (argc,) = struct.unpack_from("=i", buffer)
    _, terminator, payload = buffer.raw[struct.calcsize("=i") : size.value].partition(b"\0")
    arguments = payload.lstrip(b"\0").split(b"\0", argc)
    if not terminator or argc < 1 or len(arguments) != argc + 1:
        raise ValueError("Invalid process argument vector.")
    environment = {}
    for entry in arguments[argc].split(b"\0"):
        if not entry:
            break
        key, separator, value = entry.partition(b"=")
        if separator:
            name = os.fsdecode(key)
            if name in environment:
                raise ValueError("Invalid duplicate process environment entry.")
            environment[name] = os.fsdecode(value)
    return [os.fsdecode(value) for value in arguments[:argc]], environment


def _darwin_process_identity(pid, library=None):
    try:
        library = library or _load_libproc()
        path_buffer = ctypes.create_string_buffer(4_096)
        ctypes.set_errno(0)
        if library.proc_pidpath(pid, path_buffer, len(path_buffer)) <= 0:
            _raise_identity_query_failure(pid)
        info = _ProcBSDInfo()
        ctypes.set_errno(0)
        if library.proc_pidinfo(
            pid, 3, 0, ctypes.byref(info), ctypes.sizeof(info)
        ) != ctypes.sizeof(info):
            _raise_identity_query_failure(pid)
        return ProcessIdentity(
            pid=pid,
            parent_pid=int(info.pbi_ppid),
            start_seconds=int(info.pbi_start_tvsec),
            start_microseconds=int(info.pbi_start_tvusec),
            executable=pathlib.Path(os.fsdecode(path_buffer.value)),
        )
    except (_ProcessDisappeared, _IdentityInspectionError):
        raise
    except (OSError, ValueError, TypeError) as error:
        raise _IdentityInspectionError from error


def _target_generation_is_live(identity, executable):
    expected = pathlib.Path(executable)
    try:
        current = _darwin_process_identity(identity.pid)
    except _ProcessDisappeared:
        return False
    return (
        current.executable == expected
        and current.generation_key == identity.generation_key
    )


def _terminate_exact_browser_process(identity, executable, cleanup_deadline):
    expected = pathlib.Path(executable)
    if not _target_generation_is_live(identity, expected):
        return True
    if time.monotonic() >= cleanup_deadline:
        return False
    try:
        os.kill(identity.pid, signal.SIGTERM)
    except ProcessLookupError:
        return True
    while time.monotonic() < cleanup_deadline:
        if not _target_generation_is_live(identity, expected):
            return True
        remaining = cleanup_deadline - time.monotonic()
        if remaining > 0:
            time.sleep(min(0.02, remaining))
    return not _target_generation_is_live(identity, expected)


def _derived_profile_target_id(bundle_identifier, strategy, root, mode):
    if strategy == "chromium":
        identity = "PickVia E2E"
    elif strategy == "firefox":
        profile_path = pathlib.Path(root) / "PickVia E2E"
        if (
            sys.platform == "darwin"
            and profile_path.is_relative_to("/private/tmp")
            and profile_path.is_dir()
        ):
            fixture_relative_path = profile_path.relative_to("/private/tmp")
            profile_path = pathlib.Path("/tmp") / fixture_relative_path
        digest = hashlib.sha256(os.fspath(profile_path).encode("utf-8")).hexdigest()
        identity = f"firefox-profile-v1:{digest}"
    else:
        raise ValueError("invalid profile strategy")
    return f"{bundle_identifier}|{identity}|{mode}"


def _validate_running_browser_code(
    process_identifier,
    expected_code_path,
    expected_executable,
    expected_bundle_identifier,
):
    source = _SCRIPT_DIR / "browser_code_identity.swift"
    build_dir = _REPOSITORY_ROOT / ".build-e2e"
    build_dir.mkdir(parents=True, exist_ok=True)
    binary = build_dir / "browser_code_identity"
    if not binary.is_file() or source.stat().st_mtime > binary.stat().st_mtime:
        subprocess.run(
            ["/usr/bin/swiftc", "-O", os.fspath(source), "-o", os.fspath(binary)],
            check=True,
            timeout=60,
        )
    result = subprocess.run(
        [
            os.fspath(binary),
            str(process_identifier),
            os.fspath(expected_code_path),
            os.fspath(expected_executable),
            expected_bundle_identifier,
        ],
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=15,
    )
    if result.returncode != 0 or result.stdout != "OK\n":
        raise _IdentityInspectionError(
            result.stderr.strip() or f"browser_code_identity exited {result.returncode}"
        )
