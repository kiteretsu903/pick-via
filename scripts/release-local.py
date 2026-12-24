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


ROOT = Path(__file__).resolve().parent.parent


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

    args = parser.parse_args()
    config = load_config(args.config.resolve())
    if args.command == "verify-bundle":
        cmd_verify_bundle(args, config)
    elif args.command == "package":
        cmd_package(args, config)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except RuntimeError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        sys.exit(1)
