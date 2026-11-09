# Sourced by build-app.sh and test.sh. Picks the macOS SDK under the Command
# Line Tools.
#
# The CLT's default SDK is now macOS 27, whose SwiftUI implements @State and
# #Preview as macros. The macro plugins (SwiftUIMacros, PreviewsMacros) ship
# with Xcode only, so under the CLT every SwiftUI file fails with "plugin for
# module 'SwiftUIMacros' not found". The macOS 26 SDK, installed alongside,
# still has the property-wrapper SwiftUI and everything else the app uses
# (Speech's SpeechAnalyzer included), so builds use it when it is there.
#
# Only when the CLT are the active toolchain and SDKROOT is not already set:
# an Xcode toolchain has the plugins, and an explicit SDKROOT wins.
CLT_SDK_26="/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk"
case "$(xcode-select -p 2>/dev/null || true)" in
    */CommandLineTools*)
        if [ -z "${SDKROOT:-}" ] && [ -d "$CLT_SDK_26" ]; then
            export SDKROOT="$CLT_SDK_26"
        fi
        ;;
esac
