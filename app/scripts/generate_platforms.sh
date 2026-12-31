#!/usr/bin/env bash
# Generates the native platform folders (android/, windows/) with Flutter's
# standard templates, if they do not exist yet, and applies the changes this
# app needs. Safe to run more than once.
#
# Usage: bash scripts/generate_platforms.sh [android] [windows]
#   (no arguments = both platforms)
set -euo pipefail

cd "$(dirname "$0")/.."

PLATFORMS=("$@")
if [ ${#PLATFORMS[@]} -eq 0 ]; then
  PLATFORMS=(android windows)
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

for platform in "${PLATFORMS[@]}"; do
  if [ -d "$platform" ]; then
    echo "[generate_platforms] $platform/ already exists, skipping generation."
    continue
  fi
  echo "[generate_platforms] Generating $platform/ ..."
  # Generate into a scratch project so the existing lib/ and pubspec.yaml
  # are never touched; then copy only the platform folder.
  flutter create --platforms="$platform" --project-name local_chat \
    --org com.example.localchat "$TMP_DIR/gen"
  cp -R "$TMP_DIR/gen/$platform" "./$platform"
done

if [ -d android ]; then
  # AGP 9 ships Kotlin built in. Some plugins (file_picker, flutter_secure_storage)
  # still apply the Kotlin Android plugin themselves, and AGP 9 refuses that
  # unless this opt-out is set. Harmless on AGP versions that ignore it.
  if ! grep -q "android.builtInKotlin" android/gradle.properties 2>/dev/null; then
    echo "android.builtInKotlin=false" >> android/gradle.properties
  fi

  # Plugins compiled against an older compileSdk (file_picker 8.x: 34) fail the
  # AAR metadata check once the template needs API 36. Raise compileSdk for
  # every Android subproject from the root build file. Safe to repeat.
  # :app is already evaluated by the template's evaluationDependsOn, so apply
  # immediately in that case (afterEvaluate would throw).
  if [ -f android/build.gradle.kts ] && ! grep -q "raiseSubprojectCompileSdk" android/build.gradle.kts; then
    cat >> android/build.gradle.kts <<'KTS'

// raiseSubprojectCompileSdk: plugins must compile against API 36 (AAR metadata check).
subprojects {
    fun raiseCompileSdk() {
        // Reflection on setCompileSdk works across AGP versions without naming their DSL types.
        val ext = extensions.findByName("android")
        if (ext != null) {
            ext.javaClass.methods
                .firstOrNull { it.name == "setCompileSdk" && it.parameterCount == 1 }
                ?.invoke(ext, 36)
        }
    }
    if (state.executed) raiseCompileSdk() else afterEvaluate { raiseCompileSdk() }
}
KTS
  elif [ -f android/build.gradle ] && ! grep -q "raiseSubprojectCompileSdk" android/build.gradle; then
    cat >> android/build.gradle <<'GRADLE'

// raiseSubprojectCompileSdk: plugins must compile against API 36 (AAR metadata check).
subprojects { p ->
    def raise = {
        if (p.hasProperty('android')) {
            p.android.compileSdk = 36
        }
    }
    if (p.state.executed) { raise() } else { p.afterEvaluate { raise() } }
}
GRADLE
  fi

  echo "[generate_platforms] Patching android/app/src/main/AndroidManifest.xml ..."
  python3 - <<'PY'
import pathlib

manifest = pathlib.Path("android/app/src/main/AndroidManifest.xml")
text = manifest.read_text(encoding="utf-8")

# Release builds do not include the debug/profile manifests, so INTERNET must
# be declared here explicitly.
if "android.permission.INTERNET" not in text:
    text = text.replace(
        "<application",
        '<uses-permission android:name="android.permission.INTERNET"/>\n    <application',
        1,
    )

# ws:// (no TLS) to a LAN IP is cleartext traffic, which Android blocks by
# default on API 28+.
if "usesCleartextTraffic" not in text:
    text = text.replace(
        "<application",
        '<application\n        android:usesCleartextTraffic="true"',
        1,
    )

manifest.write_text(text, encoding="utf-8")
print("AndroidManifest.xml patched.")
PY
fi

echo "[generate_platforms] Done."
