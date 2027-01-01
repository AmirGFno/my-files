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

  echo "[generate_platforms] Adding the chat host service (foreground service, MainActivity channel, manifest entries) ..."
  python3 - <<'PY'
import pathlib
import re

src_main = pathlib.Path("android/app/src/main")
main_activity = next(src_main.rglob("MainActivity.kt"))
package = re.search(r"^package\s+(\S+)", main_activity.read_text(encoding="utf-8"), re.M).group(1)
kotlin_dir = main_activity.parent

SERVICE_KT = '''package PKG

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/// Keeps the chat host alive while it is on. Started and stopped by MainActivity
/// (channel "local_chat/host"). Not sticky: if Android kills the process, the
/// host is off until the user turns it on again, so the notification stays true.
class ChatHostService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(CHANNEL_ID, "Chat host", NotificationManager.IMPORTANCE_LOW)
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setContentTitle("Chat host is running")
            .setContentText("Other devices on this Wi-Fi can connect.")
            .setSmallIcon(applicationInfo.icon)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        return START_NOT_STICKY
    }

    // Android 15 limits dataSync services; stop cleanly instead of being killed.
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }

    companion object {
        private const val CHANNEL_ID = "chat_host"
        private const val NOTIFICATION_ID = 1001
    }
}
'''

ACTIVITY_KT = '''package PKG

import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "local_chat/host")
            .setMethodCallHandler { call, result ->
                val intent = Intent(this, ChatHostService::class.java)
                try {
                    when (call.method) {
                        "start" -> {
                            // Android 13+ shows the notification only with this permission.
                            if (Build.VERSION.SDK_INT >= 33 &&
                                checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                            ) {
                                requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1)
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(intent)
                            } else {
                                startService(intent)
                            }
                            result.success(null)
                        }
                        "stop" -> {
                            stopService(intent)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("host_service", e.message, null)
                }
            }
    }
}
'''

(kotlin_dir / "ChatHostService.kt").write_text(SERVICE_KT.replace("PKG", package), encoding="utf-8")
main_activity.write_text(ACTIVITY_KT.replace("PKG", package), encoding="utf-8")

# Manifest: the notification and foreground-service permissions, and the service entry.
manifest = pathlib.Path("android/app/src/main/AndroidManifest.xml")
text = manifest.read_text(encoding="utf-8")
if "ChatHostService" not in text:
    perms = (
        '<uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>\n'
        '    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC"/>\n'
        '    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>\n'
        '    '
    )
    text = text.replace("<application", perms + "<application", 1)
    # Fully qualified name: does not depend on the manifest package attribute.
    service = (
        '<service android:name="%s.ChatHostService" android:exported="false" '
        'android:foregroundServiceType="dataSync"/>\n    ' % package
    )
    text = text.replace("</application>", service + "</application>", 1)
    manifest.write_text(text, encoding="utf-8")
print("Chat host service, MainActivity channel and manifest entries written.")
PY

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

# The message field must rise with the keyboard. adjustResize is the Flutter
# template default; force it so a template change cannot hide the composer.
import re
text = re.sub(
    r'(<activity\b[^>]*android:name="\.MainActivity"[^>]*?)\s*android:windowSoftInputMode="[^"]*"',
    r'\1',
    text,
    count=1,
)
text = re.sub(
    r'(<activity\b[^>]*android:name="\.MainActivity")',
    r'\1 android:windowSoftInputMode="adjustResize"',
    text,
    count=1,
)

manifest.write_text(text, encoding="utf-8")
print("AndroidManifest.xml patched.")
PY
fi

if [ -d android ] && [ -f android/app/build.gradle.kts ]; then
  # Release signing. CI exports ANDROID_KEYSTORE_PATH and the passwords from
  # GitHub Secrets; the key itself is never in the repository. Local builds
  # without these variables keep the debug key.
  echo "[generate_platforms] Applying release signing to android/app/build.gradle.kts ..."
  RELEASE_SIGNING_REQUIRED="${RELEASE_SIGNING_REQUIRED:-0}" python3 - <<'PY'
import os, pathlib, re, sys

gradle = pathlib.Path("android/app/build.gradle.kts")
text = gradle.read_text(encoding="utf-8")
required = os.environ.get("RELEASE_SIGNING_REQUIRED") == "1"

if "localchatReleaseSigning" in text:
    print("Release signing already applied.")
    sys.exit(0)

signing = """    // localchatReleaseSigning: the release key comes from environment variables
    // (CI sets them from GitHub Secrets). Without them, only local debug-key
    // builds are possible, and the release type falls back to the debug key.
    signingConfigs {
        val keystorePath = System.getenv("ANDROID_KEYSTORE_PATH")
        if (keystorePath != null) {
            create("release") {
                storeFile = file(keystorePath)
                storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("ANDROID_KEY_ALIAS")
                keyPassword = System.getenv("ANDROID_KEY_PASSWORD")
                storeType = System.getenv("ANDROID_KEYSTORE_TYPE") ?: "pkcs12"
            }
        }
    }

"""

debug_line = re.compile(r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)')
build_types = re.compile(r'^(\s*)buildTypes\s*\{', re.MULTILINE)

if not debug_line.search(text) or len(build_types.findall(text)) != 1:
    msg = "Could not find the debug signingConfig line or the buildTypes block in the Flutter template."
    if required:
        print(f"::error title=Release signing not applied::{msg}")
        sys.exit(1)
    print("WARNING: " + msg)
    sys.exit(0)

text = build_types.sub(lambda m: signing + m.group(0), text, count=1)
text = debug_line.sub(
    'signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")',
    text,
    count=1,
)
gradle.write_text(text, encoding="utf-8")
print("Release signing applied.")
PY
fi

echo "[generate_platforms] Done."
