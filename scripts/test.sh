#!/bin/zsh
set -eu
SUYE_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$SUYE_ROOT"
if ! command -v node >/dev/null 2>&1; then
  print -u2 "Node.js 22 or newer is required for the browser-service tests. Install it and add node to PATH."
  exit 1
fi
if ! node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 22 ? 0 : 1)'; then
  print -u2 "Node.js 22 or newer is required for the browser-service tests."
  exit 1
fi
# Keep outputs and synthetic browser profiles private to this invocation.
# Shared/iCloud test objects can change under another compiler or copy.
SUYE_TEST_BUILD="$(mktemp -d "${TMPDIR:-/private/tmp}/suye-tests.XXXXXX")"
python3 scripts/build.py --prepare-only --export-cef-inputs "$SUYE_TEST_BUILD"
SUYE_TEST_CACHE="$SUYE_TEST_BUILD/modules"
mkdir -p "$SUYE_TEST_CACHE"
SUYE_TEST_INPUT="$SUYE_TEST_BUILD/Inputs"
mkdir -p "$SUYE_TEST_INPUT"
cp -R Sources Tests Resources scripts "$SUYE_TEST_INPUT/"
SUYE_TEST_MODELS=( "$SUYE_TEST_INPUT/Sources/Suye/Models.swift" "$SUYE_TEST_INPUT/Sources/Suye/DiagnosticLog.swift" )
python3 "$SUYE_TEST_INPUT/Tests/SigningTests.py"
python3 "$SUYE_TEST_INPUT/Tests/ReinstallTests.py"
python3 "$SUYE_TEST_INPUT/Tests/CEFUpdateTests.py"
python3 "$SUYE_TEST_INPUT/Tests/SparkleTests.py"
node "$SUYE_TEST_INPUT/Tests/WebsiteDataTests.js" "$SUYE_TEST_INPUT/Resources/BookmarkAdapter/bridge.js"
node "$SUYE_TEST_INPUT/Tests/SiteAppearanceScriptsTests.js" "$SUYE_TEST_INPUT/Sources/CEFBridge/SiteAppearanceScripts.h"
node "$SUYE_TEST_INPUT/Tests/LoginFillTests.js" "$SUYE_TEST_INPUT/Sources/CEFBridge/LoginFillScript.h"
node "$SUYE_TEST_INPUT/Tests/AddressFillTests.js" "$SUYE_TEST_INPUT/Sources/CEFBridge/AddressFillScript.h"
node "$SUYE_TEST_INPUT/Tests/FindRevealTests.js" "$SUYE_TEST_INPUT/Sources/CEFBridge/FindRevealScript.h"
node "$SUYE_TEST_INPUT/Tests/PageTranslationTests.js" "$SUYE_TEST_INPUT/Sources/CEFBridge/PageTranslationScripts.h"
node "$SUYE_TEST_INPUT/Tests/BookmarkSyncAdapterTests.js" "$SUYE_TEST_INPUT/Resources/BookmarkAdapter/bookmarkSync.js"
SUYE_SDK_OVERRIDE="${SUYE_SDK:-${PACE_SDK:-}}"
SUYE_TEST_SDK="${SUYE_SDK_OVERRIDE:-$(xcrun --show-sdk-path)}"
if [[ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk && -z "$SUYE_SDK_OVERRIDE" ]]; then
  SUYE_TEST_SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
fi
xcrun swiftc -sdk "$SUYE_TEST_SDK" -swift-version 5 -parse-as-library -module-cache-path "$SUYE_TEST_CACHE" "$SUYE_TEST_INPUT/Sources/Suye/BookmarkSyncTree.swift" "$SUYE_TEST_INPUT/Tests/BookmarkSyncTests.swift" -o "$SUYE_TEST_BUILD/bookmark-sync"
"$SUYE_TEST_BUILD/bookmark-sync"
xcrun swiftc -sdk "$SUYE_TEST_SDK" -swift-version 5 -parse-as-library -module-cache-path "$SUYE_TEST_CACHE" "$SUYE_TEST_INPUT/Sources/Suye/SharedBrowserTabs.swift" "$SUYE_TEST_INPUT/Tests/SharedBrowserTabsTests.swift" -o "$SUYE_TEST_BUILD/tab-sync"
"$SUYE_TEST_BUILD/tab-sync"
for SUYE_BRIDGE in SuyeBridge Import; do
  xcrun clang++ -std=c++20 -fobjc-arc -DCEF_USE_SANDBOX -I "$SUYE_TEST_BUILD/cef" -I "$SUYE_TEST_SDK/usr/include/libxml2" -mmacosx-version-min=14.0 -c "$SUYE_TEST_INPUT/Sources/CEFBridge/$SUYE_BRIDGE.mm" -o "$SUYE_TEST_BUILD/$SUYE_BRIDGE.o"
done
xcrun swiftc -sdk "$SUYE_TEST_SDK" -swift-version 5 -parse-as-library -module-cache-path "$SUYE_TEST_CACHE" "${SUYE_TEST_MODELS[@]}" "$SUYE_TEST_INPUT/Sources/Suye/GestureGuideModel.swift" "$SUYE_TEST_INPUT/Sources/Suye/SettingsSearch.swift" "$SUYE_TEST_INPUT/Sources/Suye/SettingsBackup.swift" "$SUYE_TEST_INPUT/Tests/ModelTests.swift" -o "$SUYE_TEST_BUILD/models"
xcrun swiftc -sdk "$SUYE_TEST_SDK" -swift-version 5 -parse-as-library -module-cache-path "$SUYE_TEST_CACHE" "${SUYE_TEST_MODELS[@]}" "$SUYE_TEST_INPUT/Sources/Suye/AddressCopyText.swift" "$SUYE_TEST_INPUT/Sources/Suye/LibrarySearch.swift" "$SUYE_TEST_INPUT/Tests/LibrarySearchTests.swift" -o "$SUYE_TEST_BUILD/library-search"
"$SUYE_TEST_BUILD/library-search"
xcrun swiftc -sdk "$SUYE_TEST_SDK" -swift-version 5 -parse-as-library -module-cache-path "$SUYE_TEST_CACHE" "$SUYE_TEST_INPUT/Sources/Suye/AddressCopyText.swift" "$SUYE_TEST_INPUT/Tests/AddressCopyTests.swift" -o "$SUYE_TEST_BUILD/address-copy"
"$SUYE_TEST_BUILD/address-copy"
xcrun swiftc -sdk "$SUYE_TEST_SDK" -swift-version 5 -parse-as-library -module-cache-path "$SUYE_TEST_CACHE" "${SUYE_TEST_MODELS[@]}" "$SUYE_TEST_INPUT/Sources/Suye/BrowserCredentials.swift" "$SUYE_TEST_INPUT/Sources/Suye/PasswordBreachCheck.swift" "$SUYE_TEST_INPUT/Tests/PasswordTests.swift" -o "$SUYE_TEST_BUILD/passwords"
"$SUYE_TEST_BUILD/passwords"
xcrun swiftc -sdk "$SUYE_TEST_SDK" -swift-version 5 -parse-as-library -module-cache-path "$SUYE_TEST_CACHE" "${SUYE_TEST_MODELS[@]}" "$SUYE_TEST_INPUT/Sources/Suye/WebsiteIcon.swift" "$SUYE_TEST_INPUT/Tests/WebsiteIconTests.swift" -o "$SUYE_TEST_BUILD/website-icons"
"$SUYE_TEST_BUILD/website-icons"
"$SUYE_TEST_BUILD/models"
xcrun swiftc -sdk "$SUYE_TEST_SDK" -swift-version 5 -parse-as-library -module-cache-path "$SUYE_TEST_CACHE" "${SUYE_TEST_MODELS[@]}" "$SUYE_TEST_INPUT/Tests/DiagnosticLogTests.swift" -o "$SUYE_TEST_BUILD/diagnostics"
"$SUYE_TEST_BUILD/diagnostics"
xcrun swiftc -sdk "$SUYE_TEST_SDK" -swift-version 5 -parse-as-library -module-cache-path "$SUYE_TEST_CACHE" "${SUYE_TEST_MODELS[@]}" "$SUYE_TEST_INPUT/Sources/Suye/ThemePresets.swift" "$SUYE_TEST_INPUT/Sources/Suye/ThemeContrast.swift" "$SUYE_TEST_INPUT/Tests/ThemeTests.swift" -o "$SUYE_TEST_BUILD/themes"
"$SUYE_TEST_BUILD/themes"
xcrun swiftc -sdk "$SUYE_TEST_SDK" -swift-version 5 -parse-as-library -module-cache-path "$SUYE_TEST_CACHE" "${SUYE_TEST_MODELS[@]}" "$SUYE_TEST_INPUT/Sources/Suye/ExtensionInstaller.swift" "$SUYE_TEST_INPUT/Tests/ExtensionTests.swift" -o "$SUYE_TEST_BUILD/extensions"
SUYE_EXTENSION_TEST_PROFILE="$(mktemp -d "$SUYE_TEST_BUILD/extensions.XXXXXX")"
"$SUYE_TEST_BUILD/extensions" "--profile=$SUYE_EXTENSION_TEST_PROFILE"
xcrun clang++ -std=c++20 -fobjc-arc "$SUYE_TEST_INPUT/Tests/ImportTests.mm" "$SUYE_TEST_BUILD/Import.o" -framework Cocoa -lxml2 -lsqlite3 -o "$SUYE_TEST_BUILD/imports"
"$SUYE_TEST_BUILD/imports"
xcrun clang++ -std=c++20 -fobjc-arc "$SUYE_TEST_INPUT/Tests/FeishuLinksTests.mm" -framework Foundation -o "$SUYE_TEST_BUILD/feishu-links"
"$SUYE_TEST_BUILD/feishu-links"
xcrun swiftc -sdk "$SUYE_TEST_SDK" -swift-version 5 -parse-as-library -module-cache-path "$SUYE_TEST_CACHE" -import-objc-header "$SUYE_TEST_INPUT/Sources/CEFBridge/SuyeBridge.h" "${SUYE_TEST_MODELS[@]}" "$SUYE_TEST_INPUT/Sources/Suye/BrowserImportSource.swift" "$SUYE_TEST_INPUT/Sources/Suye/BrowserImportReader.swift" "$SUYE_TEST_INPUT/Tests/BrowserImportTests.swift" "$SUYE_TEST_BUILD/Import.o" -Xlinker -lc++ -framework Cocoa -framework SwiftUI -lxml2 -lsqlite3 -o "$SUYE_TEST_BUILD/browser-imports"
"$SUYE_TEST_BUILD/browser-imports" "--profile=$SUYE_TEST_BUILD/import-profile"
xcrun swiftc -sdk "$SUYE_TEST_SDK" -swift-version 5 -parse-as-library -module-cache-path "$SUYE_TEST_CACHE" -import-objc-header "$SUYE_TEST_INPUT/Sources/CEFBridge/SuyeBridge.h" "${SUYE_TEST_MODELS[@]}" "$SUYE_TEST_INPUT/Sources/Suye/BrowserImportSource.swift" "$SUYE_TEST_INPUT/Sources/Suye/BrowserCommands.swift" "$SUYE_TEST_INPUT/Sources/Suye/AddressCopyText.swift" "$SUYE_TEST_INPUT/Sources/Suye/ClipboardFeedback.swift" "$SUYE_TEST_INPUT/Sources/Suye/ApplicationIcon.swift" "$SUYE_TEST_INPUT/Sources/Suye/ExtensionInstaller.swift" "$SUYE_TEST_INPUT/Sources/Suye/LibrarySearch.swift" "$SUYE_TEST_INPUT/Sources/Suye/ChromiumBookmarks.swift" "$SUYE_TEST_INPUT/Sources/Suye/BookmarkQuickList.swift" "$SUYE_TEST_INPUT/Sources/Suye/Downloads.swift" "$SUYE_TEST_INPUT/Sources/Suye/WebsiteIcon.swift" "$SUYE_TEST_INPUT/Sources/Suye/PageTranslation.swift" "$SUYE_TEST_INPUT/Sources/Suye/InstalledWebApp.swift" "$SUYE_TEST_INPUT/Sources/Suye/BrowserStore.swift" "$SUYE_TEST_INPUT/Sources/Suye/SidebarTabRows.swift" "$SUYE_TEST_INPUT/Sources/Suye/ClearTabs.swift" "$SUYE_TEST_INPUT/Sources/Suye/ResidentStore.swift" "$SUYE_TEST_INPUT/Tests/StoreTests.swift" "$SUYE_TEST_INPUT/Tests/ClearTabsTests.swift" "$SUYE_TEST_BUILD/SuyeBridge.o" "$SUYE_TEST_BUILD/wrapper.a" -Xlinker -lc++ -framework Cocoa -framework SwiftUI -framework IOSurface -framework UniformTypeIdentifiers -o "$SUYE_TEST_BUILD/store"
SUYE_TEST_PROFILE="$(mktemp -d "$SUYE_TEST_BUILD/profile.XXXXXX")"
"$SUYE_TEST_BUILD/store" "--profile=$SUYE_TEST_PROFILE"
for scenario in clear-tabs deduplicate-tabs; do
  SUYE_CLEANUP_PROFILE="$(mktemp -d "$SUYE_TEST_BUILD/$scenario.XXXXXX")"
  "$SUYE_TEST_BUILD/store" "--profile=$SUYE_CLEANUP_PROFILE" "--test-$scenario"
done
xcrun swiftc -sdk "$SUYE_TEST_SDK" -swift-version 5 -parse-as-library -module-cache-path "$SUYE_TEST_CACHE" -import-objc-header "$SUYE_TEST_INPUT/Sources/CEFBridge/SuyeBridge.h" "${SUYE_TEST_MODELS[@]}" "$SUYE_TEST_INPUT/Sources/Suye/BrowserImportSource.swift" "$SUYE_TEST_INPUT/Sources/Suye/BrowserCommands.swift" "$SUYE_TEST_INPUT/Sources/Suye/AddressCopyText.swift" "$SUYE_TEST_INPUT/Sources/Suye/ClipboardFeedback.swift" "$SUYE_TEST_INPUT/Sources/Suye/ApplicationIcon.swift" "$SUYE_TEST_INPUT/Sources/Suye/ExtensionInstaller.swift" "$SUYE_TEST_INPUT/Sources/Suye/LibrarySearch.swift" "$SUYE_TEST_INPUT/Sources/Suye/ChromiumBookmarks.swift" "$SUYE_TEST_INPUT/Sources/Suye/BookmarkStore.swift" "$SUYE_TEST_INPUT/Sources/Suye/BookmarkQuickList.swift" "$SUYE_TEST_INPUT/Sources/Suye/Downloads.swift" "$SUYE_TEST_INPUT/Sources/Suye/WebsiteIcon.swift" "$SUYE_TEST_INPUT/Sources/Suye/PageTranslation.swift" "$SUYE_TEST_INPUT/Sources/Suye/InstalledWebApp.swift" "$SUYE_TEST_INPUT/Sources/Suye/BrowserStore.swift" "$SUYE_TEST_INPUT/Sources/Suye/SidebarTabRows.swift" "$SUYE_TEST_INPUT/Sources/Suye/ClearTabs.swift" "$SUYE_TEST_INPUT/Sources/Suye/ResidentStore.swift" "$SUYE_TEST_INPUT/Tests/ReliabilityTests.swift" "$SUYE_TEST_BUILD/SuyeBridge.o" "$SUYE_TEST_BUILD/wrapper.a" -Xlinker -lc++ -framework Cocoa -framework SwiftUI -framework IOSurface -framework UniformTypeIdentifiers -o "$SUYE_TEST_BUILD/reliability"
SUYE_RELIABILITY_PROFILE="$(mktemp -d "$SUYE_TEST_BUILD/reliability.XXXXXX")"
"$SUYE_TEST_BUILD/reliability" "--profile=$SUYE_RELIABILITY_PROFILE"
print "Test artifacts: $SUYE_TEST_BUILD"
