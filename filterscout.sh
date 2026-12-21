#!/usr/bin/env bash
# FilterScout one-file source generator.
# Run from the repository root: bash filterscout.sh
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 is required" >&2; exit 1; }

TMP_GENERATOR="${TMPDIR:-/tmp}/filterscout_generator_${USER:-runner}.py"
trap 'rm -f "$TMP_GENERATOR"' EXIT
cat > "$TMP_GENERATOR" <<'PY_FILTERSCOUT_GENERATOR'
#!/usr/bin/env python3
"""
generate_filterscout.py — Generates the complete FilterScout Android Gradle repository
(Kotlin + Jetpack Compose + SQLite + OkHttp + GeckoView arm64-v8a + GitHub Actions CI)
ready to push directly to GitHub Actions.

Usage:
    python3 generate_filterscout.py
"""

from __future__ import annotations

import json
import re
import shutil
import xml.etree.ElementTree as ET
from pathlib import Path

WORK = Path("filterscout-android-repo")


def write_file(rel: str, content: str) -> None:
    p = WORK / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(content.lstrip("\n"), encoding="utf-8", newline="\n")


def build_repo() -> None:
    # Preserve the repository and user-created files. Generated files below are
    # updated in place; unrelated files are never deleted by regeneration.
    WORK.mkdir(parents=True, exist_ok=True)

    # 1. Root Gradle, Version Catalog, Wrapper Props, License, Docs & CI Workflow
    write_file("settings.gradle.kts", r'''
pluginManagement {
    repositories {
        google {
            content {
                includeGroupByRegex("com\\.android.*")
                includeGroupByRegex("com\\.google.*")
                includeGroupByRegex("androidx.*")
            }
        }
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
        maven {
            url = uri("https://maven.mozilla.org/maven2/")
            content {
                includeGroupByRegex("org\\.mozilla\\..*")
            }
        }
    }
}

rootProject.name = "FilterScout"
include(":app")
''')

    write_file("build.gradle.kts", r'''
// Root build file — AGP 9.3.1 provides built-in Kotlin support.
// Do NOT apply `org.jetbrains.kotlin.android` on AGP 9+ (duplicate 'kotlin' extension error).
// Declaring the Compose compiler plugin here with `apply false` aligns built-in KGP to 2.4.21,
// matching GeckoView's bundled kotlin-stdlib.
plugins {
    alias(libs.plugins.android.application) apply false
    alias(libs.plugins.kotlin.compose) apply false
}
''')

    write_file("gradle.properties", r'''
org.gradle.jvmargs=-Xmx3072m -Dfile.encoding=UTF-8
org.gradle.parallel=true
org.gradle.configuration-cache=true
android.useAndroidX=true
android.nonTransitiveRClass=true
''')

    write_file("gradle/wrapper/gradle-wrapper.properties", r'''
distributionBase=GRADLE_USER_HOME
distributionPath=wrapper/dists
distributionUrl=https\://services.gradle.org/distributions/gradle-9.5.0-bin.zip
networkTimeout=10000
validateDistributionUrl=true
zipStoreBase=GRADLE_USER_HOME
zipStorePath=wrapper/dists
''')

    write_file("gradle/libs.versions.toml", r'''
[versions]
agp = "9.3.1"
kotlin = "2.4.21"
composeBom = "2026.12.00"
coreKtx = "1.18.0"
lifecycle = "2.10.0"
activityCompose = "1.13.0"
coroutines = "1.11.0"
okhttp = "5.5.1"
geckoview = "159.0.20261022150525"
junit = "4.13.2"

[libraries]
androidx-core-ktx = { group = "androidx.core", name = "core-ktx", version.ref = "coreKtx" }
androidx-lifecycle-runtime-ktx = { group = "androidx.lifecycle", name = "lifecycle-runtime-ktx", version.ref = "lifecycle" }
androidx-lifecycle-viewmodel-compose = { group = "androidx.lifecycle", name = "lifecycle-viewmodel-compose", version.ref = "lifecycle" }
androidx-activity-compose = { group = "androidx.activity", name = "activity-compose", version.ref = "activityCompose" }

androidx-compose-bom = { group = "androidx.compose", name = "compose-bom", version.ref = "composeBom" }
androidx-compose-ui = { group = "androidx.compose.ui", name = "ui" }
androidx-compose-ui-graphics = { group = "androidx.compose.ui", name = "ui-graphics" }
androidx-compose-ui-tooling-preview = { group = "androidx.compose.ui", name = "ui-tooling-preview" }
androidx-compose-material3 = { group = "androidx.compose.material3", name = "material3" }
androidx-compose-foundation = { group = "androidx.compose.foundation", name = "foundation" }

kotlinx-coroutines-android = { group = "org.jetbrains.kotlinx", name = "kotlinx-coroutines-android", version.ref = "coroutines" }
okhttp = { group = "com.squareup.okhttp3", name = "okhttp", version.ref = "okhttp" }
geckoview-arm64 = { group = "org.mozilla.geckoview", name = "geckoview-arm64-v8a", version.ref = "geckoview" }

junit = { group = "junit", name = "junit", version.ref = "junit" }

[plugins]
android-application = { id = "com.android.application", version.ref = "agp" }
kotlin-compose = { id = "org.jetbrains.kotlin.plugin.compose", version.ref = "kotlin" }
''')

    write_file(".gitignore", r'''
*.iml
.gradle/
/local.properties
.idea/
.DS_Store
/build/
/app/build/
*.apk
*.aab
*.jks
*.keystore
captures/
.externalNativeBuild/
.cxx/
''')

    # GitHub Actions workflow is maintained separately in Filterscout.yml.

    # 2. app/build.gradle.kts & ProGuard
    write_file("app/build.gradle.kts", r'''
import java.io.File

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

android {
    namespace = "dev.stillbyte.filterscout"
    compileSdk = 37

    defaultConfig {
        applicationId = "dev.stillbyte.filterscout"
        minSdk = 26
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0"

        ndk {
            abiFilters += "arm64-v8a"
        }
    }

    val releaseStorePath = System.getenv("RELEASE_STORE_FILE")
    val hasReleaseKeystore = !releaseStorePath.isNullOrBlank() && File(releaseStorePath).exists()

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = File(releaseStorePath!!)
                storePassword = System.getenv("RELEASE_STORE_PASSWORD")
                keyAlias = System.getenv("RELEASE_KEY_ALIAS")
                keyPassword = System.getenv("RELEASE_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            isShrinkResources = false
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    packaging {
        resources {
            excludes += "/META-INF/{AL2.0,LGPL2.1}"
        }
    }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.lifecycle.runtime.ktx)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.activity.compose)

    val composeBom = platform(libs.androidx.compose.bom)
    implementation(composeBom)
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.ui.graphics)
    implementation(libs.androidx.compose.ui.tooling.preview)
    implementation(libs.androidx.compose.foundation)
    implementation(libs.androidx.compose.material3)

    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.okhttp)
    implementation(libs.geckoview.arm64)

    testImplementation(libs.junit)
}
''')

    write_file("app/proguard-rules.pro", r'''
-keep class okhttp3.internal.publicsuffix.PublicSuffixDatabase
-keepnames class okhttp3.internal.publicsuffix.PublicSuffixDatabase
-dontwarn okhttp3.**

-keep class org.mozilla.geckoview.** { *; }
-keep interface org.mozilla.geckoview.** { *; }
''')

    # 3. AndroidManifest & Resources
    write_file("app/src/main/AndroidManifest.xml", r'''
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">

    <uses-permission android:name="android.permission.INTERNET" />

    <application
        android:allowBackup="false"
        android:fullBackupContent="false"
        android:dataExtractionRules="@xml/data_extraction_rules"
        android:icon="@mipmap/ic_launcher"
        android:roundIcon="@mipmap/ic_launcher_round"
        android:label="@string/app_name"
        android:networkSecurityConfig="@xml/network_security_config"
        android:supportsRtl="true"
        android:theme="@style/Theme.FilterScout"
        android:usesCleartextTraffic="false">

        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:windowSoftInputMode="adjustResize">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
    </application>
</manifest>
''')

    write_file("app/src/main/res/values/strings.xml", r'''
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="app_name">FilterScout</string>
</resources>
''')

    write_file("app/src/main/res/values/themes.xml", r'''
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <style name="Theme.FilterScout" parent="android:Theme.Material.Light.NoActionBar" />
</resources>
''')

    write_file("app/src/main/res/xml/network_security_config.xml", r'''
<?xml version="1.0" encoding="utf-8"?>
<network-security-config>
    <base-config cleartextTrafficPermitted="false">
        <trust-anchors>
            <certificates src="system" />
        </trust-anchors>
    </base-config>
</network-security-config>
''')

    write_file("app/src/main/res/xml/data_extraction_rules.xml", r'''
<?xml version="1.0" encoding="utf-8"?>
<data-extraction-rules>
    <cloud-backup>
        <exclude domain="root" path="." />
        <exclude domain="file" path="." />
        <exclude domain="database" path="." />
        <exclude domain="sharedpref" path="." />
    </cloud-backup>
    <device-transfer>
        <exclude domain="root" path="." />
        <exclude domain="file" path="." />
        <exclude domain="database" path="." />
        <exclude domain="sharedpref" path="." />
    </device-transfer>
</data-extraction-rules>
''')

    write_file("app/src/main/res/drawable/ic_launcher_background.xml", r'''
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path
        android:fillColor="#0F172A"
        android:pathData="M0,0h108v108h-108z" />
</vector>
''')

    write_file("app/src/main/res/drawable/ic_launcher_foreground.xml", r'''
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path
        android:fillColor="#38BDF8"
        android:pathData="M54,24 L78,34 V54 C78,68 67,79 54,84 C41,79 30,68 30,54 V34 Z" />
    <path
        android:fillColor="#0F172A"
        android:pathData="M54,32 L70,39 V54 C70,64 63,72 54,76 C45,72 38,64 38,54 V39 Z" />
    <path
        android:fillColor="#E2E8F0"
        android:pathData="M43,45 H65 V49 H43 Z M47,53 H61 V57 H47 Z M51,61 H57 V65 H51 Z" />
</vector>
''')

    write_file("app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml", r'''
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_foreground" />
</adaptive-icon>
''')

    write_file("app/src/main/res/mipmap-anydpi-v26/ic_launcher_round.xml", r'''
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_foreground" />
</adaptive-icon>
''')

    # 4. Built-in GeckoView Probe WebExtension (Manifest V2 + anti-SSRF guard)
    write_file("app/src/main/assets/probe_ext/manifest.json", json.dumps({
        "manifest_version": 2,
        "name": "FilterScout Probe",
        "version": "1.0.0",
        "permissions": [
            "webRequest",
            "webRequestBlocking",
            "<all_urls>",
            "nativeMessaging",
            "geckoViewAddons",
        ],
        "browser_specific_settings": {
            "gecko": {"id": "probe@filterscout.local"}
        },
        "background": {"scripts": ["background.js"]},
    }, indent=2) + "\n")

    write_file("app/src/main/assets/probe_ext/background.js", r'''
"use strict";

const NATIVE_APP = "filterscout_probe";
let port = null;

function ensurePort() {
  if (port) return port;
  try {
    port = browser.runtime.connectNative(NATIVE_APP);
    port.onDisconnect.addListener(() => {
      port = null;
    });
  } catch (_) {
    port = null;
  }
  return port;
}

ensurePort();

const PRIVATE_HOST_RE = /^(?:localhost|127\.\d+\.\d+\.\d+|10\.\d+\.\d+\.\d+|192\.168\.\d+\.\d+|172\.(?:1[6-9]|2\d|3[0-1])\.\d+\.\d+|169\.254\.\d+\.\d+|0\.0\.0\.0|\[?(?:0*:)+:1\]?|\[?::\]?|\[?f[cd][0-9a-f]{2}:.*|\[?fe80:.*|\[?::ffff:.*|100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d+\.\d+|.*\.(?:local|localhost))$/i;

function safeHostname(rawUrl) {
  if (!rawUrl || typeof rawUrl !== "string") return "";
  try {
    const parsed = new URL(rawUrl);
    if (parsed.protocol !== "https:" && parsed.protocol !== "http:") return "";
    return (parsed.hostname || "").toLowerCase().replace(/\.$/, "");
  } catch (_) {
    return "";
  }
}

browser.webRequest.onBeforeRequest.addListener(
  (details) => {
    let target;
    try {
      target = new URL(details.url);
    } catch (_) {
      return { cancel: true };
    }

    // data: and blob: never leave the device.
    if (target.protocol === "data:" || target.protocol === "blob:") {
      return {};
    }
    if (!["https:", "http:", "wss:", "ws:"].includes(target.protocol)) {
      return { cancel: true };
    }

    const targetHost = (target.hostname || "").toLowerCase().replace(/\.$/, "");
    if (!targetHost || PRIVATE_HOST_RE.test(targetHost)) {
      return { cancel: true };
    }

    const originHost = safeHostname(details.originUrl) || safeHostname(details.documentUrl);
    if (originHost && originHost !== targetHost) {
      const p = ensurePort();
      if (p) {
        try {
          p.postMessage({
            targetHost: targetHost,
            originHost: originHost,
            type: String(details.type || "other").toLowerCase(),
            isMainFrame: details.type === "main_frame"
          });
        } catch (_) {
          port = null;
        }
      }
    }

    // Observe requests without cancelling page resources. The probe must not
    // break images, media, fonts, or normal page functionality.
    return {};
  },
  { urls: ["<all_urls>"] },
  ["blocking"]
);
''')

    # 5. Kotlin Data Layer
    write_file("app/src/main/java/dev/stillbyte/filterscout/data/BlocklistModels.kt", r'''
package dev.stillbyte.filterscout.data

data class FeedPreset(
    val id: String,
    val label: String,
    val category: String,
    val url: String,
    val description: String,
    val defaultEnabled: Boolean,
    val isSafetyList: Boolean = false,
)

data class DomainRow(
    val host: String,
    val category: String,
    val source: String,
    val etld1: String,
    val isSelected: Boolean,
    val isProtected: Boolean,
)

data class ProbeHitRow(
    val targetHost: String,
    val etld1: String,
    val seenOnCount: Int,
    val reqTypes: String,
    val sampleSite: String,
    val isSelected: Boolean,
    val isProtected: Boolean,
)

data class FeedSyncState(
    val feedId: String,
    val rowCount: Long,
    val lastSyncedEpochMs: Long,
    val lastError: String? = null,
)

enum class ExportMode(val label: String, val defaultRepoPath: String) {
    SITE_BLOCK("Mode A: Site Block (||domain^)", "adult/filterscout_adult.txt"),
    AD_SERVERS("Mode B: Ad/Tracker Servers (\$third-party)", "easylist/filterscout_adservers.txt"),
}

data class GitHubSyncConfig(
    val owner: String = "stillbytedev",
    val repo: String = "custom-filterlist-repo",
    val branch: String = "main",
    val path: String = "adult/filterscout_adult.txt",
    val commitMessage: String = "chore(filterscout): update filter module",
)

object BuiltInFeeds {
    // Active upstream feeds checked Dec 2026; blocklistproject/Lists was archived Oct 27, 2026.
    val ALL: List<FeedPreset> = listOf(
        FeedPreset(
            id = "oisd-nsfw-small",
            label = "oisd NSFW Small (Recommended)",
            category = "adult",
            url = "https://nsfw-small.oisd.nl",
            description = "ABP format; Tranco top-1M NSFW subset for fast mobile sync.",
            defaultEnabled = true,
        ),
        FeedPreset(
            id = "oisd-nsfw-full",
            label = "oisd NSFW Full (Opt-in)",
            category = "adult",
            url = "https://nsfw.oisd.nl",
            description = "Full oisd NSFW superset (avoid enabling alongside Small).",
            defaultEnabled = false,
        ),
        FeedPreset(
            id = "hagezi-nsfw",
            label = "HaGeZi NSFW",
            category = "adult",
            url = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/nsfw.txt",
            description = "Actively maintained HaGeZi adult blocklist (Adblock syntax).",
            defaultEnabled = false,
        ),
        FeedPreset(
            id = "hagezi-gambling",
            label = "HaGeZi Gambling",
            category = "gambling",
            url = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/gambling.txt",
            description = "Gambling, betting, and casino domains (Adblock syntax).",
            defaultEnabled = true,
        ),
        FeedPreset(
            id = "hagezi-anti-piracy",
            label = "HaGeZi Anti-Piracy",
            category = "piracy",
            url = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/anti.piracy.txt",
            description = "Piracy, warez, and streaming-mirror sites (Adblock syntax).",
            defaultEnabled = true,
        ),
        FeedPreset(
            id = "stevenblack-gambling-porn",
            label = "StevenBlack Gambling + Porn",
            category = "adult",
            url = "https://raw.githubusercontent.com/StevenBlack/hosts/master/alternates/gambling-porn/hosts",
            description = "Hosts format (0.0.0.0 prefix auto-stripped).",
            defaultEnabled = false,
        ),
        FeedPreset(
            id = "ut1-gambling",
            label = "UT1 Gambling (Opt-in)",
            category = "gambling",
            url = "https://raw.githubusercontent.com/olbat/ut1-blacklists/master/blacklists/gambling/domains",
            description = "Daily-synced Université Toulouse Capitole mirror (plain domains).",
            defaultEnabled = false,
        ),
        FeedPreset(
            id = "ut1-sexual-education",
            label = "UT1 Sexual Education (Safety Diff)",
            category = "safety",
            url = "https://raw.githubusercontent.com/olbat/ut1-blacklists/master/blacklists/sexual_education/domains",
            description = "Flags health/education sites in protected_domains to reduce false positives.",
            defaultEnabled = true,
            isSafetyList = true,
        ),
    )

    val DEFAULT_PROTECTED_DOMAINS: List<String> = listOf(
        "onlinesbi.sbi",
        "sbi.co.in",
        "hdfcbank.com",
        "icicibank.com",
        "axisbank.com",
        "kotak.com",
        "paytm.com",
        "phonepe.com",
        "razorpay.com",
        "npci.org.in",
        "zerodha.com",
        "groww.in",
        "policybazaar.com",
        "uidai.gov.in",
        "incometax.gov.in",
        "gst.gov.in",
        "digilocker.gov.in",
        "passportindia.gov.in",
        "epfindia.gov.in",
        "fonts.googleapis.com",
        "fonts.gstatic.com",
        "ajax.googleapis.com",
        "cdn.jsdelivr.net",
        "cdnjs.cloudflare.com",
        "challenges.cloudflare.com",
        "unpkg.com",
        "code.jquery.com",
    )

    /** Protected as exact hosts only, so their ad subdomains can still be blocked. */
    val EXACT_PROTECTED: Set<String> = setOf(
        "google.com", "youtube.com", "googleapis.com", "gstatic.com", "googleusercontent.com", "cloudflare.com",
        "github.com", "microsoft.com", "apple.com", "amazon.com", "amazon.in", "facebook.com", "instagram.com",
        "whatsapp.com", "wikipedia.org", "jsdelivr.net",
    )

    val CATEGORY_SYNONYMS: Map<String, Set<String>> = mapOf(
        "porn" to setOf("adult"),
        "nsfw" to setOf("adult"),
        "xxx" to setOf("adult"),
        "sex" to setOf("adult"),
        "adult" to setOf("adult"),
        "bet" to setOf("gambling"),
        "betting" to setOf("gambling"),
        "casino" to setOf("gambling"),
        "gambling" to setOf("gambling"),
        "satta" to setOf("gambling"),
        "piracy" to setOf("piracy"),
        "warez" to setOf("piracy"),
        "torrent" to setOf("piracy"),
        "movies" to setOf("piracy"),
        "discovered" to setOf("discovered"),
    )

    fun resolveSynonymCategory(query: String): String? {
        val cleaned = query.trim().lowercase()
        return CATEGORY_SYNONYMS[cleaned]?.firstOrNull()
    }
}
''')

    write_file("app/src/main/java/dev/stillbyte/filterscout/data/BlocklistParser.kt", r'''
package dev.stillbyte.filterscout.data

import java.net.URI
import java.net.URLDecoder
import java.nio.charset.StandardCharsets

object BlocklistParser {

    private val ABP_HOST_RE = Regex("^\\|\\|([a-z0-9](?:[a-z0-9.-]*[a-z0-9])?)\\^", RegexOption.IGNORE_CASE)
    private val HOSTS_LINE_RE = Regex("^(?:0\\.0\\.0\\.0|127\\.0\\.0\\.1)\\s+([a-z0-9](?:[a-z0-9.-]*[a-z0-9])?)", RegexOption.IGNORE_CASE)
    private val PLAIN_HOST_RE = Regex("^[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?\\.(?:[a-z]{2,}|xn--[a-z0-9-]{2,})$", RegexOption.IGNORE_CASE)
    private val VALID_HOST_RE = Regex("^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+$")

    private val IPV4_RE = Regex("^(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})$")
    private val DDG_HREF_RE = Regex("href=[\"']([^\"']*uddg=[^\"']+|https?://[^\"']+)[\"']", RegexOption.IGNORE_CASE)
    private val DDG_UDDG_RE = Regex("[?&]uddg=([^&]+)", RegexOption.IGNORE_CASE)
    private val JSON_URL_RE = Regex("\"url\"\\s*:\\s*\"(https?:\\\\/\\\\/[^\"]+|https?://[^\"]+)\"")

    private val MULTI_PART_SUFFIXES = setOf(
        "co.in", "net.in", "org.in", "gen.in", "firm.in", "ind.in", "gov.in", "nic.in", "ac.in", "edu.in", "res.in",
        "co.uk", "org.uk", "gov.uk", "ac.uk", "com.au", "net.au", "org.au", "co.jp", "co.za", "com.br", "co.nz",
    )

    private val BLOCKED_TLDS = setOf(
        "com", "org", "net", "in", "co.in", "gov.in", "nic.in", "ac.in", "edu", "io", "app", "dev", "sbi", "bank",
    )

    /** Suffixes shared by unrelated owners: never emit a rule for the suffix itself. */
    private val SHARED_SUFFIXES = setOf(
        "github.io", "gitlab.io", "blogspot.com", "wordpress.com", "pages.dev", "workers.dev", "netlify.app",
        "vercel.app", "web.app", "firebaseapp.com", "appspot.com", "cloudfront.net", "amazonaws.com",
        "azurewebsites.net", "herokuapp.com", "onrender.com", "com.pk", "co.ke", "com.bd", "com.ng", "co.id",
        "com.tr", "com.cn", "com.mx", "com.ar", "co.kr", "com.sg", "com.my", "com.hk", "com.tw", "com.ph",
        "com.vn", "co.th", "com.ua", "co.il", "com.sa", "com.eg", "com.np", "com.lk",
    )

    /** ABP options that still mean "block this whole host". Anything else is skipped. */
    private val SAFE_OPTIONS = setOf("all", "document", "doc", "third-party", "3p")
    private val DDG_RESULT_RE = Regex("<a[^>]*class=[\"'][^\"']*result__a[^\"']*[\"'][^>]*>", RegexOption.IGNORE_CASE)

    private fun abpHost(line: String): String? {
        val match = ABP_HOST_RE.find(line) ?: return null
        val rest = line.substring(match.range.last + 1).trim().removePrefix("|")
        val safe = rest.isEmpty() || (rest.startsWith("$") && rest.drop(1).split(',').all { it in SAFE_OPTIONS })
        return if (safe) match.groupValues[1] else null
    }

    private val IGNORED_SEARCH_HOSTS = setOf(
        "duckduckgo.com", "html.duckduckgo.com", "lite.duckduckgo.com", "external-content.duckduckgo.com",
        "www.google.com", "google.com", "w3.org", "schema.org",
    )

    fun parseHostLine(raw: String): String? {
        val line = raw.trim()
        if (line.isEmpty() || line.startsWith("!") || line.startsWith("#") || line.startsWith("[")) return null
        if (line.startsWith("@@") || "##" in line || "#@#" in line || line.startsWith("/")) return null
        val candidate = when {
            line.startsWith("||") -> abpHost(line)
            line.startsWith("0.0.0.0") || line.startsWith("127.0.0.1") -> HOSTS_LINE_RE.find(line)?.groupValues?.get(1)
            else -> {
                val firstToken = line.substringBefore('#').trim().substringBefore(' ')
                if (PLAIN_HOST_RE.matches(firstToken)) firstToken else null
            }
        } ?: return null
        return normalizeHost(candidate)
    }

    fun normalizeHost(raw: String): String? {
        val full = raw.trim().lowercase().trimEnd('.')
        val bare = full.removePrefix("www.")
        val cleaned = if (bare in SHARED_SUFFIXES) full else bare
        if (cleaned.isEmpty() || cleaned == "localhost" || cleaned.length > 253) return null
        if (!VALID_HOST_RE.matches(cleaned) || isTldOnly(cleaned) || isPrivateOrLoopbackHost(cleaned)) return null
        return cleaned
    }

    fun normalizeExactSubdomain(raw: String): String? {
        val cleaned = raw.trim().lowercase().trimEnd('.')
        if (cleaned.isEmpty() || cleaned == "localhost" || cleaned.length > 253) return null
        if (!VALID_HOST_RE.matches(cleaned) || isTldOnly(cleaned) || isPrivateOrLoopbackHost(cleaned)) return null
        return cleaned
    }

    fun isTldOnly(host: String): Boolean {
        val h = host.trim().lowercase().trimEnd('.')
        return '.' !in h || h in BLOCKED_TLDS || h in MULTI_PART_SUFFIXES || h in SHARED_SUFFIXES
    }

    fun isPrivateOrLoopbackHost(rawHost: String): Boolean {
        val h = rawHost.trim().lowercase().removePrefix("[").removeSuffix("]").trimEnd('.')
        if (h.isEmpty() || h == "localhost" || h.endsWith(".localhost") || h.endsWith(".local")) return true
        // IPv6 prefixes apply only to IPv6 text, never to names such as fc2.com or fdroid.org.
        if (':' in h && (h == "::1" || h == "::" || h == "0:0:0:0:0:0:0:1" || h.startsWith("fe80:") ||
                h.startsWith("fc") || h.startsWith("fd") || h.startsWith("::ffff:"))) return true
        val m = IPV4_RE.matchEntire(h)
        if (m == null) {
            // 2130706433, 127.1 and 0x7f.1 are other spellings of an IP address.
            val last = h.substringAfterLast('.')
            return ':' !in h && (last.isNotEmpty() && last.all { it.isDigit() } || last.startsWith("0x"))
        }
        if (m.groupValues.drop(1).any { it.length > 1 && it.startsWith("0") }) return true
        val octets = m.groupValues.drop(1).map { it.toIntOrNull() ?: return true }
        if (octets.any { it !in 0..255 }) return true
        val (a, b) = octets[0] to octets[1]
        return a == 0 || a == 10 || a == 127 ||
            (a == 169 && b == 254) ||
            (a == 172 && b in 16..31) ||
            (a == 192 && b == 168) ||
            (a == 100 && b in 64..127)
    }

    fun isSafeExternalUrl(rawUrl: String, allowPrivateLan: Boolean = false): Boolean {
        return try {
            val uri = URI(rawUrl.trim())
            val scheme = uri.scheme?.lowercase() ?: return false
            if (scheme != "https" && scheme != "http") return false
            val host = uri.host?.lowercase() ?: return false
            if (!allowPrivateLan && isPrivateOrLoopbackHost(host)) return false
            true
        } catch (_: Exception) {
            false
        }
    }

    fun fallbackEtld1(rawHost: String): String {
        val h = rawHost.trim().lowercase().trimEnd('.')
        val labels = h.split('.')
        if (labels.size <= 2) return h
        val lastTwo = "${labels[labels.size - 2]}.${labels[labels.size - 1]}"
        return if (lastTwo in MULTI_PART_SUFFIXES && labels.size >= 3) {
            "${labels[labels.size - 3]}.$lastTwo"
        } else {
            lastTwo
        }
    }

    fun extractHostsFromDuckDuckGoHtml(html: String): List<String> {
        val found = LinkedHashSet<String>()
        val resultLinks = DDG_RESULT_RE.findAll(html).joinToString(" ") { it.value }
        for (m in DDG_HREF_RE.findAll(resultLinks.ifEmpty { html })) {
            var href = m.groupValues[1].replace("&amp;", "&")
            val uddg = DDG_UDDG_RE.find(href)?.groupValues?.get(1)
            if (uddg != null) {
                href = try {
                    URLDecoder.decode(uddg, StandardCharsets.UTF_8.name())
                } catch (_: Exception) {
                    continue
                }
            }
            if (!href.startsWith("http://") && !href.startsWith("https://")) continue
            val host = try {
                URI(href).host?.lowercase()?.trimEnd('.') ?: continue
            } catch (_: Exception) {
                continue
            }
            if (host in IGNORED_SEARCH_HOSTS || host.endsWith(".duckduckgo.com")) continue
            normalizeHost(host)?.let { found.add(it) }
        }
        return found.toList()
    }

    fun extractHostsFromSearxngJson(jsonBody: String): List<String> {
        val found = LinkedHashSet<String>()
        for (m in JSON_URL_RE.findAll(jsonBody)) {
            val rawUrl = m.groupValues[1].replace("\\/", "/")
            val host = try {
                URI(rawUrl).host?.lowercase()?.trimEnd('.') ?: continue
            } catch (_: Exception) {
                continue
            }
            normalizeHost(host)?.let { found.add(it) }
        }
        return found.toList()
    }

    fun isGzipMagicBytes(header: ByteArray, length: Int): Boolean {
        return length >= 2 && (header[0].toInt() and 0xFF) == 0x1F && (header[1].toInt() and 0xFF) == 0x8B
    }
}
''')

    write_file("app/src/main/java/dev/stillbyte/filterscout/data/FilterDatabase.kt", r'''
package dev.stillbyte.filterscout.data

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.io.BufferedInputStream
import java.io.BufferedReader
import java.io.InputStream
import java.io.InputStreamReader
import java.util.zip.GZIPInputStream

class FilterDatabase(context: Context) : SQLiteOpenHelper(context, DB_NAME, null, DB_VERSION) {

    override fun onConfigure(db: SQLiteDatabase) {
        super.onConfigure(db)
        db.enableWriteAheadLogging()
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS domains (
                host TEXT NOT NULL,
                category TEXT NOT NULL,
                source TEXT NOT NULL,
                etld1 TEXT NOT NULL,
                is_selected INTEGER NOT NULL DEFAULT 0,
                is_protected INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (host, category)
            )
            """.trimIndent()
        )
        db.execSQL("CREATE INDEX IF NOT EXISTS idx_domains_cat_host ON domains(category, host)")
        db.execSQL("CREATE INDEX IF NOT EXISTS idx_domains_selected ON domains(is_selected, is_protected)")

        db.execSQL("CREATE TABLE IF NOT EXISTS protected_domains (host TEXT PRIMARY KEY)")

        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS probe_hits (
                target_host TEXT PRIMARY KEY,
                etld1 TEXT NOT NULL,
                seen_on_count INTEGER NOT NULL DEFAULT 1,
                req_types TEXT NOT NULL,
                sample_site TEXT NOT NULL,
                is_selected INTEGER NOT NULL DEFAULT 1,
                is_protected INTEGER NOT NULL DEFAULT 0
            )
            """.trimIndent()
        )
        db.execSQL("CREATE INDEX IF NOT EXISTS idx_probe_hits_count ON probe_hits(seen_on_count DESC)")

        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS feed_sync_state (
                feed_id TEXT PRIMARY KEY,
                row_count INTEGER NOT NULL,
                last_synced_epoch_ms INTEGER NOT NULL,
                last_error TEXT
            )
            """.trimIndent()
        )
        db.execSQL("CREATE TABLE IF NOT EXISTS probe_sites (target_host TEXT NOT NULL, site TEXT NOT NULL, PRIMARY KEY (target_host, site))")
        db.execSQL("CREATE INDEX IF NOT EXISTS idx_domains_source ON domains(source)")
        seedDefaultProtected(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        onCreate(db)
        db.execSQL("UPDATE probe_hits SET is_selected = 0, seen_on_count = 1")
    }

    override fun onOpen(db: SQLiteDatabase) {
        super.onOpen(db)
        if (!db.isReadOnly) seedDefaultProtected(db)
    }

    private fun seedDefaultProtected(db: SQLiteDatabase) {
        val ps = db.compileStatement("INSERT OR IGNORE INTO protected_domains(host) VALUES (?)")
        try {
            for (d in BuiltInFeeds.DEFAULT_PROTECTED_DOMAINS) {
                ps.clearBindings()
                ps.bindString(1, d)
                ps.executeInsert()
            }
        } finally {
            ps.close()
        }
    }

    fun etld1Of(host: String): String {
        return try {
            "https://$host/".toHttpUrlOrNull()?.topPrivateDomain() ?: BlocklistParser.fallbackEtld1(host)
        } catch (_: Throwable) {
            BlocklistParser.fallbackEtld1(host)
        }
    }

    fun importProtectedStream(rawStream: InputStream, hintGzip: Boolean): Long {
        val db = writableDatabase
        val buffered = BufferedInputStream(rawStream, 64 * 1024)
        buffered.mark(4)
        val header = ByteArray(2)
        val read = buffered.read(header)
        buffered.reset()
        val isGz = hintGzip || BlocklistParser.isGzipMagicBytes(header, read)
        val reader = BufferedReader(InputStreamReader(if (isGz) GZIPInputStream(buffered) else buffered, Charsets.UTF_8), 64 * 1024)

        val ps = db.compileStatement("INSERT OR IGNORE INTO protected_domains(host) VALUES (?)")
        var count = 0L
        db.beginTransaction()
        try {
            reader.forEachLine { raw ->
                val host = BlocklistParser.parseHostLine(raw) ?: return@forEachLine
                ps.clearBindings()
                ps.bindString(1, host)
                ps.executeInsert()
                count++
            }
            if (count == 0L) throw java.io.IOException("No domains found in the downloaded list")
            protectedCache = null
            refreshProtectedFlagsInternal(db)
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
            ps.close()
            reader.close()
        }
        return count
    }

    fun importDomainStream(
        rawStream: InputStream,
        hintGzip: Boolean,
        category: String,
        source: String,
        batchSize: Int = 5_000,
        maxRows: Long = 1_500_000L,
        onProgress: (Long) -> Unit = {},
    ): Long {
        val db = writableDatabase
        val buffered = BufferedInputStream(rawStream, 64 * 1024)
        buffered.mark(4)
        val header = ByteArray(2)
        val read = buffered.read(header)
        buffered.reset()
        val isGz = hintGzip || BlocklistParser.isGzipMagicBytes(header, read)
        val reader = BufferedReader(InputStreamReader(if (isGz) GZIPInputStream(buffered) else buffered, Charsets.UTF_8), 64 * 1024)

        val protectedSet = loadProtectedSet(db)
        val ps = db.compileStatement(
            "INSERT OR IGNORE INTO domains(host, category, source, etld1, is_selected, is_protected) VALUES (?, ?, ?, ?, 0, ?)"
        )

        var count = 0L
        db.beginTransaction()
        try {
            db.execSQL("CREATE TEMP TABLE IF NOT EXISTS keep_selected (host TEXT PRIMARY KEY)")
            db.execSQL("DELETE FROM keep_selected")
            db.execSQL("INSERT OR IGNORE INTO keep_selected SELECT host FROM domains WHERE source = ? AND is_selected = 1", arrayOf(source))
            db.execSQL("DELETE FROM domains WHERE source = ?", arrayOf(source))
            var line: String? = reader.readLine()
            while (line != null && count < maxRows) {
                val host = BlocklistParser.parseHostLine(line)
                if (host != null) {
                    val isProt = if (matchesProtected(host, protectedSet)) 1L else 0L
                    ps.clearBindings()
                    ps.bindString(1, host)
                    ps.bindString(2, category)
                    ps.bindString(3, source)
                    ps.bindString(4, etld1Of(host))
                    ps.bindLong(5, isProt)
                    ps.executeInsert()
                    count++
                    if (count % batchSize == 0L) onProgress(count)
                }
                line = reader.readLine()
            }
            // Zero rows means a wrong or broken download: throwing rolls back and keeps the old data.
            if (count == 0L) throw java.io.IOException("No domains found in the downloaded list")
            db.execSQL("UPDATE domains SET is_selected = 1 WHERE source = ? AND is_protected = 0 AND host IN (SELECT host FROM keep_selected)", arrayOf(source))
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
            ps.close()
            reader.close()
        }
        onProgress(count)
        return count
    }

    fun upsertDiscoveredHosts(hosts: Collection<String>, category: String = "discovered", source: String = "live-search"): List<String> {
        if (hosts.isEmpty()) return emptyList()
        val db = writableDatabase
        val protectedSet = loadProtectedSet(db)
        val ps = db.compileStatement(
            "INSERT OR IGNORE INTO domains(host, category, source, etld1, is_selected, is_protected) VALUES (?, ?, ?, ?, 0, ?)"
        )
        val found = mutableListOf<String>()
        db.beginTransaction()
        try {
            for (raw in hosts) {
                val host = BlocklistParser.normalizeHost(raw) ?: continue
                val etld1 = etld1Of(host)
                val isProt = if (matchesProtected(host, protectedSet)) 1L else 0L
                ps.clearBindings()
                ps.bindString(1, host)
                ps.bindString(2, category)
                ps.bindString(3, source)
                ps.bindString(4, etld1)
                ps.bindLong(5, isProt)
                ps.executeInsert()
                found.add(host)
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
            ps.close()
        }
        return found
    }

    fun saveFeedSyncState(feedId: String, rowCount: Long, error: String? = null) {
        val kept = if (error == null) rowCount else getFeedSyncStates()[feedId]?.rowCount ?: 0L
        val cv = ContentValues().apply {
            put("feed_id", feedId)
            put("row_count", kept)
            put("last_synced_epoch_ms", System.currentTimeMillis())
            put("last_error", error)
        }
        writableDatabase.insertWithOnConflict("feed_sync_state", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
    }

    fun getFeedSyncStates(): Map<String, FeedSyncState> {
        val map = mutableMapOf<String, FeedSyncState>()
        readableDatabase.rawQuery("SELECT feed_id, row_count, last_synced_epoch_ms, last_error FROM feed_sync_state", null).use { c ->
            while (c.moveToNext()) {
                val id = c.getString(0)
                map[id] = FeedSyncState(id, c.getLong(1), c.getLong(2), if (c.isNull(3)) null else c.getString(3))
            }
        }
        return map
    }

    fun queryDomains(query: String, categoryFilter: String?, limit: Int = 100, offset: Int = 0, onlyHosts: List<String>? = null): List<DomainRow> {
        val trimmed = query.trim().lowercase()
        val chip = categoryFilter?.takeIf { it.isNotBlank() }
        val synonym = if (chip == null) BuiltInFeeds.resolveSynonymCategory(trimmed) else null
        val args = mutableListOf<String>()
        val clauses = mutableListOf<String>()

        if (onlyHosts != null) {
            val hosts = onlyHosts.take(500)
            if (hosts.isEmpty()) return emptyList()
            clauses.add("host IN (${hosts.joinToString(",") { "?" }})")
            args.addAll(hosts)
            clauses.add("category = ?")
            args.add("discovered")
        } else {
            (chip ?: synonym)?.let { clauses.add("category = ?"); args.add(it) }
            if (synonym == null && trimmed.isNotEmpty()) {
                val stop = setOf("free", "app", "site", "online", "the", "and", "for")
                val words = trimmed.split(Regex("\\s+"))
                val tokens = words.filter { it.length >= 3 && it !in stop }.ifEmpty { words }.take(8)
                clauses.add(tokens.joinToString(" OR ", "(", ")") { "host LIKE ?" })
                tokens.forEach { args.add("%$it%") }
            }
        }

        val where = if (clauses.isEmpty()) "" else "WHERE ${clauses.joinToString(" AND ")}"
        val sql = "SELECT host, category, source, etld1, is_selected, is_protected FROM domains $where ORDER BY is_selected DESC, host ASC LIMIT ? OFFSET ?"
        args.add(limit.toString()); args.add(offset.toString())

        val out = mutableListOf<DomainRow>()
        readableDatabase.rawQuery(sql, args.toTypedArray()).use { c ->
            while (c.moveToNext()) {
                out.add(DomainRow(c.getString(0), c.getString(1), c.getString(2), c.getString(3), c.getInt(4) == 1, c.getInt(5) == 1))
            }
        }
        return out
    }

    fun countDomains(): Long = readableDatabase.rawQuery("SELECT COUNT(*) FROM domains", null).use { if (it.moveToFirst()) it.getLong(0) else 0L }

    fun countSelectedDomains(): Long = readableDatabase.rawQuery(
        "SELECT COUNT(DISTINCT host) FROM domains WHERE is_selected = 1 AND is_protected = 0", null
    ).use { if (it.moveToFirst()) it.getLong(0) else 0L }

    fun getSelectedDomains(limit: Int = 5_000): List<String> {
        val out = mutableListOf<String>()
        readableDatabase.rawQuery(
            "SELECT DISTINCT host FROM domains WHERE is_selected = 1 AND is_protected = 0 ORDER BY host ASC LIMIT ?",
            arrayOf(limit.toString()),
        ).use { c -> while (c.moveToNext()) out.add(c.getString(0)) }
        return out
    }

    fun setDomainSelected(host: String, category: String, selected: Boolean) {
        val cv = ContentValues().apply { put("is_selected", if (selected) 1 else 0) }
        writableDatabase.update("domains", cv, "host = ? AND category = ?", arrayOf(host, category))
    }

    fun selectBatch(rows: List<DomainRow>, selected: Boolean) {
        val db = writableDatabase
        val ps = db.compileStatement("UPDATE domains SET is_selected = ? WHERE host = ? AND category = ? AND is_protected = 0")
        db.beginTransaction()
        try {
            for (r in rows) {
                ps.clearBindings()
                ps.bindLong(1, if (selected) 1L else 0L)
                ps.bindString(2, r.host)
                ps.bindString(3, r.category)
                ps.executeUpdateDelete()
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
            ps.close()
        }
    }

    fun clearAllSelections() {
        val cv = ContentValues().apply { put("is_selected", 0) }
        writableDatabase.update("domains", cv, "is_selected = 1", null)
    }

    fun clearCategory(category: String) {
        writableDatabase.delete("domains", "category = ?", arrayOf(category))
    }

    fun recordProbeHit(targetHostRaw: String, originHostRaw: String, reqType: String) {
        val targetHost = BlocklistParser.normalizeExactSubdomain(targetHostRaw) ?: return
        val originHost = BlocklistParser.normalizeExactSubdomain(originHostRaw) ?: return
        val targetEtld1 = etld1Of(targetHost)
        val originEtld1 = etld1Of(originHost)
        if (targetEtld1 == originEtld1) return

        val db = writableDatabase
        val isProt = if (matchesProtected(targetHost, loadProtectedSet(db))) 1 else 0
        val cleanType = reqType.trim().lowercase().take(24)

        db.beginTransaction()
        try {
            db.execSQL("INSERT OR IGNORE INTO probe_sites(target_host, site) VALUES (?, ?)", arrayOf(targetHost, originEtld1))
            val sites = db.rawQuery("SELECT COUNT(*) FROM probe_sites WHERE target_host = ?", arrayOf(targetHost)).use { c ->
                if (c.moveToFirst()) c.getInt(0) else 1
            }
            var oldTypes: String? = null
            db.rawQuery("SELECT req_types FROM probe_hits WHERE target_host = ?", arrayOf(targetHost)).use { c ->
                if (c.moveToFirst()) oldTypes = c.getString(0)
            }
            val types = (oldTypes.orEmpty().split(',').filter { it.isNotBlank() } + cleanType).toSortedSet().joinToString(",")
            val cv = ContentValues().apply {
                put("seen_on_count", sites); put("req_types", types); put("is_protected", isProt)
            }
            if (oldTypes == null) {
                cv.put("target_host", targetHost); cv.put("etld1", targetEtld1)
                cv.put("sample_site", originEtld1); cv.put("is_selected", 0)
                db.insert("probe_hits", null, cv)
            } else {
                db.update("probe_hits", cv, "target_host = ?", arrayOf(targetHost))
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun getProbeHits(limit: Int = 500): List<ProbeHitRow> {
        val out = mutableListOf<ProbeHitRow>()
        readableDatabase.rawQuery(
            "SELECT target_host, etld1, seen_on_count, req_types, sample_site, is_selected, is_protected FROM probe_hits ORDER BY seen_on_count DESC, target_host ASC LIMIT ?",
            arrayOf(limit.toString()),
        ).use { c ->
            while (c.moveToNext()) {
                out.add(ProbeHitRow(c.getString(0), c.getString(1), c.getInt(2), c.getString(3), c.getString(4), c.getInt(5) == 1, c.getInt(6) == 1))
            }
        }
        return out
    }

    fun setProbeHitSelected(targetHost: String, selected: Boolean) {
        val cv = ContentValues().apply { put("is_selected", if (selected) 1 else 0) }
        writableDatabase.update("probe_hits", cv, "target_host = ?", arrayOf(targetHost))
    }

    fun clearProbeHits() {
        writableDatabase.delete("probe_hits", null, null)
        writableDatabase.delete("probe_sites", null, null)
    }

    fun getSelectedProbeHosts(): List<String> {
        val out = mutableListOf<String>()
        readableDatabase.rawQuery(
            "SELECT target_host FROM probe_hits WHERE is_selected = 1 AND is_protected = 0 ORDER BY target_host ASC", null
        ).use { c -> while (c.moveToNext()) out.add(c.getString(0)) }
        return out
    }

    fun getProtectedSetSnapshot(): Set<String> = loadProtectedSet(readableDatabase)

    @Volatile private var protectedCache: Set<String>? = null

    private fun loadProtectedSet(db: SQLiteDatabase): Set<String> {
        protectedCache?.let { return it }
        val set = HashSet<String>()
        db.rawQuery("SELECT host FROM protected_domains", null).use { c ->
            while (c.moveToNext()) set.add(c.getString(0))
        }
        // Do not cache a set read in the middle of an import that may roll back.
        if (!db.inTransaction()) protectedCache = set
        return set
    }

    private fun matchesProtected(host: String, protectedSet: Set<String>): Boolean {
        if (host in protectedSet || host in BuiltInFeeds.EXACT_PROTECTED) return true
        var idx = host.indexOf('.')
        while (idx != -1) {
            if (host.substring(idx + 1) in protectedSet) return true
            idx = host.indexOf('.', idx + 1)
        }
        return false
    }

    private fun refreshProtectedFlagsInternal(db: SQLiteDatabase) {
        val protectedSet = loadProtectedSet(db)
        for (p in protectedSet) {
            db.execSQL("UPDATE domains SET is_protected = 1, is_selected = 0 WHERE host = ? OR host LIKE ?", arrayOf(p, "%.$p"))
            db.execSQL("UPDATE probe_hits SET is_protected = 1, is_selected = 0 WHERE target_host = ? OR target_host LIKE ?", arrayOf(p, "%.$p"))
        }
    }

    companion object {
        private const val DB_NAME = "filterscout.db"
        private const val DB_VERSION = 2
    }
}
''')

    write_file("app/src/main/java/dev/stillbyte/filterscout/data/FeedSyncRepository.kt", r'''
package dev.stillbyte.filterscout.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.IOException
import java.net.URLEncoder
import java.net.URI
import java.nio.charset.StandardCharsets
import java.util.concurrent.TimeUnit

class FeedSyncRepository(
    private val db: FilterDatabase,
    private val cacheDir: File,
    private val client: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(60, TimeUnit.SECONDS)
        .followRedirects(false)
        .followSslRedirects(false)
        .build(),
) {
    private fun executeSafeRedirects(initial: Request, allowPrivateLan: Boolean = false): okhttp3.Response {
        var request = initial
        repeat(6) {
            val response = client.newCall(request).execute()
            if (response.code !in 300..399) return response
            val location = response.header("Location")
            if (location.isNullOrBlank()) return response
            val nextUrl = try { URI(request.url.toString()).resolve(location).toString() }
                catch (_: Exception) { response.close(); throw IOException("Invalid redirect URL.") }
            response.close()
            if (!BlocklistParser.isSafeExternalUrl(nextUrl, allowPrivateLan = allowPrivateLan)) {
                throw SecurityException("Blocked unsafe redirect target.")
            }
            request = request.newBuilder().url(nextUrl).build()
        }
        throw IOException("Too many redirects.")
    }

    suspend fun syncFeed(preset: FeedPreset, onProgress: (Long) -> Unit = {}): Result<Long> =
        withContext(Dispatchers.IO) {
            if (!BlocklistParser.isSafeExternalUrl(preset.url, allowPrivateLan = false)) {
                return@withContext Result.failure(SecurityException("Blocked unsafe feed URL: ${preset.url}"))
            }
            val req = Request.Builder()
                .url(preset.url)
                .header("User-Agent", "FilterScout-Android/0.1 (+https://github.com/stillbytedev)")
                .build()
            try {
                executeSafeRedirects(req).use { resp ->
                    if (!resp.isSuccessful) {
                        val err = "HTTP ${resp.code} syncing ${preset.label}"
                        db.saveFeedSyncState(preset.id, 0L, err)
                        return@withContext Result.failure(IOException(err))
                    }
                    // Finish the download first so the database is not locked while waiting on the network.
                    val tmp = File.createTempFile("feed", ".tmp", cacheDir)
                    val imported = try {
                        resp.body.byteStream().use { input -> tmp.outputStream().use { input.copyTo(it) } }
                        tmp.inputStream().use { stream ->
                            if (preset.isSafetyList) {
                                db.importProtectedStream(stream, hintGzip = false)
                            } else {
                                db.importDomainStream(stream, false, preset.category, preset.id, onProgress = onProgress)
                            }
                        }
                    } finally {
                        tmp.delete()
                    }
                    db.saveFeedSyncState(preset.id, imported, null)
                    Result.success(imported)
                }
            } catch (e: Exception) {
                db.saveFeedSyncState(preset.id, 0L, e.message ?: "Sync failed")
                Result.failure(e)
            }
        }

    suspend fun liveSearchDuckDuckGo(query: String): Result<List<String>> = withContext(Dispatchers.IO) {
        val cleaned = query.trim()
        if (cleaned.isEmpty()) return@withContext Result.success(emptyList())
        val encoded = URLEncoder.encode(cleaned, StandardCharsets.UTF_8.name())
        val req = Request.Builder()
            .url("https://html.duckduckgo.com/html/?q=$encoded&kp=-2")
            .header("User-Agent", "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Mobile Safari/537.36")
            .header("Accept", "text/html")
            .build()
        runCatching {
            executeSafeRedirects(req).use { resp ->
                if (resp.code != 200) throw IOException("DuckDuckGo HTTP ${resp.code} (rate-limited or blocked)")
                val html = resp.body.string()
                if ("anomaly-modal" in html || "challenge-form" in html) throw IOException("DuckDuckGo asked for a CAPTCHA. Try later.")
                val hosts = BlocklistParser.extractHostsFromDuckDuckGoHtml(html)
                db.upsertDiscoveredHosts(hosts, category = "discovered", source = "live-ddg")
            }
        }
    }

    suspend fun liveSearchSearxng(baseUrl: String, query: String, allowPrivateLan: Boolean = false): Result<List<String>> =
        withContext(Dispatchers.IO) {
            val base = baseUrl.trim().trimEnd('/')
            val cleaned = query.trim()
            if (base.isEmpty() || cleaned.isEmpty()) return@withContext Result.success(emptyList())
            val encoded = URLEncoder.encode(cleaned, StandardCharsets.UTF_8.name())
            val fullUrl = "$base/search?q=$encoded&format=json&safesearch=0"
            if (!fullUrl.startsWith("https://") || !BlocklistParser.isSafeExternalUrl(fullUrl, allowPrivateLan = allowPrivateLan)) {
                return@withContext Result.failure(SecurityException("Blocked unsafe SearXNG URL (HTTPS is required)."))
            }
            val req = Request.Builder().url(fullUrl).header("Accept", "application/json").build()
            runCatching {
                executeSafeRedirects(req, allowPrivateLan = allowPrivateLan).use { resp ->
                    if (!resp.isSuccessful) throw IOException("SearXNG HTTP ${resp.code}" + if (resp.code == 403) " (enable json in search.formats)" else "")
                    val hosts = BlocklistParser.extractHostsFromSearxngJson(resp.body.string())
                    db.upsertDiscoveredHosts(hosts, category = "discovered", source = "live-searxng")
                }
            }
        }
}
''')

    write_file("app/src/main/java/dev/stillbyte/filterscout/data/FilterExporter.kt", r'''
package dev.stillbyte.filterscout.data

import java.security.MessageDigest
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Base64
import java.util.Locale

data class CompiledFilterList(
    val content: String,
    val ruleCount: Int,
    val skippedProtected: Int,
    val skippedInvalid: Int,
    val abpChecksumMd5: String,
    val sha256Hex: String,
)

object FilterExporter {
    private val VERSION_FMT = DateTimeFormatter.ofPattern("yyyyMMddHHmm", Locale.US).withZone(ZoneOffset.UTC)
    private val MODIFIED_FMT = DateTimeFormatter.ofPattern("dd MMM yyyy HH:mm 'UTC'", Locale.US).withZone(ZoneOffset.UTC)

    fun compile(
        hosts: Collection<String>,
        mode: ExportMode,
        title: String,
        protectedDomains: Set<String> = emptySet(),
        now: Instant = Instant.now(),
    ): CompiledFilterList {
        val uniqueRules = sortedSetOf<String>()
        var skippedProtected = 0
        var skippedInvalid = 0
        // A rule for a parent would also block its protected subdomain.
        val protectedParents = HashSet<String>()
        for (p in protectedDomains) {
            var rest = p.substringAfter('.', "")
            while ('.' in rest) { protectedParents.add(rest); rest = rest.substringAfter('.') }
        }

        for (raw in hosts) {
            val cleaned = when (mode) {
                ExportMode.SITE_BLOCK -> BlocklistParser.normalizeHost(raw)
                ExportMode.AD_SERVERS -> BlocklistParser.normalizeExactSubdomain(raw)
            }
            if (cleaned == null) { skippedInvalid++; continue }
            if (isProtected(cleaned, protectedDomains) || cleaned in protectedParents) { skippedProtected++; continue }
            uniqueRules.add(if (mode == ExportMode.SITE_BLOCK) "||$cleaned^" else "||$cleaned^\$third-party")
        }

        val headerWithoutChecksum = buildString {
            appendLine("[Adblock Plus 2.0]")
            appendLine("! Title: $title")
            appendLine("! Version: ${VERSION_FMT.format(now)}")
            appendLine("! Last modified: ${MODIFIED_FMT.format(now)}")
            appendLine("! Expires: 1 days")
            appendLine("! Total rules: ${uniqueRules.size}")
            appendLine("! Checksum: %CHECKSUM%")
            appendLine("! Generated by: FilterScout Android (Apache-2.0)")
            appendLine()
        }
        val draft = headerWithoutChecksum + (if (uniqueRules.isEmpty()) "" else uniqueRules.joinToString("\n") + "\n")
        val checksum = computeAbpChecksum(draft.replace("%CHECKSUM%", ""))
        val finalContent = draft.replace("%CHECKSUM%", checksum)
        return CompiledFilterList(
            content = finalContent,
            ruleCount = uniqueRules.size,
            skippedProtected = skippedProtected,
            skippedInvalid = skippedInvalid,
            abpChecksumMd5 = checksum,
            sha256Hex = sha256Hex(finalContent.toByteArray(Charsets.UTF_8)),
        )
    }

    fun isProtected(host: String, protectedDomains: Set<String>): Boolean {
        val h = host.trim().lowercase().trimEnd('.')
        if (h in protectedDomains || h in BuiltInFeeds.EXACT_PROTECTED) return true
        var dot = h.indexOf('.')
        while (dot != -1) {
            if (h.substring(dot + 1) in protectedDomains) return true
            dot = h.indexOf('.', dot + 1)
        }
        return false
    }

    fun computeAbpChecksum(text: String): String {
        val lf = text.replace("\r\n", "\n").replace("\r", "\n")
        val filtered = lf.lineSequence()
            .filterNot { it.matches(Regex("^!\\s*Checksum\\s*:.*", RegexOption.IGNORE_CASE)) }
            .joinToString("\n")
        val collapsed = filtered.replace(Regex("\n+"), "\n")
        val digest = MessageDigest.getInstance("MD5").digest(collapsed.toByteArray(Charsets.UTF_8))
        return Base64.getEncoder().encodeToString(digest).trimEnd('=')
    }

    fun sha256Hex(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        return buildString(digest.size * 2) {
            for (b in digest) append(String.format(Locale.US, "%02x", b))
        }
    }
}
''')

    write_file("app/src/main/java/dev/stillbyte/filterscout/data/KeystoreSecretStore.kt", r'''
package dev.stillbyte.filterscout.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class KeystoreSecretStore(private val context: Context) {

    private fun getOrCreateKey(): SecretKey {
        val ks = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
        val existing = ks.getKey(KEY_ALIAS, null)
        if (existing is SecretKey) return existing
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE_PROVIDER)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    private fun fileFor(slot: String): File =
        File(context.filesDir, "ks_${slot.replace(Regex("[^a-zA-Z0-9_-]"), "_")}.bin")

    suspend fun saveSecret(slot: String, plaintext: String) = withContext(Dispatchers.IO) {
        val target = fileFor(slot)
        if (plaintext.isEmpty()) { target.delete(); return@withContext }
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        val iv = cipher.iv
        val encrypted = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
        val payload = ByteArray(1 + iv.size + encrypted.size)
        payload[0] = iv.size.toByte()
        System.arraycopy(iv, 0, payload, 1, iv.size)
        System.arraycopy(encrypted, 0, payload, 1 + iv.size, encrypted.size)
        val tmp = File(context.filesDir, "${target.name}.tmp")
        tmp.writeBytes(payload)
        if (!tmp.renameTo(target)) { target.writeBytes(payload); tmp.delete() }
    }

    suspend fun readSecret(slot: String): String? = withContext(Dispatchers.IO) {
        val target = fileFor(slot)
        if (!target.exists()) return@withContext null
        runCatching {
            val payload = target.readBytes()
            if (payload.size < 2) return@runCatching null
            val ivLen = payload[0].toInt() and 0xFF
            if (ivLen !in 12..16 || payload.size <= 1 + ivLen) return@runCatching null
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(128, payload.copyOfRange(1, 1 + ivLen)))
            String(cipher.doFinal(payload.copyOfRange(1 + ivLen, payload.size)), Charsets.UTF_8)
        }.getOrNull()
    }

    companion object {
        private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
        private const val KEY_ALIAS = "filterscout_pat_aes_gcm_v1"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val SLOT_GITHUB_PAT = "github_pat"
        const val SLOT_SEARXNG_URL = "searxng_url"
    }
}
''')

    write_file("app/src/main/java/dev/stillbyte/filterscout/data/GitHubSyncClient.kt", r'''
package dev.stillbyte.filterscout.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.io.IOException
import java.util.Base64
import java.util.concurrent.TimeUnit

class GitHubSyncClient(
    private val client: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .build(),
) {
    suspend fun pushFile(config: GitHubSyncConfig, token: String, content: String): Result<String> =
        withContext(Dispatchers.IO) {
            val owner = config.owner.trim()
            val repo = config.repo.trim()
            val path = config.path.trim().trimStart('/')
            val branch = config.branch.trim().ifEmpty { "main" }
            val pat = token.trim()

            if (owner.isEmpty() || repo.isEmpty() || path.isEmpty() || pat.isEmpty()) {
                return@withContext Result.failure(IllegalArgumentException("Owner, repo, path, and GitHub PAT are required."))
            }
            if (!owner.matches(Regex("[A-Za-z0-9_.-]{1,100}")) || !repo.matches(Regex("[A-Za-z0-9_.-]{1,100}"))) {
                return@withContext Result.failure(IllegalArgumentException("Invalid GitHub owner or repository name."))
            }
            val pathSegments = path.split('/')
            if (pathSegments.any { it.isBlank() || it == "." || it == ".." || it.contains('\\') }) {
                return@withContext Result.failure(SecurityException("Unsafe GitHub file path."))
            }
            if (pathSegments.any { !it.matches(Regex("[A-Za-z0-9_.@+ -]{1,180}")) }) {
                return@withContext Result.failure(IllegalArgumentException("GitHub file path contains unsupported characters."))
            }
            val encodedPath = pathSegments.joinToString("/") { java.net.URLEncoder.encode(it, Charsets.UTF_8.name()).replace("+", "%20") }
            val apiUrl = "https://api.github.com/repos/$owner/$repo/contents/$encodedPath"
            val encodedBranch = java.net.URLEncoder.encode(branch, Charsets.UTF_8.name())
            runCatching {
            val existingSha = fetchExistingSha(apiUrl, encodedBranch, pat)
            if (existingSha != null && !isOurFile(apiUrl, encodedBranch, pat)) {
                throw IOException("$path already exists and was not made by FilterScout. Choose another path.")
            }
            val payload = JSONObject().apply {
                put("message", config.commitMessage.ifBlank { "chore(filterscout): update $path" })
                put("content", Base64.getEncoder().encodeToString(content.toByteArray(Charsets.UTF_8)))
                put("branch", branch)
                if (existingSha != null) put("sha", existingSha)
            }
            val req = Request.Builder()
                .url(apiUrl)
                .header("Accept", "application/vnd.github+json")
                .header("Authorization", "Bearer $pat")
                .header("X-GitHub-Api-Version", "2022-11-28")
                .put(payload.toString().toRequestBody("application/json; charset=utf-8".toMediaType()))
                .build()

                client.newCall(req).execute().use { resp ->
                    val respText = resp.body.string()
                    if (!resp.isSuccessful) throw IOException("GitHub API HTTP ${resp.code}: ${respText.take(240)}")
                    val commitUrl = runCatching { JSONObject(respText).optJSONObject("commit")?.optString("html_url") }.getOrNull()
                    commitUrl?.takeIf { it.isNotBlank() } ?: "Committed $path to $owner/$repo@$branch"
                }
            }
        }

    private fun isOurFile(apiUrl: String, encodedBranch: String, pat: String): Boolean {
        val req = Request.Builder()
            .url("$apiUrl?ref=$encodedBranch")
            .header("Accept", "application/vnd.github.raw+json")
            .header("Authorization", "Bearer $pat")
            .header("X-GitHub-Api-Version", "2022-11-28")
            .get()
            .build()
        return client.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) throw IOException("Could not read the existing file: HTTP ${resp.code}")
            "! Generated by: FilterScout" in resp.peekBody(4096L).string()
        }
    }

    private fun fetchExistingSha(apiUrl: String, encodedBranch: String, pat: String): String? {
        val req = Request.Builder()
            .url("$apiUrl?ref=$encodedBranch")
            .header("Accept", "application/vnd.github+json")
            .header("Authorization", "Bearer $pat")
            .header("X-GitHub-Api-Version", "2022-11-28")
            .get()
            .build()
        return client.newCall(req).execute().use { resp ->
            if (resp.code == 404) return@use null
            if (!resp.isSuccessful) {
                throw IOException("GitHub lookup failed with HTTP ${resp.code}: ${resp.body.string().take(200)}")
            }
            JSONObject(resp.body.string()).optString("sha").takeIf { it.isNotBlank() }
        }
    }
}
''')

    # 6. GeckoView Private-Mode Ad-Probe Runner
    write_file("app/src/main/java/dev/stillbyte/filterscout/probe/ProbeEngine.kt", r'''
package dev.stillbyte.filterscout.probe

import android.content.Context
import dev.stillbyte.filterscout.data.BlocklistParser
import dev.stillbyte.filterscout.data.FilterDatabase
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import org.mozilla.geckoview.AllowOrDeny
import org.mozilla.geckoview.GeckoResult
import org.mozilla.geckoview.GeckoRuntime
import org.mozilla.geckoview.GeckoRuntimeSettings
import org.mozilla.geckoview.GeckoSession
import org.mozilla.geckoview.GeckoSessionSettings
import org.mozilla.geckoview.GeckoView
import org.mozilla.geckoview.WebExtension
import org.mozilla.geckoview.WebResponse
import kotlin.coroutines.resume

data class ProbeStatus(
    val isRunning: Boolean = false,
    val currentSite: String = "",
    val completedCount: Int = 0,
    val totalCount: Int = 0,
    val blockedDownloads: Int = 0,
    val blockedNavigations: Int = 0,
    val lastMessage: String = "Idle",
)

class ProbeEngine(
    private val context: Context,
    private val db: FilterDatabase,
    private val scope: CoroutineScope,
    private val onHitsUpdated: () -> Unit,
) {
    private val _status = MutableStateFlow(ProbeStatus())
    val status: StateFlow<ProbeStatus> = _status.asStateFlow()

    private var probedSite: String? = null
    private val firstParty = HashSet<String>()
    private val pendingWrites = mutableListOf<Job>()
    private var attachedView: GeckoView? = null
    private var currentSession: GeckoSession? = null
    private var extensionReady = false
    private var probeJob: Job? = null

    fun attachView(view: GeckoView) {
        attachedView = view
        currentSession?.let { view.setSession(it) }
    }

    fun detachView(view: GeckoView) {
        if (attachedView === view) {
            runCatching { view.releaseSession() }
            attachedView = null
        }
    }

    private fun ensureRuntime(): GeckoRuntime {
        sharedRuntime?.let { return it }
        val settings = GeckoRuntimeSettings.Builder().aboutConfigEnabled(false).build()
        return GeckoRuntime.create(context.applicationContext, settings).also { sharedRuntime = it }
    }

    private suspend fun ensureExtensionInstalled(rt: GeckoRuntime): Boolean {
        if (extensionReady) return true
        return suspendCancellableCoroutine { cont ->
            rt.webExtensionController
                .ensureBuiltIn("resource://android/assets/probe_ext/", EXTENSION_ID)
                .accept(
                    { ext ->
                        if (ext == null) { if (cont.isActive) cont.resume(false); return@accept }
                        ext.setMessageDelegate(messageDelegate, NATIVE_APP_ID)
                        rt.webExtensionController.setAllowedInPrivateBrowsing(ext, true).accept(
                            { extensionReady = true; if (cont.isActive) cont.resume(true) },
                            { extensionReady = false; if (cont.isActive) cont.resume(false) },
                        )
                    },
                    { if (cont.isActive) cont.resume(false) },
                )
        }
    }

    private val messageDelegate = object : WebExtension.MessageDelegate {
        override fun onConnect(port: WebExtension.Port) {
            port.setDelegate(object : WebExtension.PortDelegate {
                override fun onPortMessage(message: Any, p: WebExtension.Port) {
                    val obj = message as? JSONObject ?: return
                    val targetHost = obj.optString("targetHost")
                    val originHost = obj.optString("originHost")
                    val type = obj.optString("type", "other")
                    if (targetHost.isBlank() || originHost.isBlank()) return
                    if (obj.optBoolean("isMainFrame")) return
                    val site = probedSite ?: return
                    if (db.etld1Of(targetHost) in firstParty) return
                    pendingWrites.add(scope.launch(Dispatchers.IO) { db.recordProbeHit(targetHost, site, type) })
                }
                override fun onDisconnect(p: WebExtension.Port) = Unit
            })
        }
    }

    fun startProbe(hosts: List<String>, perSiteTimeoutMs: Long = 12_000L) {
        if (probeJob?.isActive == true) return
        val sanitized = hosts.mapNotNull { BlocklistParser.normalizeHost(it) }.distinct().take(50)
        if (sanitized.isEmpty()) {
            _status.value = ProbeStatus(lastMessage = "No valid domains selected to probe.")
            return
        }
        probeJob = scope.launch(Dispatchers.Main) {
            _status.value = ProbeStatus(isRunning = true, totalCount = sanitized.size, lastMessage = "Initializing private GeckoView engine...")
            val rt = ensureRuntime()
            if (!ensureExtensionInstalled(rt)) {
                _status.value = ProbeStatus(isRunning = false, lastMessage = "Failed to install built-in probe extension.")
                return@launch
            }
            var completed = 0
            for (host in sanitized) {
                _status.value = _status.value.copy(currentSite = host, completedCount = completed, lastMessage = "Probing https://$host (private mode)...")
                probedSite = host
                firstParty.clear()
                firstParty.add(db.etld1Of(host))
                probeSingleSite(rt, host, perSiteTimeoutMs)
                probedSite = null
                pendingWrites.toList().joinAll()
                pendingWrites.clear()
                completed++
                onHitsUpdated()
                delay(300L)
            }
            _status.value = _status.value.copy(isRunning = false, currentSite = "", completedCount = completed, lastMessage = "Completed $completed / ${sanitized.size} site(s).")
        }
    }

    fun stopProbe() {
        probeJob?.cancel(); probeJob = null
        closeCurrentSession()
        _status.value = _status.value.copy(isRunning = false, currentSite = "", lastMessage = "Stopped by user.")
    }

    private suspend fun probeSingleSite(rt: GeckoRuntime, host: String, timeoutMs: Long) {
        val session = GeckoSession(GeckoSessionSettings.Builder().usePrivateMode(true).build())
        currentSession = session

        session.contentDelegate = object : GeckoSession.ContentDelegate {
            override fun onExternalResponse(s: GeckoSession, response: WebResponse) {
                _status.value = _status.value.copy(blockedDownloads = _status.value.blockedDownloads + 1)
            }
        }

        session.navigationDelegate = object : GeckoSession.NavigationDelegate {
            override fun onLoadRequest(s: GeckoSession, request: GeckoSession.NavigationDelegate.LoadRequest): GeckoResult<AllowOrDeny> {
                val allowed = BlocklistParser.isSafeExternalUrl(request.uri, allowPrivateLan = false)
                if (allowed) {
                    runCatching { java.net.URI(request.uri).host }.getOrNull()?.let { firstParty.add(db.etld1Of(it.lowercase())) }
                }
                if (!allowed) _status.value = _status.value.copy(blockedNavigations = _status.value.blockedNavigations + 1)
                return GeckoResult.fromValue(if (allowed) AllowOrDeny.ALLOW else AllowOrDeny.DENY)
            }

            override fun onNewSession(s: GeckoSession, uri: String): GeckoResult<GeckoSession>? {
                _status.value = _status.value.copy(blockedNavigations = _status.value.blockedNavigations + 1)
                return null
            }
        }

        session.permissionDelegate = object : GeckoSession.PermissionDelegate {
            override fun onAndroidPermissionsRequest(
                s: GeckoSession,
                permissions: Array<out String>?,
                callback: GeckoSession.PermissionDelegate.Callback,
            ) = callback.reject()

            override fun onContentPermissionRequest(
                s: GeckoSession,
                perm: GeckoSession.PermissionDelegate.ContentPermission,
            ): GeckoResult<Int> = GeckoResult.fromValue(GeckoSession.PermissionDelegate.ContentPermission.VALUE_DENY)

            override fun onMediaPermissionRequest(
                s: GeckoSession,
                uri: String,
                video: Array<out GeckoSession.PermissionDelegate.MediaSource>?,
                audio: Array<out GeckoSession.PermissionDelegate.MediaSource>?,
                callback: GeckoSession.PermissionDelegate.MediaCallback,
            ) = callback.reject()
        }

        try {
            session.open(rt)
            attachedView?.setSession(session)
            withTimeoutOrNull(timeoutMs) {
                suspendCancellableCoroutine<Unit> { cont ->
                    session.progressDelegate = object : GeckoSession.ProgressDelegate {
                        override fun onPageStop(s: GeckoSession, success: Boolean) {
                            if (cont.isActive) cont.resume(Unit)
                        }
                    }
                    session.loadUri("https://$host/")
                }
                delay(2_000L)
            }
        } finally {
            closeCurrentSession()
        }
    }

    private fun closeCurrentSession() {
        val s = currentSession ?: return
        currentSession = null
        runCatching { attachedView?.releaseSession(); s.stop(); s.close() }
    }

    fun release() { stopProbe(); attachedView = null }

    companion object {
        private const val EXTENSION_ID = "probe@filterscout.local"
        private const val NATIVE_APP_ID = "filterscout_probe"
        // GeckoView allows one runtime per process.
        private var sharedRuntime: GeckoRuntime? = null
    }
}
''')

    # 7. ViewModel, Compose UI & MainActivity
    write_file("app/src/main/java/dev/stillbyte/filterscout/ui/FilterScoutViewModel.kt", r'''
package dev.stillbyte.filterscout.ui

import android.app.Application
import android.content.Context
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import dev.stillbyte.filterscout.data.*
import dev.stillbyte.filterscout.probe.ProbeEngine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

data class MainUiState(
    val searchQuery: String = "",
    val activeCategory: String? = null,
    val rows: List<DomainRow> = emptyList(),
    val page: Int = 0,
    val totalDomains: Long = 0L,
    val selectedDomainCount: Long = 0L,
    val isSearching: Boolean = false,
    val feedStates: Map<String, FeedSyncState> = emptyMap(),
    val enabledFeedIds: Set<String> = BuiltInFeeds.ALL.filter { it.defaultEnabled }.map { it.id }.toSet(),
    val syncingFeedId: String? = null,
    val syncProgressRows: Long = 0L,
    val probeHits: List<ProbeHitRow> = emptyList(),
    val exportMode: ExportMode = ExportMode.SITE_BLOCK,
    val compiledPreview: CompiledFilterList? = null,
    val ghConfig: GitHubSyncConfig = GitHubSyncConfig(),
    val hasStoredPat: Boolean = false,
    val searxngUrl: String = "",
    val allowLanSearxng: Boolean = false,
    val statusBanner: String = "Sync default feeds in Feeds tab to start searching offline.",
)

class FilterScoutViewModel(application: Application) : AndroidViewModel(application) {
    val db = FilterDatabase(application)
    private val syncRepo = FeedSyncRepository(db, application.cacheDir)
    private val secretStore = KeystoreSecretStore(application)
    private val gitHubClient = GitHubSyncClient()
    private val prefs = application.getSharedPreferences("filterscout_settings", Context.MODE_PRIVATE)

    private val _ui = MutableStateFlow(restoredState())
    val ui: StateFlow<MainUiState> = _ui.asStateFlow()
    private var searchJob: Job? = null
    private var pageJob: Job? = null
    private var liveHosts: List<String>? = null
    val probeEngine = ProbeEngine(application, db, viewModelScope) { refreshProbeHits() }

    init {
        viewModelScope.launch {
            val savedSearx = secretStore.readSecret(KeystoreSecretStore.SLOT_SEARXNG_URL).orEmpty()
            val hasPat = !secretStore.readSecret(KeystoreSecretStore.SLOT_GITHUB_PAT).isNullOrBlank()
            _ui.update { it.copy(searxngUrl = savedSearx, hasStoredPat = hasPat) }
            refreshAll()
        }
    }

    private fun restoredState(): MainUiState {
        val base = MainUiState()
        val d = base.ghConfig
        return base.copy(
            enabledFeedIds = prefs.getStringSet("feeds", null)?.toSet() ?: base.enabledFeedIds,
            allowLanSearxng = prefs.getBoolean("lan", false),
            ghConfig = d.copy(
                owner = prefs.getString("owner", null) ?: d.owner,
                repo = prefs.getString("repo", null) ?: d.repo,
                branch = prefs.getString("branch", null) ?: d.branch,
                path = prefs.getString("path", null) ?: d.path,
            ),
        )
    }

    fun refreshAll() {
        viewModelScope.launch(Dispatchers.IO) {
            val states = db.getFeedSyncStates()
            val hits = db.getProbeHits()
            _ui.update { it.copy(feedStates = states, probeHits = hits) }
            loadPage(_ui.value.page)
        }
    }

    fun onQueryChange(newQuery: String) {
        liveHosts = null
        _ui.update { it.copy(searchQuery = newQuery, page = 0) }
        searchJob?.cancel()
        searchJob = viewModelScope.launch { delay(250L); loadPage(0) }
    }

    fun onCategoryChange(cat: String?) {
        liveHosts = null
        _ui.update { it.copy(activeCategory = cat, page = 0) }
        loadPage(0)
    }

    fun loadPage(page: Int) {
        val safePage = page.coerceAtLeast(0)
        pageJob?.cancel()
        pageJob = viewModelScope.launch {
            val snapshot = _ui.value
            val only = liveHosts
            val (rows, total, selected) = withContext(Dispatchers.IO) {
                Triple(
                    db.queryDomains(snapshot.searchQuery, snapshot.activeCategory, PAGE_SIZE, safePage * PAGE_SIZE, only),
                    db.countDomains(),
                    db.countSelectedDomains(),
                )
            }
            _ui.update { it.copy(rows = rows, page = safePage, totalDomains = total, selectedDomainCount = selected) }
        }
    }

    fun toggleDomain(row: DomainRow) = viewModelScope.launch(Dispatchers.IO) {
        db.setDomainSelected(row.host, row.category, !row.isSelected); loadPage(_ui.value.page)
    }

    fun selectCurrentPage(selected: Boolean) = viewModelScope.launch(Dispatchers.IO) {
        db.selectBatch(_ui.value.rows, selected); loadPage(_ui.value.page)
    }

    fun clearSelections() = viewModelScope.launch(Dispatchers.IO) {
        db.clearAllSelections(); loadPage(_ui.value.page)
        _ui.update { it.copy(statusBanner = "Cleared all domain selections.") }
    }

    fun toggleFeedEnabled(feedId: String) {
        val cur = _ui.value.enabledFeedIds.toMutableSet()
        if (!cur.add(feedId)) cur.remove(feedId)
        prefs.edit().putStringSet("feeds", cur.toSet()).apply()
        _ui.update { it.copy(enabledFeedIds = cur) }
    }

    fun syncSelectedFeeds() {
        val enabled = BuiltInFeeds.ALL.filter { it.id in _ui.value.enabledFeedIds }
        if (enabled.isEmpty() || _ui.value.syncingFeedId != null) return
        _ui.update { it.copy(syncingFeedId = enabled.first().id) }
        viewModelScope.launch {
            var total = 0L
            val failures = mutableListOf<String>()
            for (preset in enabled) {
                _ui.update { it.copy(syncingFeedId = preset.id, syncProgressRows = 0L, statusBanner = "Syncing ${preset.label}...") }
                syncRepo.syncFeed(preset) { p -> _ui.update { it.copy(syncProgressRows = p) } }
                    .onSuccess { total += it }
                    .onFailure { e -> failures.add("${preset.label}: ${e.message}") }
            }
            val banner = if (failures.isEmpty()) "Sync finished ($total rows)."
            else "${failures.size} feed(s) failed. ${failures.first()}"
            _ui.update { it.copy(syncingFeedId = null, syncProgressRows = 0L, statusBanner = banner) }
            refreshAll()
        }
    }

    fun clearCategoryData(category: String) {
        viewModelScope.launch(Dispatchers.IO) {
            db.clearCategory(category); refreshAll()
            _ui.update { it.copy(statusBanner = "Cleared category '$category'.") }
        }
    }

    fun runLiveWebSearch(useSearxng: Boolean) {
        val q = _ui.value.searchQuery.trim()
        if (q.isEmpty() || _ui.value.isSearching) return
        _ui.update { it.copy(isSearching = true, statusBanner = "Running live search for '$q'...") }
        viewModelScope.launch {
            val state = _ui.value
            val res = if (useSearxng && state.searxngUrl.isNotBlank()) {
                syncRepo.liveSearchSearxng(state.searxngUrl, q, allowPrivateLan = state.allowLanSearxng)
            } else {
                syncRepo.liveSearchDuckDuckGo(q)
            }
            res.onSuccess { hosts ->
                searchJob?.cancel()
                liveHosts = hosts
                _ui.update { it.copy(isSearching = false, activeCategory = "discovered", page = 0, statusBanner = "Live search found ${hosts.size} host(s).") }
                loadPage(0)
            }.onFailure { e ->
                _ui.update { it.copy(isSearching = false, statusBanner = "Live search failed: ${e.message}") }
            }
        }
    }

    fun saveSearxngSettings(url: String, allowLan: Boolean) {
        prefs.edit().putBoolean("lan", allowLan).apply()
        _ui.update { it.copy(searxngUrl = url.trim(), allowLanSearxng = allowLan, statusBanner = "SearXNG setting saved (HTTPS only).") }
        viewModelScope.launch { secretStore.saveSecret(KeystoreSecretStore.SLOT_SEARXNG_URL, url.trim()) }
    }

    fun startProbeSelected(maxSites: Int = 25) = viewModelScope.launch(Dispatchers.IO) {
        val hosts = db.getSelectedDomains(limit = maxSites)
        withContext(Dispatchers.Main) { probeEngine.startProbe(hosts) }
    }

    fun stopProbe() = probeEngine.stopProbe()
    fun toggleProbeHit(row: ProbeHitRow) = viewModelScope.launch(Dispatchers.IO) { db.setProbeHitSelected(row.targetHost, !row.isSelected); refreshProbeHits() }
    fun clearProbeHits() = viewModelScope.launch(Dispatchers.IO) { db.clearProbeHits(); refreshProbeHits() }
    private fun refreshProbeHits() {
        viewModelScope.launch(Dispatchers.IO) {
            val hits = db.getProbeHits()
            _ui.update { it.copy(probeHits = hits) }
        }
    }

    fun setExportMode(mode: ExportMode) {
        _ui.update { it.copy(exportMode = mode, compiledPreview = null) }
        updateGhConfig(_ui.value.ghConfig.copy(path = mode.defaultRepoPath))
        rebuildExportPreview()
    }

    fun rebuildExportPreview() {
        viewModelScope.launch(Dispatchers.IO) {
            val mode = _ui.value.exportMode
            val hosts = if (mode == ExportMode.SITE_BLOCK) db.getSelectedDomains(limit = EXPORT_LIMIT) else db.getSelectedProbeHosts()
            val title = if (mode == ExportMode.SITE_BLOCK) "FilterScout Site Block Module" else "FilterScout Discovered Ad/Tracker Servers"
            val compiled = FilterExporter.compile(hosts, mode, title, db.getProtectedSetSnapshot())
            _ui.update {
                if (it.exportMode != mode) it else it.copy(
                    compiledPreview = compiled,
                    statusBanner = if (hosts.size >= EXPORT_LIMIT) "Export is cut off at $EXPORT_LIMIT domains." else it.statusBanner,
                )
            }
        }
    }

    fun updateGhConfig(config: GitHubSyncConfig) {
        prefs.edit().putString("owner", config.owner).putString("repo", config.repo)
            .putString("branch", config.branch).putString("path", config.path).apply()
        _ui.update { it.copy(ghConfig = config) }
    }

    fun saveGitHubPat(pat: String) {
        viewModelScope.launch {
            val ok = runCatching { secretStore.saveSecret(KeystoreSecretStore.SLOT_GITHUB_PAT, pat.trim()) }.isSuccess
            _ui.update {
                it.copy(
                    hasStoredPat = if (ok) pat.trim().isNotEmpty() else it.hasStoredPat,
                    statusBanner = when {
                        !ok -> "Could not store the PAT."
                        pat.trim().isNotEmpty() -> "PAT encrypted in AndroidKeyStore."
                        else -> "PAT removed."
                    },
                )
            }
        }
    }

    fun pushExportToGitHub() {
        val compiled = _ui.value.compiledPreview
        if (compiled == null || compiled.ruleCount == 0) {
            _ui.update { it.copy(statusBanner = "Generate a non-empty export preview first.") }; return
        }
        viewModelScope.launch {
            val pat = secretStore.readSecret(KeystoreSecretStore.SLOT_GITHUB_PAT)
            if (pat.isNullOrBlank()) { _ui.update { it.copy(statusBanner = "Save a fine-grained GitHub PAT first.") }; return@launch }
            val config = _ui.value.ghConfig
            _ui.update { it.copy(statusBanner = "Committing ${config.path} to GitHub...") }
            gitHubClient.pushFile(config, pat, compiled.content)
                .onSuccess { msg -> _ui.update { it.copy(statusBanner = "GitHub push OK: $msg") } }
                .onFailure { e -> _ui.update { it.copy(statusBanner = "GitHub push failed: ${e.message}") } }
        }
    }

    override fun onCleared() { super.onCleared(); probeEngine.release(); db.close() }

    companion object {
        const val PAGE_SIZE = 100
        const val EXPORT_LIMIT = 200_000
    }
}
''')

    write_file("app/src/main/java/dev/stillbyte/filterscout/ui/FilterScoutApp.kt", r'''
package dev.stillbyte.filterscout.ui

import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import dev.stillbyte.filterscout.data.BuiltInFeeds
import dev.stillbyte.filterscout.data.ExportMode
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.mozilla.geckoview.GeckoView
import java.text.DateFormat
import java.util.Date

@Composable
fun FilterScoutApp(vm: FilterScoutViewModel) {
    val state by vm.ui.collectAsState()
    val probeStatus by vm.probeEngine.status.collectAsState()
    var activeTab by remember { mutableIntStateOf(0) }
    val tabs = listOf("Discover", "Feeds", "Probe", "Export", "Rules")

    Scaffold(
        bottomBar = {
            NavigationBar {
                tabs.forEachIndexed { idx, label ->
                    NavigationBarItem(
                        selected = activeTab == idx,
                        onClick = { activeTab = idx; if (idx == 3 || idx == 4) vm.rebuildExportPreview() },
                        icon = { Text(label.take(1), fontWeight = FontWeight.Bold) },
                        label = { Text(label) },
                    )
                }
            }
        },
    ) { padding ->
        Column(modifier = Modifier.fillMaxSize().padding(padding)) {
            Surface(tonalElevation = 2.dp, modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Text("FilterScout", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                        Text("${state.totalDomains} idx · ${state.selectedDomainCount} sel", style = MaterialTheme.typography.labelMedium)
                    }
                    Text(state.statusBanner, style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
            }
            when (activeTab) {
                0 -> DiscoverTab(vm, state)
                1 -> FeedsTab(vm, state)
                2 -> ProbeTab(vm, state, probeStatus.isRunning, probeStatus.lastMessage, probeStatus.currentSite, probeStatus.completedCount, probeStatus.totalCount, probeStatus.blockedDownloads, probeStatus.blockedNavigations)
                3 -> ExportTab(vm, state)
                4 -> RulesTab(vm, state)
            }
        }
    }
}

@Composable
private fun DiscoverTab(vm: FilterScoutViewModel, state: MainUiState) {
    val categories = listOf(null to "All", "adult" to "Adult", "gambling" to "Gambling", "piracy" to "Piracy", "discovered" to "Web")
    Column(modifier = Modifier.fillMaxSize().padding(horizontal = 12.dp)) {
        Spacer(Modifier.height(8.dp))
        OutlinedTextField(value = state.searchQuery, onValueChange = vm::onQueryChange, label = { Text("Search keyword (e.g. porn, betting, movie)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        Spacer(Modifier.height(6.dp))
        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(categories) { (cat, label) ->
                FilterChip(selected = state.activeCategory == cat, onClick = { vm.onCategoryChange(cat) }, label = { Text(label) })
            }
        }
        Spacer(Modifier.height(6.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
            Button(onClick = { vm.runLiveWebSearch(useSearxng = state.searxngUrl.isNotBlank()) }, enabled = !state.isSearching && state.searchQuery.isNotBlank(), modifier = Modifier.weight(1f)) {
                Text(if (state.isSearching) "Searching..." else "Live Web Search")
            }
            OutlinedButton(onClick = { vm.selectCurrentPage(true) }) { Text("Select Pg") }
            OutlinedButton(onClick = { vm.clearSelections() }) { Text("Clear") }
        }
        if (state.isSearching) LinearProgressIndicator(modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp))
        Spacer(Modifier.height(4.dp))
        LazyColumn(modifier = Modifier.weight(1f)) {
            items(state.rows, key = { "${it.category}|${it.host}" }) { row ->
                Row(modifier = Modifier.fillMaxWidth().clickable { if (!row.isProtected) vm.toggleDomain(row) }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(checked = row.isSelected, enabled = !row.isProtected, onCheckedChange = { vm.toggleDomain(row) })
                    Column(modifier = Modifier.weight(1f)) {
                        Text(row.host, style = MaterialTheme.typography.bodyMedium, fontFamily = FontFamily.Monospace)
                        Text(
                            "${row.category} · ${row.source}" + if (row.isProtected) " · PROTECTED" else "",
                            style = MaterialTheme.typography.labelSmall,
                            color = if (row.isProtected) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                HorizontalDivider()
            }
        }
        Row(modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            OutlinedButton(onClick = { vm.loadPage(state.page - 1) }, enabled = state.page > 0) { Text("Prev") }
            Text("Page ${state.page + 1}", style = MaterialTheme.typography.labelMedium)
            OutlinedButton(onClick = { vm.loadPage(state.page + 1) }, enabled = state.rows.size >= FilterScoutViewModel.PAGE_SIZE) { Text("Next") }
        }
    }
}

@Composable
private fun FeedsTab(vm: FilterScoutViewModel, state: MainUiState) {
    var searxDraft by remember(state.searxngUrl) { mutableStateOf(state.searxngUrl) }
    var allowLan by remember(state.allowLanSearxng) { mutableStateOf(state.allowLanSearxng) }
    Column(modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Button(onClick = vm::syncSelectedFeeds, enabled = state.syncingFeedId == null, modifier = Modifier.fillMaxWidth()) {
            Text(if (state.syncingFeedId == null) "Sync Selected Feeds (${state.enabledFeedIds.size})" else "Syncing ${state.syncingFeedId}: ${state.syncProgressRows} rows...")
        }
        if (state.syncingFeedId != null) LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
        BuiltInFeeds.ALL.forEach { preset ->
            val syncInfo = state.feedStates[preset.id]
            Card(modifier = Modifier.fillMaxWidth()) {
                Row(modifier = Modifier.padding(12.dp).fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(checked = preset.id in state.enabledFeedIds, onCheckedChange = { vm.toggleFeedEnabled(preset.id) })
                    Column(modifier = Modifier.weight(1f)) {
                        Text(preset.label, fontWeight = FontWeight.SemiBold)
                        Text(preset.description, style = MaterialTheme.typography.bodySmall)
                        if (syncInfo != null) {
                            val ts = DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT).format(Date(syncInfo.lastSyncedEpochMs))
                            Text(syncInfo.lastError ?: "${syncInfo.rowCount} rows · $ts", style = MaterialTheme.typography.labelSmall, color = if (syncInfo.lastError != null) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary)
                        }
                    }
                }
            }
        }
        Spacer(Modifier.height(6.dp))
        Text("Optional Self-Hosted SearXNG Endpoint", fontWeight = FontWeight.SemiBold)
        OutlinedTextField(value = searxDraft, onValueChange = { searxDraft = it }, label = { Text("https://searx.example.com (JSON enabled)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween, modifier = Modifier.fillMaxWidth()) {
            Text("Allow private LAN host (HTTPS only)", style = MaterialTheme.typography.bodySmall)
            Switch(checked = allowLan, onCheckedChange = { allowLan = it })
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(onClick = { vm.saveSearxngSettings(searxDraft, allowLan) }) { Text("Save SearXNG") }
            OutlinedButton(onClick = { vm.clearCategoryData("discovered") }) { Text("Clear Web Hits") }
        }
    }
}

@Composable
private fun ProbeTab(
    vm: FilterScoutViewModel, state: MainUiState, isRunning: Boolean, lastMessage: String,
    currentSite: String, completed: Int, total: Int, blockedDownloads: Int, blockedNavigations: Int,
) {
    Column(modifier = Modifier.fillMaxSize().padding(12.dp)) {
        Card(modifier = Modifier.fillMaxWidth()) {
            Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("Private GeckoView Ad-Server Probe", fontWeight = FontWeight.SemiBold)
                Text("Probes up to 25 selected sites 1-by-1 in private mode. Pop-ups and unsafe local-network navigations are blocked; ordinary page resources remain enabled.", style = MaterialTheme.typography.bodySmall)
                Text(lastMessage, style = MaterialTheme.typography.labelMedium)
                if (isRunning && total > 0) {
                    LinearProgressIndicator(progress = { completed.toFloat() / total.toFloat() }, modifier = Modifier.fillMaxWidth())
                    Text("Active: $currentSite ($completed/$total)", style = MaterialTheme.typography.labelSmall)
                }
                Text("Blocked downloads: $blockedDownloads · Blocked unsafe/popup navs: $blockedNavigations · Captured hosts: ${state.probeHits.size}", style = MaterialTheme.typography.labelSmall)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(onClick = { vm.startProbeSelected(25) }, enabled = !isRunning && state.selectedDomainCount > 0L) { Text("Probe Selected") }
                    OutlinedButton(onClick = vm::stopProbe, enabled = isRunning) { Text("Stop") }
                    OutlinedButton(onClick = vm::clearProbeHits, enabled = !isRunning && state.probeHits.isNotEmpty()) { Text("Clear Hits") }
                }
            }
        }
        Box(modifier = Modifier.size(1.dp)) {
            AndroidView(
                factory = { ctx -> GeckoView(ctx).also { vm.probeEngine.attachView(it) } },
                onRelease = { vm.probeEngine.detachView(it) },
            )
        }
        Spacer(Modifier.height(8.dp))
        Text("Discovered Third-Party Subdomains (Mode B)", fontWeight = FontWeight.SemiBold)
        LazyColumn(modifier = Modifier.weight(1f)) {
            items(state.probeHits, key = { it.targetHost }) { hit ->
                Row(modifier = Modifier.fillMaxWidth().clickable { if (!hit.isProtected) vm.toggleProbeHit(hit) }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(checked = hit.isSelected, enabled = !hit.isProtected, onCheckedChange = { vm.toggleProbeHit(hit) })
                    Column(modifier = Modifier.weight(1f)) {
                        Text(hit.targetHost, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodyMedium)
                        Text("seen ${hit.seenOnCount}x · [${hit.reqTypes}] · e.g. ${hit.sampleSite}" + if (hit.isProtected) " · PROTECTED" else "", style = MaterialTheme.typography.labelSmall, color = if (hit.isProtected) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
                HorizontalDivider()
            }
        }
    }
}

@Composable
private fun RulesTab(vm: FilterScoutViewModel, state: MainUiState) {
    val context = LocalContext.current
    val clipboard = androidx.compose.ui.platform.LocalClipboardManager.current
    val rules = remember(state.compiledPreview?.content) {
        state.compiledPreview?.content.orEmpty()
            .lineSequence()
            .map { it.trim() }
            .filter { line ->
                line.isNotEmpty() &&
                    line.startsWith("||") &&
                    !line.startsWith("@@") &&
                    !line.startsWith("!") &&
                    !line.startsWith("#") &&
                    !line.startsWith("[")
            }
            .distinct()
            .toList()
    }
    Column(modifier = Modifier.fillMaxSize().padding(12.dp)) {
        Text("Rules · actual blocking rules only", fontWeight = FontWeight.SemiBold)
        Text(
            "${rules.size} blocking rules · headers, metadata and comments are excluded. Change the export mode in Export, then return here to view its rules.",
            style = MaterialTheme.typography.bodySmall,
        )
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(
                onClick = {
                    val all = rules.joinToString("\n")
                    if (all.length > 200_000) {
                        Toast.makeText(context, "Too large to copy. Use Save .txt in Export.", Toast.LENGTH_LONG).show()
                    } else {
                        clipboard.setText(androidx.compose.ui.text.AnnotatedString(all))
                    }
                },
                enabled = rules.isNotEmpty(),
                modifier = Modifier.weight(1f),
            ) { Text("Copy All Rules") }
            OutlinedButton(onClick = vm::rebuildExportPreview) { Text("Refresh") }
        }
        if (rules.isEmpty()) {
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text("No blocking rules yet. Select domains or Probe hits, then refresh Export.")
            }
        } else {
            LazyColumn(modifier = Modifier.weight(1f)) {
                items(rules, key = { it }) { rule ->
                    Row(
                        modifier = Modifier.fillMaxWidth().clickable {
                            clipboard.setText(androidx.compose.ui.text.AnnotatedString(rule))
                        }.padding(vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(rule, modifier = Modifier.weight(1f), fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
                        TextButton(onClick = {
                            clipboard.setText(androidx.compose.ui.text.AnnotatedString(rule))
                        }) { Text("Copy") }
                    }
                    HorizontalDivider()
                }
            }
        }
    }
}

@Composable
private fun ExportTab(vm: FilterScoutViewModel, state: MainUiState) {
    val context = LocalContext.current
    var patInput by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    val saveLauncher = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { uri ->
        val compiled = state.compiledPreview ?: return@rememberLauncherForActivityResult
        if (uri != null) {
            scope.launch {
                val result = withContext(Dispatchers.IO) {
                    runCatching {
                        val out = context.contentResolver.openOutputStream(uri, "wt") ?: error("Cannot open file")
                        out.use { it.write(compiled.content.toByteArray(Charsets.UTF_8)) }
                    }
                }
                result
                    .onSuccess { Toast.makeText(context, "Saved ${compiled.ruleCount} rules.", Toast.LENGTH_SHORT).show() }
                    .onFailure { e -> Toast.makeText(context, "Save failed: ${e.message}", Toast.LENGTH_LONG).show() }
            }
        }
    }
    Column(modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            ExportMode.entries.forEach { mode ->
                FilterChip(selected = state.exportMode == mode, onClick = { vm.setExportMode(mode) }, label = { Text(if (mode == ExportMode.SITE_BLOCK) "Mode A: Sites" else "Mode B: Ad Servers") })
            }
        }
        state.compiledPreview?.let { preview ->
            Card(modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text("${preview.ruleCount} rules · skipped ${preview.skippedProtected} protected, ${preview.skippedInvalid} invalid", style = MaterialTheme.typography.labelMedium)
                    Text("MD5 Checksum: ${preview.abpChecksumMd5}", style = MaterialTheme.typography.labelSmall, fontFamily = FontFamily.Monospace)
                    Text("SHA-256: ${preview.sha256Hex.take(24)}...", style = MaterialTheme.typography.labelSmall, fontFamily = FontFamily.Monospace)
                    Spacer(Modifier.height(4.dp))
                    Text(preview.content.lines().take(20).joinToString("\n"), style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace)
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
            Button(onClick = { saveLauncher.launch(state.ghConfig.path.substringAfterLast('/').ifBlank { "custom-rules.txt" }) }, enabled = (state.compiledPreview?.ruleCount ?: 0) > 0, modifier = Modifier.weight(1f)) { Text("Save .txt (SAF)") }
            OutlinedButton(onClick = vm::rebuildExportPreview) { Text("Refresh") }
        }
        HorizontalDivider(modifier = Modifier.padding(vertical = 4.dp))
        Text("GitHub Contents API Sync (Zero-Cost CI)", fontWeight = FontWeight.SemiBold)
        OutlinedTextField(value = state.ghConfig.owner, onValueChange = { vm.updateGhConfig(state.ghConfig.copy(owner = it)) }, label = { Text("GitHub Owner") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(value = state.ghConfig.repo, onValueChange = { vm.updateGhConfig(state.ghConfig.copy(repo = it)) }, label = { Text("Repository") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(value = state.ghConfig.branch, onValueChange = { vm.updateGhConfig(state.ghConfig.copy(branch = it)) }, label = { Text("Branch") }, singleLine = true, modifier = Modifier.weight(0.4f))
            OutlinedTextField(value = state.ghConfig.path, onValueChange = { vm.updateGhConfig(state.ghConfig.copy(path = it)) }, label = { Text("Target file path") }, singleLine = true, modifier = Modifier.weight(0.6f))
        }
        OutlinedTextField(
            value = patInput, onValueChange = { patInput = it },
            label = { Text(if (state.hasStoredPat) "Update GitHub PAT (stored in Keystore)" else "Fine-grained GitHub PAT (Contents: RW)") },
            visualTransformation = PasswordVisualTransformation(), singleLine = true, modifier = Modifier.fillMaxWidth(),
        )
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
            OutlinedButton(onClick = { vm.saveGitHubPat(patInput); patInput = "" }, enabled = patInput.isNotBlank()) { Text("Store PAT") }
            OutlinedButton(onClick = { vm.saveGitHubPat("") }, enabled = state.hasStoredPat) { Text("Delete PAT") }
            Button(onClick = vm::pushExportToGitHub, enabled = state.hasStoredPat && (state.compiledPreview?.ruleCount ?: 0) > 0, modifier = Modifier.weight(1f)) { Text("Commit to GitHub") }
        }
    }
}
''')

    write_file("app/src/main/java/dev/stillbyte/filterscout/MainActivity.kt", r'''
package dev.stillbyte.filterscout

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.lifecycle.viewmodel.compose.viewModel
import dev.stillbyte.filterscout.ui.FilterScoutApp
import dev.stillbyte.filterscout.ui.FilterScoutViewModel

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            val colors = if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme()
            MaterialTheme(colorScheme = colors) {
                val vm: FilterScoutViewModel = viewModel()
                FilterScoutApp(vm)
            }
        }
    }
}
''')

    # 8. JVM Unit Tests
    write_file("app/src/test/java/dev/stillbyte/filterscout/BlocklistParserTest.kt", r'''
package dev.stillbyte.filterscout

import dev.stillbyte.filterscout.data.BlocklistParser
import org.junit.Assert.*
import org.junit.Test

class BlocklistParserTest {
    @Test
    fun parsesAbpHostsAndPlainFormats() {
        assertEquals("example-adult.com", BlocklistParser.parseHostLine("||www.Example-Adult.COM^\$third-party"))
        assertEquals("betting-site.in", BlocklistParser.parseHostLine("0.0.0.0 betting-site.in # comment"))
        assertEquals("mirror12.net", BlocklistParser.parseHostLine("127.0.0.1 mirror12.net"))
        assertEquals("plaindomain.org", BlocklistParser.parseHostLine("plaindomain.org"))
        assertNull(BlocklistParser.parseHostLine("! Comment line"))
        assertNull(BlocklistParser.parseHostLine("@@||allow.example^"))
        assertNull(BlocklistParser.parseHostLine("||com^"))
        assertNull(BlocklistParser.parseHostLine("0.0.0.0 localhost"))
        assertNull(BlocklistParser.parseHostLine("example.com##.ad-slot"))
    }

    @Test
    fun ssrfGuardBlocksLocalAndPrivateHosts() {
        assertTrue(BlocklistParser.isPrivateOrLoopbackHost("localhost"))
        assertTrue(BlocklistParser.isPrivateOrLoopbackHost("127.0.0.1"))
        assertTrue(BlocklistParser.isPrivateOrLoopbackHost("10.0.2.2"))
        assertTrue(BlocklistParser.isPrivateOrLoopbackHost("192.168.1.1"))
        assertTrue(BlocklistParser.isPrivateOrLoopbackHost("172.16.0.1"))
        assertTrue(BlocklistParser.isPrivateOrLoopbackHost("169.254.169.254"))
        assertTrue(BlocklistParser.isPrivateOrLoopbackHost("[::1]"))
        assertFalse(BlocklistParser.isPrivateOrLoopbackHost("nsfw-small.oisd.nl"))
        assertFalse(BlocklistParser.isSafeExternalUrl("intent://evil/#Intent;end"))
        assertFalse(BlocklistParser.isSafeExternalUrl("http://127.0.0.1:8080/search?format=json"))
        assertTrue(BlocklistParser.isSafeExternalUrl("http://192.168.1.50:8080/search?format=json", allowPrivateLan = true))
    }

    @Test
    fun extractsHostsFromDdgHtmlAndSearxngJson() {
        val html = """
            <a href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fwww.sample-site.org%2Fvideo&amp;rut=abc">Result</a>
            <a href="https://html.duckduckgo.com/html/">Self</a>
            <a href="https://another.co.in/page">Direct</a>
        """
        assertEquals(listOf("sample-site.org", "another.co.in"), BlocklistParser.extractHostsFromDuckDuckGoHtml(html))
        val json = """{"results":[{"url":"https://www.first.example/a"},{"url":"https:\/\/second.example\/b"}]}"""
        assertEquals(listOf("first.example", "second.example"), BlocklistParser.extractHostsFromSearxngJson(json))
    }

    @Test
    fun acceptsNamesStartingWithFcOrFd() {
        assertEquals("fc2.com", BlocklistParser.parseHostLine("||fc2.com^"))
        assertFalse(BlocklistParser.isPrivateOrLoopbackHost("fdroid.org"))
        assertTrue(BlocklistParser.isPrivateOrLoopbackHost("fd00::1"))
        assertTrue(BlocklistParser.isPrivateOrLoopbackHost("::ffff:127.0.0.1"))
        assertTrue(BlocklistParser.isPrivateOrLoopbackHost("2130706433"))
    }

    @Test
    fun neverWidensARule() {
        assertNull(BlocklistParser.parseHostLine("||google.com^\$domain=foo.com"))
        assertNull(BlocklistParser.parseHostLine("||example.com^\$badfilter"))
        assertNull(BlocklistParser.parseHostLine("||github.io^"))
        assertEquals("www.blogspot.com", BlocklistParser.parseHostLine("||www.blogspot.com^"))
    }

    @Test
    fun fallbackEtld1HandlesMultiPartSuffixes() {
        assertEquals("sbi.co.in", BlocklistParser.fallbackEtld1("retail.onlinesbi.sbi.co.in"))
        assertEquals("uidai.gov.in", BlocklistParser.fallbackEtld1("myaadhaar.uidai.gov.in"))
        assertEquals("bbc.co.uk", BlocklistParser.fallbackEtld1("www.news.bbc.co.uk"))
        assertEquals("google.com", BlocklistParser.fallbackEtld1("adservice.google.com"))
    }
}
''')

    write_file("app/src/test/java/dev/stillbyte/filterscout/FilterExporterTest.kt", r'''
package dev.stillbyte.filterscout

import dev.stillbyte.filterscout.data.ExportMode
import dev.stillbyte.filterscout.data.FilterExporter
import org.junit.Assert.*
import org.junit.Test
import java.time.Instant

class FilterExporterTest {
    @Test
    fun modeAExportsSortedSiteRulesAndSkipsProtected() {
        val result = FilterExporter.compile(
            hosts = listOf("zeta.example", "alpha.example", "Alpha.Example", "api.razorpay.com", "com"),
            mode = ExportMode.SITE_BLOCK,
            title = "Test Site Block",
            protectedDomains = setOf("razorpay.com"),
            now = Instant.parse("2026-12-19T00:00:00Z"),
        )
        assertEquals(2, result.ruleCount)
        assertEquals(1, result.skippedProtected)
        assertEquals(1, result.skippedInvalid)
        assertTrue(result.content.contains("||alpha.example^\n||zeta.example^"))
        assertFalse(result.content.contains("razorpay.com"))
        assertEquals(result.abpChecksumMd5, FilterExporter.computeAbpChecksum(result.content))
    }

    @Test
    fun neverBlocksPlatformsOrParentsOfProtectedHosts() {
        val result = FilterExporter.compile(
            hosts = listOf("google.com", "example.org"),
            mode = ExportMode.SITE_BLOCK,
            title = "Test",
            protectedDomains = setOf("health.example.org"),
        )
        assertEquals(0, result.ruleCount)
        assertEquals(2, result.skippedProtected)
    }

    @Test
    fun modeBPreservesSubdomainsAndAddsThirdPartyModifier() {
        val result = FilterExporter.compile(
            hosts = listOf("ads.tracker.example", "cdn.popnet.example", "retail.onlinesbi.sbi"),
            mode = ExportMode.AD_SERVERS,
            title = "Test Ad Servers",
            protectedDomains = setOf("onlinesbi.sbi"),
            now = Instant.parse("2026-12-19T00:00:00Z"),
        )
        assertEquals(2, result.ruleCount)
        assertTrue(result.content.contains("||ads.tracker.example^\$third-party"))
        assertTrue(result.content.contains("||cdn.popnet.example^\$third-party"))
        assertFalse(result.content.contains("onlinesbi.sbi"))
        assertEquals(64, result.sha256Hex.length)
    }
}
''')


def verify_repo() -> None:
    xml_files = sorted(WORK.rglob("*.xml"))
    for xf in xml_files:
        ET.parse(xf)

    json_files = sorted(WORK.rglob("*.json"))
    for jf in json_files:
        json.loads(jf.read_text(encoding="utf-8"))

    # Ignore comment lines when verifying plugin/API absence
    for f in list(WORK.rglob("*.kts")) + list(WORK.rglob("*.toml")) + list(WORK.rglob("*.kt")):
        active_lines = [l for l in f.read_text(encoding="utf-8").splitlines() if not l.lstrip().startswith("//")]
        joined = "\n".join(active_lines)
        assert "EncryptedSharedPreferences" not in joined, f"Deprecated ESP in {f}"
        assert "security-crypto" not in joined, f"security-crypto in {f}"
        if f.name == "build.gradle.kts":
            assert "kotlin.android" not in joined, f"Conflicting kotlin.android plugin in {f}"

    ui_source = (WORK / "app/src/main/java/dev/stillbyte/filterscout/ui/FilterScoutApp.kt").read_text(encoding="utf-8")
    assert 'listOf("Discover", "Feeds", "Probe", "Export", "Rules")' in ui_source, "Expected all five FilterScout tabs"
    assert "private fun RulesTab" in ui_source, "Rules tab implementation missing"
    assert "Copy All Rules" in ui_source, "Rules copy action missing"

    bg_js = (WORK / "app/src/main/assets/probe_ext/background.js").read_text(encoding="utf-8")
    m_re = re.search(r"const PRIVATE_HOST_RE = /(.+)/i;", bg_js)
    assert m_re, "PRIVATE_HOST_RE missing"
    pat = re.compile(m_re.group(1), re.I)
    for bad in ("localhost", "127.0.0.1", "10.0.0.1", "192.168.1.1", "172.16.0.1", "169.254.169.254", "[::1]", "fe80::1", "fd00::1"):
        assert pat.match(bad), f"SSRF regex missed {bad}"
    for good in ("doubleclick.net", "nsfw-small.oisd.nl", "172.32.0.1"):
        assert not pat.match(good), f"SSRF regex falsely matched {good}"

    count = sum(1 for p in WORK.rglob("*") if p.is_file())
    print(f"[OK] Generated {count} files in {WORK}/")
    print(f"[OK] Verified {len(xml_files)} XML, {len(json_files)} JSON, JS SSRF regex, and AGP 9 / Keystore rules.")


if __name__ == "__main__":
    build_repo()
    verify_repo()
PY_FILTERSCOUT_GENERATOR

python3 "$TMP_GENERATOR"
echo "FilterScout Android sources generated in: $ROOT/filterscout-android-repo"


