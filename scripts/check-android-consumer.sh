#!/usr/bin/env bash
# Build a clean minified app against the actual local release AAR and JVM JAR.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$root/packages/sdk-android"
"${GRADLE_BIN:-gradle}" "$@" -PwithAndroid=true :caliper-core:jar :caliper-android:assembleRelease
cp caliper-android/build/outputs/aar/caliper-android-release.aar "$tmp/agent.aar"
core_jar="$(find caliper-core/build/libs -maxdepth 1 -name 'caliper-core-*.jar' ! -name '*-sources.jar' ! -name '*-javadoc.jar' | head -n 1)"
test -f "$core_jar"
cp "$core_jar" "$tmp/core.jar"
cd "$tmp"
cat > settings.gradle.kts <<'KTS'
pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = "caliper-local-consumer"
KTS
cat > build.gradle.kts <<'KTS'
plugins {
    id("com.android.application") version "8.7.3"
    id("org.jetbrains.kotlin.android") version "2.1.20"
}
android {
    namespace = "dev.caliper.consumer"
    compileSdk = 35
    defaultConfig {
        minSdk = 26
        targetSdk = 35
    }
    buildTypes {
        getByName("release") {
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
}
dependencies { implementation(files("agent.aar", "core.jar")) }
KTS
mkdir -p src/main/kotlin
cat > src/main/AndroidManifest.xml <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
  <application android:name=".Sample" />
</manifest>
XML
cat > src/main/kotlin/Sample.kt <<'KT'
package dev.caliper.consumer
import android.app.Application
import io.caliper.apm.*
import io.caliper.apm.android.*

class Sample : Application() {
    override fun onCreate() {
        super.onCreate()
        val identity = ResourceIdentity(packageName, appVersion = "1", buildNumber = "10",
            installHash = "0000111122223333")
        CaliperAndroidAgent.install(this, CaliperConfig("https://collector.invalid", resource = identity))
    }
}
KT
"${GRADLE_BIN:-gradle}" "$@" assembleRelease
test -s build/outputs/mapping/release/mapping.txt
apk="$(find build/outputs/apk/release -name '*.apk' -print -quit)"
unzip -Z1 "$apk" | grep 'lib/arm64-v8a/libcaliper_native.so'
echo "Release APK, R8 mapping and ARM64 crash library verified."
