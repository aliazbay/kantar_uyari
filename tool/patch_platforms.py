#!/usr/bin/env python3
"""Adds the Android/iOS permissions after `flutter create`. Safe to run again (idempotent).
Usage: in the project folder  python3 tool/patch_platforms.py
"""
import os
import re
import shutil
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

ANDROID_PERMS = [
    "android.permission.ACCESS_FINE_LOCATION",
    "android.permission.ACCESS_COARSE_LOCATION",
    "android.permission.FOREGROUND_SERVICE",
    "android.permission.FOREGROUND_SERVICE_LOCATION",
    "android.permission.POST_NOTIFICATIONS",
    "android.permission.WAKE_LOCK",
]
TTS_QUERY = (
    "    <queries>\n"
    "        <intent>\n"
    '            <action android:name="android.intent.action.TTS_SERVICE" />\n'
    "        </intent>\n"
    "    </queries>\n"
)


def patch_android():
    path = os.path.join(ROOT, "android", "app", "src", "main", "AndroidManifest.xml")
    if not os.path.exists(path):
        print("No Android manifest (run flutter create first)", file=sys.stderr)
        return
    s = open(path, encoding="utf-8").read()
    add = ""
    for p in ANDROID_PERMS:
        if p not in s:
            add += f'    <uses-permission android:name="{p}" />\n'
    if "TTS_SERVICE" not in s:
        add += TTS_QUERY
    if "BackgroundService" not in s:
        # The service type must be "location" (Android 14+). Overrides the plugin's own declaration by name.
        s = s.replace(
            "</application>",
            "    <service\n"
            '        android:name="id.flutter.flutter_background_service.BackgroundService"\n'
            '        android:foregroundServiceType="location"\n'
            '        android:exported="true"\n'
            '        tools:replace="android:exported,android:foregroundServiceType" />\n'
            "    </application>",
            1,
        )
        if "xmlns:tools" not in s:
            s = s.replace("<manifest ", '<manifest xmlns:tools="http://schemas.android.com/tools" ', 1)
    if add:
        s = re.sub(r"(<manifest[^>]*>\s*\n)", lambda m: m.group(1) + add, s, count=1)
    s = s.replace('android:label="kantar_uyari"', 'android:label="Kantar Uyarı"')
    open(path, "w", encoding="utf-8").write(s)
    print("Android manifest updated")
    patch_android_gradle()
    copy_android_sound()
    copy_icons("android", os.path.join(ROOT, "android", "app", "src", "main", "res"))


def copy_icons(platform, target):
    """Puts the icons that tool/make_icon.py wrote to icons/ in their places."""
    src = os.path.join(ROOT, "icons", platform)
    if not os.path.isdir(src):
        print(f"No icons/{platform} (python3 tool/make_icon.py)", file=sys.stderr)
        return
    shutil.copytree(src, target, dirs_exist_ok=True)
    print(f"App icon copied ({platform})")


SOUND = os.path.join(ROOT, "sounds", "kantar_korna.wav")


def patch_android_gradle():
    """Enables core library desugaring for flutter_local_notifications."""
    path = os.path.join(ROOT, "android", "app", "build.gradle.kts")
    if not os.path.exists(path):
        print("No android/app/build.gradle.kts", file=sys.stderr)
        return
    s = open(path, encoding="utf-8").read()
    if "isCoreLibraryDesugaringEnabled" not in s:
        s = s.replace(
            "    compileOptions {\n",
            "    compileOptions {\n        isCoreLibraryDesugaringEnabled = true\n",
            1,
        )
    # flutter_local_notifications (androidx.core 1.19) needs compileSdk 37 or later.
    s = s.replace("compileSdk = flutter.compileSdkVersion", "compileSdk = maxOf(flutter.compileSdkVersion, 37)")
    if "desugar_jdk_libs" not in s:
        s += '\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")\n}\n'
    open(path, "w", encoding="utf-8").write(s)
    print("Android gradle updated")


def copy_android_sound():
    """The notification sound must be in res/raw. The sound and the notification icon are looked up
    by name, so keep.xml stops resource shrinking from removing them."""
    if not os.path.exists(SOUND):
        print("No sounds/kantar_korna.wav (python3 tool/make_sound.py)", file=sys.stderr)
        return
    raw = os.path.join(ROOT, "android", "app", "src", "main", "res", "raw")
    os.makedirs(raw, exist_ok=True)
    shutil.copyfile(SOUND, os.path.join(raw, "kantar_korna.wav"))
    with open(os.path.join(raw, "keep.xml"), "w", encoding="utf-8") as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n'
                '<resources xmlns:tools="http://schemas.android.com/tools"\n'
                '    tools:keep="@raw/kantar_korna,@drawable/ic_stat_kantar" />\n')
    print("Notification sound copied")


PLIST_ITEMS = {
    "NSLocationWhenInUseUsageDescription":
        "<string>Yaklaşan denetim istasyonlarını (kantar) size bildirmek için konumunuz kullanılır.</string>",
    "NSLocationAlwaysAndWhenInUseUsageDescription":
        "<string>Uygulama arka plandayken de denetim istasyonu uyarısı verebilmek için konum kullanılır.</string>",
}


def patch_ios():
    path = os.path.join(ROOT, "ios", "Runner", "Info.plist")
    if not os.path.exists(path):
        print("No iOS Info.plist (run flutter create first)", file=sys.stderr)
        return
    s = open(path, encoding="utf-8").read()
    add = ""
    for k, v in PLIST_ITEMS.items():
        if k not in s:
            add += f"\t<key>{k}</key>\n\t{v}\n"
    if "UIBackgroundModes" not in s:
        add += "\t<key>UIBackgroundModes</key>\n\t<array>\n\t\t<string>location</string>\n\t\t<string>audio</string>\n\t</array>\n"
    if add:
        idx = s.rfind("</dict>")
        s = s[:idx] + add + s[idx:]
    s = s.replace("<string>Kantar Uyari</string>", "<string>Kantar Uyarı</string>")
    open(path, "w", encoding="utf-8").write(s)
    print("iOS Info.plist updated")
    shutil.copyfile(os.path.join(ROOT, "tool", "ios", "AppDelegate.swift"),
                    os.path.join(ROOT, "ios", "Runner", "AppDelegate.swift"))
    add_ios_sound()
    copy_icons("ios", os.path.join(ROOT, "ios", "Runner", "Assets.xcassets", "AppIcon.appiconset"))


def add_ios_sound():
    """Adds the horn sound to the Runner target's resources; leaves the rest of the pbxproj alone."""
    path = os.path.join(ROOT, "ios", "Runner.xcodeproj", "project.pbxproj")
    if not os.path.exists(SOUND) or not os.path.exists(path):
        print("iOS notification sound not added (no sound file or Xcode project)", file=sys.stderr)
        return
    shutil.copyfile(SOUND, os.path.join(ROOT, "ios", "Runner", "kantar_korna.wav"))
    s = open(path, encoding="utf-8").read()
    if "kantar_korna.wav" in s:
        return
    ref, build = "4B414E5441525F4B4F524E41", "4B414E5441525F4B4F524E42"
    # Fixed ids from the template: the Assets.xcassets file and its Resources entry.
    for anchor, new in (
        ("\t\t97C146FE1CF9000F007C117D /* Assets.xcassets in Resources */ = {",
         f"\t\t{build} /* kantar_korna.wav in Resources */ = {{isa = PBXBuildFile; fileRef = {ref} /* kantar_korna.wav */; }};\n"),
        ("\t\t97C146FD1CF9000F007C117D /* Assets.xcassets */ = {",
         f"\t\t{ref} /* kantar_korna.wav */ = {{isa = PBXFileReference; lastKnownFileType = audio.wav; path = kantar_korna.wav; sourceTree = \"<group>\"; }};\n"),
        ("\t\t\t\t97C146FD1CF9000F007C117D /* Assets.xcassets */,",
         f"\t\t\t\t{ref} /* kantar_korna.wav */,\n"),
        ("\t\t\t\t97C146FE1CF9000F007C117D /* Assets.xcassets in Resources */,",
         f"\t\t\t\t{build} /* kantar_korna.wav in Resources */,\n"),
    ):
        if s.count(anchor) != 1:
            raise SystemExit(f"Unexpected Xcode project format, sound not added: {anchor.strip()}")
        s = s.replace(anchor, new + anchor)
    open(path, "w", encoding="utf-8").write(s)
    print("Horn sound added to the Xcode project")


if __name__ == "__main__":
    patch_android()
    patch_ios()
