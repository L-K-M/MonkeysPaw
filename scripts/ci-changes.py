#!/usr/bin/env python3
"""Select CI jobs from a PR's merge-base diff; other events run every job."""

import os
from pathlib import Path
import re
import shutil
import subprocess


JOBS = (
    "core-linux", "linux-app", "deb", "flatpak", "rpm", "android", "android-sync", "core-macos", "macos-app",
    "macos-artifacts", "server", "server-image", "compose-smoke",
)
ALL_JOBS = frozenset(JOBS)
SWIFT_JOBS = ALL_JOBS - {"android", "android-sync"}
LINUX_JOBS = frozenset({"linux-app", "deb"})
MACOS_JOBS = frozenset({"macos-app", "macos-artifacts"})
SERVER_JOBS = frozenset({"server", "server-image", "compose-smoke", "android-sync"})
# The parent manifest validates Linux target paths even for Core/server builds;
# Docker also copies all of Sources/, including the Linux targets.
LINUX_SOURCE_JOBS = LINUX_JOBS | SERVER_JOBS | {"core-linux"}
# Jobs that build the server image from server/Dockerfile.
IMAGE_JOBS = frozenset({"server-image", "compose-smoke", "android-sync"})

FILES = {
    "Package.swift": SWIFT_JOBS | {"android-sync"},
    "Package.resolved": SWIFT_JOBS | {"android-sync"},
    # Android's JVM conformance test reads the frozen Swift table directly.
    "Sources/MonkeysPawCore/Sync/SyncPathCaseFold.swift": ALL_JOBS,
    # The Kotlin snapshot checks prompt bytes; core-linux checks generated source bytes too.
    "android/core/src/main/kotlin/ch/lkmc/monkeyspaw/core/llm/AssistantPrompts.generated.kt":
        frozenset({"android", "android-sync", "core-linux"}),
    # This is a check-version.py input, despite its Markdown extension.
    "README.md": frozenset({"core-linux", "deb"}),
    # The version checker also reads the committed Android literals.
    "android/app/build.gradle.kts": frozenset({"android", "android-sync", "core-linux", "deb"}),
    # The verifier tests compare the recorded fingerprint with this ADR.
    "docs/decisions/0001-android-zero-secret-signing.md": frozenset({"core-linux"}),
    "compose.yaml": SERVER_JOBS,
    ".env.example": SERVER_JOBS,
    ".dockerignore": frozenset({"server-image", "compose-smoke", "android-sync"}),
    "update.sh": SERVER_JOBS | {"deb"},
    "media-sources/icon.png": LINUX_JOBS | MACOS_JOBS,
    # The paw symbol feeds the macOS menu-bar imageset and Android drawables.
    "media-sources/paw-symbol.svg": MACOS_JOBS | frozenset({"android", "android-sync"}),
    "scripts/generate-paw-icon.py": MACOS_JOBS | frozenset({"android", "android-sync"}),
    "scripts/check-pbxproj.py": frozenset({"core-linux"}),
    "scripts/check-version.py": frozenset({"core-linux", "deb", "android"}),
    "scripts/linux-delivery-smoke.sh": frozenset({"linux-app"}),
    "scripts/package-macos.sh": frozenset({"macos-artifacts"}),
    # Third-party notices: the macOS "Bundle license notices" build phase, the
    # deb build and the server image generate them; the APK verifier checks them.
    "scripts/bundle-notices.sh": MACOS_JOBS,
    "scripts/swiftpm-notices.py": MACOS_JOBS | IMAGE_JOBS | {"deb"},
    "scripts/third-party-notices.json": MACOS_JOBS,
    "scripts/deb-copyright.py": frozenset({"deb"}),
    "scripts/static-runtime-notices.py": IMAGE_JOBS | {"deb"},
    "scripts/oci-licenses.py": frozenset({"server-image"}),
    "scripts/check-image-notices.sh": frozenset({"server-image"}),
    "scripts/android_notices.py": frozenset({"android"}),
    "packaging/licenses/ICU-76.1-LICENSE.txt": LINUX_JOBS | IMAGE_JOBS,
    "docs/licenses/UNICODE.txt": MACOS_JOBS | IMAGE_JOBS | {"deb"},
    # The deb's copyright file and the server image ship it.
    "LICENSE": IMAGE_JOBS | {"deb"},
    "scripts/make-icons.sh": MACOS_JOBS,
    "scripts/make-linux-icons.sh": frozenset({"deb"}),
    "scripts/build.sh": frozenset({"core-linux", "deb", "macos-artifacts", "android"}),
    "scripts/package-android.sh": frozenset({"core-linux", "android"}),
    "scripts/verify-android-release.py": frozenset({"core-linux", "android"}),
    "scripts/release.sh": ALL_JOBS,
    "scripts/generate-seeds.py": SWIFT_JOBS,
    "scripts/generate-assistant-prompts.py": ALL_JOBS,
    "scripts/tests/test_generate_assistant_prompts.py": frozenset({"core-linux"}),
    "scripts/generate-kotlin-sync-fold.py": frozenset({"android", "android-sync"}),
    "scripts/android-sync-ci.py": frozenset({"core-linux", "android-sync"}),
    "scripts/tests/test_android_sync_ci.py": frozenset({"core-linux", "android-sync"}),
    "scripts/backup.sh": SERVER_JOBS | {"deb"},
    # unittest discovery in core-linux also executes the compose script.
    "scripts/compose-smoke.sh": SERVER_JOBS | {"core-linux"},
    "scripts/sync-android-version.sh": frozenset({"core-linux", "android"}),
    "scripts/tests/test-backup.sh": frozenset({"core-linux", "deb"}),
    "scripts/tests/test-update.sh": frozenset({"core-linux", "deb"}),
    "scripts/tests/test_compose_smoke.py": frozenset({"core-linux", "compose-smoke"}),
    # Python tests run through core-linux unittest discovery.
    "scripts/tests/test_check_version.py": frozenset({"core-linux"}),
    "scripts/tests/test_android_version.py": frozenset({"core-linux"}),
    "scripts/tests/test_package_android.py": frozenset({"core-linux"}),
    "scripts/tests/test_verify_android_release.py": frozenset({"core-linux"}),
    "scripts/tests/test_release_workflow.py": frozenset({"core-linux"}),
    "scripts/tests/test_build.py": frozenset({"core-linux"}),
    "scripts/tests/test_flatpak_workflow.py": frozenset({"core-linux", "deb", "flatpak"}),
    # The Flatpak job repacks the deb job's tested artifact.
    "scripts/build-flatpak.sh": frozenset({"core-linux", "deb", "flatpak"}),
    "scripts/tests/test-build-flatpak.sh": frozenset({"core-linux", "deb", "flatpak"}),
    "scripts/tests/test-build-deb.sh": frozenset({"core-linux", "deb"}),
    "scripts/build-rpm.sh": frozenset({"deb", "rpm"}),
    "scripts/test-rpm.sh": frozenset({"deb", "rpm"}),
    "scripts/flatpak-smoke.py": frozenset({"core-linux", "deb", "flatpak"}),
    "scripts/ci-changes.py": ALL_JOBS,
    "scripts/tests/test_ci_changes.py": ALL_JOBS,
}
PREFIXES = (
    (".github/workflows/", ALL_JOBS),
    (".github/actions/", ALL_JOBS),
    ("Sources/MonkeysPawCore/", SWIFT_JOBS | {"android-sync"}),
    ("Tests/MonkeysPawCoreTests/", SWIFT_JOBS | {"android-sync"}),
    ("Assistant/Prompts/", ALL_JOBS),
    ("spec/", ALL_JOBS),
    ("seed/", ALL_JOBS),
    ("Sources/CGtk/", LINUX_SOURCE_JOBS),
    ("Sources/MonkeysPawLinux/", LINUX_SOURCE_JOBS),
    ("Sources/monkeyspaw/", LINUX_SOURCE_JOBS),
    ("Tests/MonkeysPawLinuxTests/", LINUX_JOBS),
    # Keep the macOS exception before the general packaging rule.
    ("packaging/macos/", MACOS_JOBS),
    ("packaging/", LINUX_JOBS),
    # The Wish Card frames also ship in the Linux deb; keep before MonkeysPaw/.
    ("MonkeysPaw/Resources/WishPaw/", LINUX_JOBS | MACOS_JOBS),
    ("MonkeysPaw/", MACOS_JOBS),
    ("MonkeysPawTests/", MACOS_JOBS),
    ("MonkeysPaw.xcodeproj/", MACOS_JOBS | {"core-linux", "deb"}),
    ("server/", SERVER_JOBS),
    ("deploy/nginx-proxy-manager/", SERVER_JOBS),
    ("android/", frozenset({"android", "android-sync"})),
    ("flatpak/", frozenset({"deb", "flatpak"})),
    ("rpm/", frozenset({"deb", "rpm"})),
    # Upstream license texts for the bundled notices.
    ("scripts/licenses/", MACOS_JOBS | IMAGE_JOBS | {"deb"}),
    ("docs/", frozenset()),
    # The paw frame generator; its rendered output lives under MonkeysPaw/.
    ("media-sources/paw/", frozenset()),
)


def jobs_for_path(path):
    if path in FILES:
        return FILES[path]
    for prefix, jobs in PREFIXES:
        if path.startswith(prefix):
            return jobs
    if "/" not in path and path.endswith(".md"):
        return frozenset()
    # New inputs must receive a rule before they can skip any checks.
    return ALL_JOBS


def select_jobs(event_name, paths):
    if event_name != "pull_request":
        return ALL_JOBS
    selected = frozenset().union(*(jobs_for_path(path) for path in paths))
    # Every deb change also changes the Flatpak bundle and the rpm built from it.
    return selected | {"flatpak", "rpm"} if "deb" in selected else selected


def changed_paths(base, head):
    if not re.fullmatch(r"[0-9a-f]{40}", base) or not re.fullmatch(r"[0-9a-f]{40}", head):
        raise ValueError("PR base and head must be full commit SHAs")
    git = shutil.which("git")
    if git is None:
        raise FileNotFoundError("git is required to select PR jobs")
    # Disable rename detection to include both the deleted and added names.
    result = subprocess.run(
        [git, "diff", "--name-only", "--no-renames", "-z", f"{base}...{head}", "--"],
        check=True, capture_output=True,
    )
    return [os.fsdecode(path) for path in result.stdout.split(b"\0") if path]


def format_outputs(selected):
    return "".join(f"{job}={'true' if job in selected else 'false'}\n" for job in JOBS)


def main():
    event_name = os.environ["CI_EVENT_NAME"]
    paths = changed_paths(os.environ["CI_BASE_SHA"], os.environ["CI_HEAD_SHA"]) \
        if event_name == "pull_request" else []
    # Do not catch failures or publish outputs until the diff is complete.
    with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
        output.write(format_outputs(select_jobs(event_name, paths)))


if __name__ == "__main__":
    main()
