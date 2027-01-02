#!/usr/bin/env python3
"""Config-driven local macOS release prototype: verify, notarize, package, sign appcast.

Designed around release.toml so the same flow can be extracted into a shared
multi-app CLI after piloting PickVia and Mac Taskbar.
"""

from __future__ import annotations

import argparse
from email.utils import formatdate
import hashlib
import html
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parent.parent
SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"


def run(
    cmd: list[str],
    *,
    cwd: Path = ROOT,
    capture: bool = False,
    env: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        cmd,
        cwd=cwd,
        env=env,
        text=True,
        capture_output=capture,
    )
    if result.returncode != 0:
        detail = ""
        if capture:
            detail = (result.stderr or result.stdout or "").strip()
        raise RuntimeError(f"Command failed ({result.returncode}): {' '.join(cmd)}" + (f"\n{detail}" if detail else ""))
    return result


def load_config(path: Path) -> dict:
    with path.open("rb") as handle:
        return tomllib.load(handle)


def find_sparkle_tool(name: str, repo_root: Path = ROOT) -> Path:
    candidates = [
        repo_root / ".build/artifacts/sparkle/Sparkle/bin" / name,
        Path(shutil.which(name) or ""),
    ]
    for candidate in candidates:
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return candidate
    raise RuntimeError(f"Could not find Sparkle CLI tool '{name}'. Run 'swift package resolve' first.")


def read_info_plist(app: Path) -> dict:
    plist_path = app / "Contents/Info.plist"
    if not plist_path.is_file():
        raise RuntimeError(f"Missing Info.plist: {plist_path}")
    return plistlib.loads(plist_path.read_bytes())


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def write_sha256(path: Path) -> Path:
    checksum = sha256_file(path)
    out = path.with_name(path.name + ".sha256")
    out.write_text(f"{checksum}  {path.name}\n", encoding="utf-8")
    return out


def list_developer_id_identities(team_id: str) -> list[tuple[str, str]]:
    out = run(["/usr/bin/security", "find-identity", "-v", "-p", "codesigning"], capture=True).stdout
    identities: list[tuple[str, str]] = []
    for raw_line in out.splitlines():
        line = raw_line.strip()
        if "Developer ID Application:" not in line or f"({team_id})" not in line:
            continue
        parts = line.split(None, 2)
        if len(parts) < 3:
            continue
        sha1 = parts[1].strip()
        common_name = parts[2].strip().strip('"')
        identities.append((sha1, common_name))
    return identities


def resolve_signing_identity(config: dict) -> str:
    team_id = config["app"]["team_id"]
    dev_ids = list_developer_id_identities(team_id)
    if not dev_ids:
        raise RuntimeError(
            f"No valid 'Developer ID Application' codesigning identity found in keychain for team {team_id}."
        )

    def match_developer_id(candidate: str) -> str | None:
        normalized = candidate.strip()
        for sha1, common_name in dev_ids:
            if normalized.upper() == sha1.upper() or normalized == common_name:
                return sha1
        return None

    signing_cfg = config.get("signing", {})
    env_name = signing_cfg.get("identity_env")
    if env_name and os.environ.get(env_name):
        requested = os.environ[env_name].strip()
        matched = match_developer_id(requested)
        if matched:
            return matched
        raise RuntimeError(
            f"{env_name}={requested!r} is not a valid 'Developer ID Application' identity for team {team_id}."
        )

    # Local dev workspaces commonly pin an Apple Development identity in .signing-identity;
    # only honor that file here when it points to a Developer ID Application identity.
    id_file = signing_cfg.get("identity_file")
    if id_file:
        path = ROOT / id_file
        if path.is_file():
            value = path.read_text(encoding="utf-8").strip()
            if value:
                matched = match_developer_id(value)
                if matched:
                    return matched

    if len(dev_ids) == 1:
        return dev_ids[0][0]
    raise RuntimeError(
        f"Multiple 'Developer ID Application' identities found for team {team_id}; "
        f"set {env_name or 'signing identity'} explicitly."
    )


def verify_dmg_signature(dmg_path: Path, team_id: str) -> None:
    run(["/usr/bin/codesign", "--verify", "--strict", str(dmg_path)], capture=True)
    details = run(["/usr/bin/codesign", "-dv", "--verbose=4", str(dmg_path)], capture=True).stderr
    if "Authority=Developer ID Application:" not in details:
        raise RuntimeError(f"{dmg_path.name} is not signed with a Developer ID Application certificate.")
    if f"TeamIdentifier={team_id}" not in details:
        raise RuntimeError(f"{dmg_path.name} TeamIdentifier does not match {team_id}.")
    if "Timestamp=" not in details:
        raise RuntimeError(f"Secure Apple timestamp is missing from {dmg_path.name} signature.")


def verify_bundle(config: dict, app: Path, *, require_developer_id: bool = True) -> dict:
    if not app.is_dir():
        raise RuntimeError(f"Missing app bundle: {app}")

    info = read_info_plist(app)
    app_cfg = config["app"]
    sparkle_cfg = config["sparkle"]

    if info.get("CFBundleIdentifier") != app_cfg["bundle_id"]:
        raise RuntimeError(f"Bundle ID mismatch: {info.get('CFBundleIdentifier')!r} != {app_cfg['bundle_id']!r}")
    if info.get("LSMinimumSystemVersion") != app_cfg["min_macos"]:
        raise RuntimeError(
            f"LSMinimumSystemVersion mismatch: {info.get('LSMinimumSystemVersion')!r} != {app_cfg['min_macos']!r}"
        )
    if not info.get("CFBundleShortVersionString") or not info.get("CFBundleVersion"):
        raise RuntimeError("Missing CFBundleShortVersionString or CFBundleVersion.")

    # Verify Sparkle security & zero-telemetry invariants.
    expected_plist = {
        "SUFeedURL": sparkle_cfg["feed_url"],
        "SUPublicEDKey": sparkle_cfg["public_key"],
        "SUEnableSystemProfiling": False,
        "SUAutomaticallyUpdate": False,
        "SUAllowsAutomaticUpdates": False,
        "SUVerifyUpdateBeforeExtraction": True,
        "SURequireSignedFeed": bool(sparkle_cfg.get("require_signed_feed", True)),
        "SURequireFeedBundleIdentifier": bool(sparkle_cfg.get("require_feed_bundle_identifier", True)),
    }
    for key, expected in expected_plist.items():
        if info.get(key) != expected:
            raise RuntimeError(f"Info.plist {key} mismatch: {info.get(key)!r} != {expected!r}")

    run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)], capture=True)
    details = run(["/usr/bin/codesign", "-dv", "--verbose=4", str(app)], capture=True).stderr
    if require_developer_id:
        if "Authority=Developer ID Application:" not in details:
            raise RuntimeError("App is not signed with a Developer ID Application certificate.")
        if f"TeamIdentifier={app_cfg['team_id']}" not in details:
            raise RuntimeError(f"App TeamIdentifier does not match {app_cfg['team_id']}.")
        if "flags=" not in details or "runtime" not in details:
            raise RuntimeError("Hardened runtime flag is missing from app signature.")
        if "Timestamp=" not in details:
            raise RuntimeError("Secure Apple timestamp is missing from app signature.")

    return info


def notarize_artifact(artifact: Path, profile: str) -> None:
    result = subprocess.run(
        [
            "/usr/bin/xcrun",
            "notarytool",
            "submit",
            str(artifact),
            "--keychain-profile",
            profile,
            "--wait",
            "--output-format",
            "json",
        ],
        text=True,
        capture_output=True,
    )
    payload = {}
    if result.stdout.strip():
        try:
            payload = json.loads(result.stdout)
        except json.JSONDecodeError:
            pass
    status = payload.get("status")
    submission_id = payload.get("id")
    if result.returncode != 0 or status != "Accepted":
        log_detail = ""
        if submission_id:
            log_run = subprocess.run(
                ["/usr/bin/xcrun", "notarytool", "log", submission_id, "--keychain-profile", profile],
                text=True,
                capture_output=True,
            )
            log_detail = (log_run.stdout or log_run.stderr).strip()
        raise RuntimeError(
            f"Notarization failed for {artifact.name} (status={status!r}, id={submission_id!r}).\n"
            f"{result.stdout.strip()}\n{result.stderr.strip()}\n{log_detail}"
        )


def staple_and_validate(target: Path) -> None:
    run(["/usr/bin/xcrun", "stapler", "staple", str(target)], capture=True)
    run(["/usr/bin/xcrun", "stapler", "validate", str(target)], capture=True)


def zip_app_bundle(app: Path, zip_path: Path) -> None:
    zip_path.parent.mkdir(parents=True, exist_ok=True)
    if zip_path.exists():
        zip_path.unlink()
    run(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(app), str(zip_path)], capture=True)


def verify_sparkle_public_key(config: dict, info: dict) -> None:
    sparkle_cfg = config["sparkle"]
    account = sparkle_cfg["keychain_account"]
    config_key = str(sparkle_cfg["public_key"]).strip()
    plist_key = str(info.get("SUPublicEDKey") or "").strip()
    generate_keys = find_sparkle_tool("generate_keys")
    keychain_key = run([str(generate_keys), "--account", account, "-p"], capture=True).stdout.strip()
    if not keychain_key:
        raise RuntimeError(f"Sparkle generate_keys returned an empty public key for keychain account {account!r}.")
    if keychain_key != config_key:
        raise RuntimeError(
            f"Keychain Sparkle public key for {account!r} ({keychain_key!r}) does not match "
            f"release.toml sparkle.public_key ({config_key!r})."
        )
    if keychain_key != plist_key:
        raise RuntimeError(
            f"Keychain Sparkle public key for {account!r} ({keychain_key!r}) does not match "
            f"Info.plist SUPublicEDKey ({plist_key!r})."
        )


def sign_archive_eddsa(zip_path: Path, account: str) -> str:
    sign_update = find_sparkle_tool("sign_update")
    signature = run(
        [str(sign_update), "--account", account, "-p", str(zip_path)],
        capture=True,
    ).stdout.strip()
    if not signature:
        raise RuntimeError(f"sign_update returned an empty signature for {zip_path}")
    run([str(sign_update), "--account", account, "--verify", str(zip_path), signature], capture=True)
    return signature


def _render_inline_markdown(text: str) -> str:
    parts: list[str] = []
    pos = 0
    for match in re.finditer(r"`([^`]+)`", text):
        if match.start() > pos:
            segment = html.escape(text[pos : match.start()])
            segment = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", segment)
            parts.append(segment)
        parts.append(f"<code>{html.escape(match.group(1))}</code>")
        pos = match.end()
    if pos < len(text):
        segment = html.escape(text[pos:])
        segment = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", segment)
        parts.append(segment)
    return "".join(parts)


def render_inline_notes_html(notes_text: str) -> str:
    raw_lines = notes_text.strip().splitlines()
    blocks: list[str] = []
    list_tag: str | None = None
    list_items: list[str] = []
    paragraph_lines: list[str] = []

    def flush_paragraph() -> None:
        if paragraph_lines:
            joined = " ".join(paragraph_lines)
            blocks.append(f"<p>{_render_inline_markdown(joined)}</p>")
            paragraph_lines.clear()

    def flush_list() -> None:
        nonlocal list_tag
        if list_tag and list_items:
            items_html = "".join(f"<li>{item}</li>" for item in list_items)
            blocks.append(f"<{list_tag}>{items_html}</{list_tag}>")
            list_items.clear()
        list_tag = None

    for raw in raw_lines:
        line = raw.strip()
        if not line:
            flush_paragraph()
            flush_list()
            continue

        heading = re.match(r"^(#{1,6})\s+(.*)$", line)
        if heading:
            flush_paragraph()
            flush_list()
            level = len(heading.group(1))
            if level == 1:
                continue
            tag = "h3" if level == 2 else "h4"
            blocks.append(f"<{tag}>{_render_inline_markdown(heading.group(2).strip())}</{tag}>")
            continue

        unordered = re.match(r"^[-*•]\s+(.*)$", line)
        if unordered:
            flush_paragraph()
            if list_tag != "ul":
                flush_list()
                list_tag = "ul"
            list_items.append(_render_inline_markdown(unordered.group(1).strip()))
            continue

        ordered = re.match(r"^\d+\.\s+(.*)$", line)
        if ordered:
            flush_paragraph()
            if list_tag != "ol":
                flush_list()
                list_tag = "ol"
            list_items.append(_render_inline_markdown(ordered.group(1).strip()))
            continue

        flush_list()
        paragraph_lines.append(line)

    flush_paragraph()
    flush_list()

    if not blocks:
        return "<p>Bug fixes and improvements.</p>"
    return "".join(blocks)


def build_signed_appcast(
    *,
    config: dict,
    version: str,
    build_number: str,
    zip_path: Path,
    download_url: str,
    ed_signature: str,
    notes_text: str,
    output_path: Path,
    sign_feed: bool = True,
) -> Path:
    app_cfg = config["app"]
    sparkle_cfg = config["sparkle"]
    pub_date = formatdate(usegmt=True)
    length = zip_path.stat().st_size
    notes_html = render_inline_notes_html(notes_text)
    if "]]>" in notes_html:
        raise RuntimeError("Release notes must not contain ']]>'.")

    xml = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>{html.escape(app_cfg['name'])} Updates</title>
    <link>{html.escape(sparkle_cfg['feed_url'])}</link>
    <description>Signed release feed for {html.escape(app_cfg['name'])}.</description>
    <language>en</language>
    <sparkle:bundleIdentifier>{html.escape(app_cfg['bundle_id'])}</sparkle:bundleIdentifier>
    <item>
      <title>Version {html.escape(version)}</title>
      <pubDate>{pub_date}</pubDate>
      <sparkle:version>{html.escape(build_number)}</sparkle:version>
      <sparkle:shortVersionString>{html.escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{html.escape(app_cfg['min_macos'])}</sparkle:minimumSystemVersion>
      <description><![CDATA[{notes_html}]]></description>
      <enclosure url="{html.escape(download_url, quote=True)}" length="{length}" type="application/octet-stream" sparkle:edSignature="{html.escape(ed_signature, quote=True)}" />
    </item>
  </channel>
</rss>
"""
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(xml, encoding="utf-8")

    if sign_feed:
        sign_update = find_sparkle_tool("sign_update")
        account = sparkle_cfg["keychain_account"]
        run([str(sign_update), "--account", account, str(output_path)], capture=True)
        run([str(sign_update), "--account", account, "--verify", str(output_path)], capture=True)
    return output_path


def cmd_verify_bundle(args: argparse.Namespace, config: dict) -> None:
    app = Path(args.app).resolve() if args.app else (ROOT / config["app"]["app_path"])
    info = verify_bundle(config, app, require_developer_id=not args.allow_adhoc)
    print(
        f"Verified {app}: {info['CFBundleIdentifier']} "
        f"v{info['CFBundleShortVersionString']} ({info['CFBundleVersion']})"
    )


def cmd_package(args: argparse.Namespace, config: dict) -> None:
    app = Path(args.app).resolve() if args.app else (ROOT / config["app"]["app_path"])
    if not args.skip_build:
        build_env = os.environ.copy()
        env_name = config.get("signing", {}).get("identity_env")
        if env_name:
            build_env[env_name] = resolve_signing_identity(config)
        run(config["app"]["build_command"], env=build_env)
        if config["app"].get("smoke_command"):
            run(config["app"]["smoke_command"])

    info = verify_bundle(config, app, require_developer_id=True)
    verify_sparkle_public_key(config, info)
    version = str(info["CFBundleShortVersionString"])
    build_number = str(info["CFBundleVersion"])
    name = config["app"]["name"]
    notary_profile = config["signing"]["notary_profile"]
    output_dir = Path(args.output_dir).resolve() if args.output_dir else (ROOT / config["packaging"]["output_dir"])
    output_dir.mkdir(parents=True, exist_ok=True)

    # 1. Notarize & staple the .app bundle before creating final Sparkle ZIP and DMG.
    if not args.skip_notarize:
        with tempfile.TemporaryDirectory(prefix="mac-release-notary-") as work:
            staging_zip = Path(work) / f"{name}-notary.zip"
            zip_app_bundle(app, staging_zip)
            print(f"Submitting {app.name} for Apple notarization ({notary_profile})...")
            notarize_artifact(staging_zip, notary_profile)
        staple_and_validate(app)
        run(["/usr/sbin/spctl", "--assess", "--type", "execute", "--verbose=4", str(app)], capture=True)
        print(f"Notarized, stapled, and Gatekeeper-verified {app.name}.")

    # 2. Produce final Sparkle update ZIP from the stapled .app and sign its final bytes.
    zip_name = f"{name}-v{version}.zip"
    zip_path = output_dir / zip_name
    zip_app_bundle(app, zip_path)
    zip_sha = write_sha256(zip_path)
    ed_signature = sign_archive_eddsa(zip_path, config["sparkle"]["keychain_account"])
    print(f"Created and EdDSA-signed update archive: {zip_path} ({zip_sha.name})")

    # 3. Produce DMG from the same stapled .app, then sign + notarize + staple + verify DMG.
    dmg_path = output_dir / f"{name}-v{version}.dmg"
    if not args.skip_dmg and config["packaging"].get("dmg_script"):
        run(["/bin/zsh", config["packaging"]["dmg_script"], str(app), str(dmg_path)])
        if not args.skip_notarize:
            signing_identity = resolve_signing_identity(config)
            run(["/usr/bin/codesign", "--force", "--timestamp", "--sign", signing_identity, str(dmg_path)], capture=True)
            verify_dmg_signature(dmg_path, config["app"]["team_id"])
            print(f"Submitting {dmg_path.name} for Apple notarization ({notary_profile})...")
            notarize_artifact(dmg_path, notary_profile)
            staple_and_validate(dmg_path)
            run(
                [
                    "/usr/sbin/spctl",
                    "--assess",
                    "--type",
                    "open",
                    "--context",
                    "context:primary-signature",
                    "--verbose=4",
                    str(dmg_path),
                ],
                capture=True,
            )
            write_sha256(dmg_path)
            latest_dmg = output_dir / f"{name}.dmg"
            shutil.copyfile(dmg_path, latest_dmg)
            write_sha256(latest_dmg)
            print(f"Notarized, stapled, and Gatekeeper-verified {dmg_path.name}.")

    # 4. Generate and EdDSA-sign appcast.xml with inline release notes.
    download_url = args.download_url or config["sparkle"]["release_url_template"].format(
        version=version,
        build=build_number,
        zip_name=zip_name,
    )
    notes_text = Path(args.notes_file).read_text(encoding="utf-8") if args.notes_file else args.notes
    appcast_path = output_dir / "appcast.xml"
    build_signed_appcast(
        config=config,
        version=version,
        build_number=build_number,
        zip_path=zip_path,
        download_url=download_url,
        ed_signature=ed_signature,
        notes_text=notes_text,
        output_path=appcast_path,
        sign_feed=True,
    )
    print(f"Generated and EdDSA-signed appcast: {appcast_path}")


def read_sha256_file(path: Path) -> str:
    if not path.is_file():
        raise RuntimeError(f"Missing checksum file: {path}")
    first_line = path.read_text(encoding="utf-8").strip().splitlines()
    if not first_line:
        raise RuntimeError(f"Empty checksum file: {path}")
    parts = first_line[0].split()
    if len(parts) < 2:
        raise RuntimeError(f"Malformed checksum file: {path}")
    return parts[0].lower()


class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def http_head_no_redirect(url: str, *, timeout: float = 15.0) -> tuple[int, str]:
    opener = urllib.request.build_opener(_NoRedirectHandler())
    request = urllib.request.Request(url, method="HEAD", headers={"User-Agent": "PickVia-Release-Verifier/1.0"})
    try:
        with opener.open(request, timeout=timeout) as response:
            return response.status, response.headers.get("Location", "")
    except urllib.error.HTTPError as error:
        location = error.headers.get("Location", "") if error.headers else ""
        return error.code, location
    except urllib.error.URLError as error:
        raise RuntimeError(f"Network error checking {url}: {error.reason}") from error


def http_get_bytes(url: str, *, timeout: float = 15.0) -> tuple[int, bytes]:
    request = urllib.request.Request(url, method="GET", headers={"User-Agent": "PickVia-Release-Verifier/1.0"})
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return response.status, response.read()
    except urllib.error.HTTPError as error:
        return error.code, error.read()
    except urllib.error.URLError as error:
        raise RuntimeError(f"Network error fetching {url}: {error.reason}") from error


def parse_appcast_enclosure(
    xml_bytes: bytes,
    *,
    expected_bundle_id: str,
    expected_version: str,
    require_signed_feed: bool = True,
) -> dict[str, str | int]:
    try:
        xml_text = xml_bytes.decode("utf-8")
        root = ET.fromstring(xml_bytes)
    except (UnicodeDecodeError, ET.ParseError) as error:
        raise RuntimeError(f"Invalid appcast.xml: {error}") from error

    channel = root.find("channel")
    if channel is None:
        raise RuntimeError("appcast.xml is missing <channel>.")

    bundle_id = (channel.findtext(f"{{{SPARKLE_NS}}}bundleIdentifier") or "").strip()
    if bundle_id != expected_bundle_id:
        raise RuntimeError(f"appcast.xml bundleIdentifier mismatch: {bundle_id!r} != {expected_bundle_id!r}")

    if require_signed_feed:
        if "<!-- sparkle-signatures:" not in xml_text or "edSignature:" not in xml_text:
            raise RuntimeError("appcast.xml is missing Sparkle feed Ed25519 signature comment.")

    for item in channel.findall("item"):
        short_ver = (item.findtext(f"{{{SPARKLE_NS}}}shortVersionString") or "").strip()
        if short_ver != expected_version:
            continue
        enclosure = item.find("enclosure")
        if enclosure is None:
            raise RuntimeError(f"appcast.xml item for v{expected_version} is missing <enclosure>.")
        url = (enclosure.attrib.get("url") or "").strip()
        raw_length = (enclosure.attrib.get("length") or "").strip()
        ed_signature = (enclosure.attrib.get(f"{{{SPARKLE_NS}}}edSignature") or "").strip()
        build_number = (item.findtext(f"{{{SPARKLE_NS}}}version") or "").strip()
        if not url or not raw_length.isdigit() or not ed_signature or not build_number:
            raise RuntimeError(
                f"appcast.xml enclosure for v{expected_version} is missing url, numeric length, sparkle:version, or sparkle:edSignature."
            )
        return {
            "url": url,
            "length": int(raw_length),
            "ed_signature": ed_signature,
            "build_number": build_number,
        }
    raise RuntimeError(f"appcast.xml contains no <item> with sparkle:shortVersionString == {expected_version!r}.")


def resolve_release_version(version_arg: str | None) -> str:
    if version_arg:
        return version_arg.lstrip("v").strip()
    plist_path = ROOT / "Support/Info.plist"
    if not plist_path.is_file():
        raise RuntimeError("Pass --version or run from a repository containing Support/Info.plist.")
    info = plistlib.loads(plist_path.read_bytes())
    version = str(info.get("CFBundleShortVersionString") or "").strip()
    if not version:
        raise RuntimeError("Support/Info.plist is missing CFBundleShortVersionString.")
    return version


def verify_published(
    config: dict,
    *,
    version: str,
    output_dir: Path,
    feed_url: str,
    local_appcast: Path | None = None,
    timeout: float = 15.0,
    head_fn=http_head_no_redirect,
    get_fn=http_get_bytes,
    verify_eddsa_fn=None,
) -> dict[str, str | int]:
    app_cfg = config["app"]
    sparkle_cfg = config["sparkle"]
    name = app_cfg["name"]
    dmg_name = f"{name}-v{version}.dmg"
    zip_name = f"{name}-v{version}.zip"
    latest_name = f"{name}.dmg"
    asset_names = (dmg_name, f"{dmg_name}.sha256", zip_name, f"{zip_name}.sha256",
                   latest_name, f"{latest_name}.sha256")

    def asset_url(filename: str) -> str:
        return sparkle_cfg["release_url_template"].format(version=version, build="", zip_name=filename)

    # 1. Verify every GitHub Release asset URL returns HTTP 302 with a redirect target.
    for filename in asset_names:
        url = asset_url(filename)
        status, location = head_fn(url, timeout=timeout)
        if status != 302 or not location:
            raise RuntimeError(f"Expected HTTP 302 with Location for {url}, got HTTP {status} (Location={location!r}).")
        print(f"OK 302 {url}")

    # 2. Fetch live appcast.xml and verify HTTP 200.
    feed_status, feed_bytes = get_fn(feed_url, timeout=timeout)
    if feed_status != 200:
        raise RuntimeError(f"Expected HTTP 200 for {feed_url}, got HTTP {feed_status}.")
    print(f"OK 200 {feed_url} ({len(feed_bytes)} bytes)")

    require_signed_feed = bool(sparkle_cfg.get("require_signed_feed", True))
    live_enclosure = parse_appcast_enclosure(
        feed_bytes,
        expected_bundle_id=app_cfg["bundle_id"],
        expected_version=version,
        require_signed_feed=require_signed_feed,
    )

    expected_zip_url = asset_url(zip_name)
    if live_enclosure["url"] != expected_zip_url:
        raise RuntimeError(f"Live appcast enclosure URL mismatch: {live_enclosure['url']!r} != {expected_zip_url!r}")

    # 3. Verify local dist artifacts exist, checksums match, and enclosure matches local ZIP.
    zip_path = output_dir / zip_name
    dmg_path = output_dir / dmg_name
    for artifact in (dmg_path, zip_path):
        if not artifact.is_file():
            raise RuntimeError(f"Missing local release artifact: {artifact}")
        expected_sha = read_sha256_file(artifact.with_name(artifact.name + ".sha256"))
        actual_sha = sha256_file(artifact)
        if actual_sha != expected_sha:
            raise RuntimeError(f"Local checksum mismatch for {artifact.name}: {actual_sha} != {expected_sha}")

    latest_url = config["packaging"]["latest_dmg_url"]
    status, location = head_fn(latest_url, timeout=timeout)
    if status != 302 or location != asset_url(latest_name):
        raise RuntimeError(f"Expected {latest_url} to redirect to {asset_url(latest_name)}, got {status} {location!r}.")
    status, installer = get_fn(latest_url, timeout=timeout)
    installer_sha = hashlib.sha256(installer).hexdigest()
    if status != 200 or installer_sha != sha256_file(dmg_path):
        raise RuntimeError(f"{latest_url} did not deliver the verified {dmg_name} (HTTP {status}).")
    status, checksum = get_fn(f"{latest_url}.sha256", timeout=timeout)
    if status != 200 or checksum != f"{installer_sha}  {latest_name}\n".encode():
        raise RuntimeError(f"Incorrect checksum file at {latest_url}.sha256 (HTTP {status}).")

    local_zip_length = zip_path.stat().st_size
    if live_enclosure["length"] != local_zip_length:
        raise RuntimeError(
            f"Live appcast enclosure length mismatch: {live_enclosure['length']} != local {zip_name} ({local_zip_length})"
        )

    plist_path = ROOT / "Support/Info.plist"
    if plist_path.is_file():
        plist_info = plistlib.loads(plist_path.read_bytes())
        if str(plist_info.get("CFBundleShortVersionString") or "").strip() == version:
            expected_build = str(plist_info.get("CFBundleVersion") or "").strip()
            if expected_build and live_enclosure["build_number"] != expected_build:
                raise RuntimeError(
                    f"Live appcast sparkle:version ({live_enclosure['build_number']!r}) != Support/Info.plist CFBundleVersion ({expected_build!r})."
                )

    # Compare against local appcast.xml when present (dist/appcast.xml or site/appcast.xml).
    candidate_appcast = local_appcast
    if candidate_appcast is None:
        for default_candidate in (output_dir / "appcast.xml", ROOT / "site/appcast.xml"):
            if default_candidate.is_file():
                candidate_appcast = default_candidate
                break
    if candidate_appcast is not None:
        if not candidate_appcast.is_file():
            raise RuntimeError(f"Missing local appcast: {candidate_appcast}")
        local_enclosure = parse_appcast_enclosure(
            candidate_appcast.read_bytes(),
            expected_bundle_id=app_cfg["bundle_id"],
            expected_version=version,
            require_signed_feed=require_signed_feed,
        )
        for field in ("url", "length", "ed_signature", "build_number"):
            if live_enclosure[field] != local_enclosure[field]:
                raise RuntimeError(
                    f"Live appcast {field} ({live_enclosure[field]!r}) does not match {candidate_appcast} ({local_enclosure[field]!r})."
                )

    # 4. Verify live Ed25519 signature cryptographically against local ZIP and live feed.
    account = sparkle_cfg["keychain_account"]
    if verify_eddsa_fn is not None:
        verify_eddsa_fn(zip_path, str(live_enclosure["ed_signature"]), feed_bytes, account, require_signed_feed)
    else:
        sign_update = find_sparkle_tool("sign_update")
        run([str(sign_update), "--account", account, "--verify", str(zip_path), str(live_enclosure["ed_signature"])], capture=True)
        if require_signed_feed:
            with tempfile.TemporaryDirectory(prefix="pickvia-verify-appcast-") as work:
                tmp_feed = Path(work) / "appcast.xml"
                tmp_feed.write_bytes(feed_bytes)
                run([str(sign_update), "--account", account, "--verify", str(tmp_feed)], capture=True)

    print(
        f"Verified published v{version}: {len(asset_names)} GitHub Release URLs (302), Latest DMG and checksum, live appcast (200), "
        f"enclosure URL/length ({local_zip_length} bytes), and Ed25519 signatures match {output_dir}."
    )
    return live_enclosure


def cmd_verify_published(args: argparse.Namespace, config: dict) -> None:
    version = resolve_release_version(args.version)
    output_dir = Path(args.output_dir).resolve() if args.output_dir else (ROOT / config["packaging"]["output_dir"])
    feed_url = args.feed_url or config["sparkle"]["feed_url"]
    local_appcast = Path(args.local_appcast).resolve() if args.local_appcast else None
    verify_published(
        config,
        version=version,
        output_dir=output_dir,
        feed_url=feed_url,
        local_appcast=local_appcast,
        timeout=args.timeout,
    )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, default=ROOT / "release.toml")
    sub = parser.add_subparsers(dest="command", required=True)

    p_verify = sub.add_parser("verify-bundle", help="Verify codesign, Sparkle keys, and privacy defaults")
    p_verify.add_argument("--app", type=Path, help="Path to .app bundle")
    p_verify.add_argument("--allow-adhoc", action="store_true", help="Allow ad-hoc signature (dev only)")

    p_pkg = sub.add_parser("package", help="Build, verify, notarize, staple, package ZIP/DMG, and sign appcast")
    p_pkg.add_argument("--app", type=Path, help="Existing .app bundle (implies --skip-build if passed with --skip-build)")
    p_pkg.add_argument("--output-dir", type=Path, help="Output directory (defaults to release.toml)")
    p_pkg.add_argument("--skip-build", action="store_true", help="Reuse existing .app bundle")
    p_pkg.add_argument("--skip-notarize", action="store_true", help="Skip Apple notarization (local staging only)")
    p_pkg.add_argument("--skip-dmg", action="store_true", help="Skip DMG creation")
    p_pkg.add_argument("--download-url", help="Override enclosure URL (e.g. for local staging tests)")
    p_pkg.add_argument("--notes", default="- Reliability and auto-update improvements.", help="Inline release notes")
    p_pkg.add_argument("--notes-file", type=Path, help="Read inline release notes from file")

    p_pub = sub.add_parser(
        "verify-published",
        help="Verify GitHub Release asset URLs (HTTP 302), live appcast.xml (HTTP 200), and local dist parity",
    )
    p_pub.add_argument("--version", help="Release version (defaults to Support/Info.plist CFBundleShortVersionString)")
    p_pub.add_argument("--output-dir", type=Path, help="Local dist directory containing DMG/ZIP/.sha256 (defaults to release.toml)")
    p_pub.add_argument("--feed-url", help="Live appcast.xml URL (defaults to release.toml sparkle.feed_url)")
    p_pub.add_argument("--local-appcast", type=Path, help="Optional local appcast.xml to compare against live feed")
    p_pub.add_argument("--timeout", type=float, default=15.0, help="HTTP request timeout in seconds")

    args = parser.parse_args()
    config = load_config(args.config.resolve())
    if args.command == "verify-bundle":
        cmd_verify_bundle(args, config)
    elif args.command == "package":
        cmd_package(args, config)
    elif args.command == "verify-published":
        cmd_verify_published(args, config)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except RuntimeError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        sys.exit(1)
