"""Check the merged APK, including permissions and queries added by plugins.

Usage: apkanalyzer manifest print app.apk | python3 tools/check_android_manifest.py
"""
import sys
import xml.etree.ElementTree as ET


ANDROID = "{http://schemas.android.com/apk/res/android}"
NAME = ANDROID + "name"
APP = "com.abhranil.commute_planner"


def check(root):
    package = root.get("package")
    if package not in {APP, APP + ".devicetest"}:
        raise ValueError(f"Unexpected package {package}")

    required = {"INTERNET", "ACCESS_FINE_LOCATION", "ACCESS_COARSE_LOCATION", "POST_NOTIFICATIONS"}
    # WorkManager, notifications and AndroidX receiver protection.
    support = {
        "ACCESS_NETWORK_STATE", "VIBRATE", "FOREGROUND_SERVICE",
        "FOREGROUND_SERVICE_SHORT_SERVICE", "WAKE_LOCK", "RECEIVE_BOOT_COMPLETED",
    }
    permissions = {node.get(NAME) for node in root if node.tag.startswith("uses-permission")}
    expected = {"android.permission." + name for name in required | support}
    expected.add(package + ".DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION")
    if permissions != expected:
        raise ValueError(f"Missing {expected - permissions}, unexpected {permissions - expected}")

    queries = {node.get(NAME) for node in root.findall("queries/package")}
    if queries != {"cris.icms.ntes", "in.juspay.jatrisaathi"}:
        raise ValueError(f"Unexpected passenger package queries {queries}")
    actions = {node.get(NAME) for node in root.findall("queries/intent/action")}
    if actions != {"android.intent.action.PROCESS_TEXT"} or root.findall("queries/provider"):
        raise ValueError(f"Check package visibility queries {actions}")
    for activity in root.findall("application/activity"):
        if activity.get(NAME) != APP + ".MainActivity" or activity.get(ANDROID + "exported") != "true":
            continue
        for intent in activity.findall("intent-filter"):
            actions = {node.get(NAME) for node in intent.findall("action")}
            categories = {node.get(NAME) for node in intent.findall("category")}
            if "android.intent.action.MAIN" in actions and "android.intent.category.LAUNCHER" in categories:
                return
    raise ValueError("Kal Route launcher activity is missing or inaccessible")


if __name__ == "__main__":
    check(ET.parse(sys.stdin).getroot())
    print("PASS · Android launcher, merged permissions and passenger package queries")
