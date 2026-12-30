#!/bin/bash
# Use an existing booted simulator and an unsigned Release build. No installation.
set -euo pipefail
cd "$(dirname "$0")/../.."
device="${1:?Expected a booted simulator UDID}"
derived="$(cd "${2:?Expected the Xcode derived data directory}" && pwd)"
products="$derived/Build/Products/Release-iphonesimulator"
lib="$derived/Build/Intermediates.noindex/SIInput.build/Release-iphonesimulator/SIKeyboard.build/DerivedSources"
app="$products/SIInput.app"
extension="$app/PlugIns/SIKeyboard.appex"
work="$(mktemp -d "$PWD/.build/ios-probe.XXXXXX")"
echo "Synthetic probe results in $work"
target="$(uname -m)-apple-ios27.0-simulator"
tools=Tools/SIRuntimeBenchmark
flags=(-target "$target" -I shared/Bridge/include -L "$lib" -framework Accelerate -framework Security -framework CoreFoundation)
xcrun --sdk iphonesimulator clang -O2 "${flags[@]}" "$tools/main.c" -lsi_macos_bridge -o "$work/probe"
xcrun --sdk iphonesimulator swiftc -parse-as-library "${flags[@]}" -I "$products" \
    "$tools/BundleProbe.swift" "$products/SICore.o" -o "$work/check"

for file in main.silex main.siids words.sigram base.siindex; do
    cmp "$app/SIEngine/$file" "$extension/SIEngine/$file"
done
for trial in owned1 mapped1 mapped2 owned2 owned3 mapped3; do
    echo "$trial"
    SIMCTL_CHILD_SI_ENGINE_RESOURCE_DIRECTORY="$extension/SIEngine" \
        xcrun simctl spawn "$device" "$work/probe" --no-model "${trial%?}" "$work/$trial.bin" | tee "$work/$trial.txt"
    cmp "$work/owned1.bin" "$work/$trial.bin"
done

# Link only immutable files. Each process sees its own app or extension bundle.
for bundle in "$extension" "$app"; do
    name="$(basename "$bundle")"
    for test in valid missing incompatible; do
        echo "$name $test"
        dest="$work/$test/$name"
        mkdir -p "$dest/SIEngine"
        cp "$bundle/Info.plist" "$dest/"
        cp "$work/check" "$dest/${name%.*}"
        for file in main.siids main.silex words.sigram; do
            ln -s "$bundle/SIEngine/$file" "$dest/SIEngine/$file"
        done
        if [[ "$test" == valid ]]; then
            ln -s "$bundle/SIEngine/base.siindex" "$dest/SIEngine/base.siindex"
        elif [[ "$test" == incompatible ]]; then
            printf 'SIINDEX\003%048d' 0 > "$dest/SIEngine/base.siindex"
        fi
        expected=ready
        if [[ "$name" == *.appex && "$test" != valid ]]; then expected=unavailable; fi
        xcrun simctl spawn "$device" "$dest/${name%.*}" "${name##*.}" "$expected"
    done
done

# Check the offscreen UIKit list separately from the timed engine processes.
shared=iOS/SIInput/Shared
dest="$work/valid/SIKeyboard.appex"
cp "$extension/Emoji.txt" "$dest/"
xcrun --sdk iphonesimulator swiftc -swift-version 6 -O -parse-as-library "${flags[@]}" -I "$products" \
    "$shared"/Model/{KeyboardLanguage,KeyboardLayout,KeyboardProfile,KeyboardSymbols,KeyboardSession,KeyboardSpelling,GroupedComposition,GroupedKeyboardSession,EmojiCatalog}.swift \
    "$shared"/{KeyboardView,GroupedKeyCaps,PunctuationKey,CandidateBar,CandidateLayout,KeyboardStrings,EmojiPanel}.swift \
    "$tools/CandidateBarProbe.swift" "$tools/KeyboardLayoutProbe.swift" "$tools/DeleteKeyProbe.swift" "$tools/EmojiPanelProbe.swift" "$tools/PunctuationKeyProbe.swift" "$products/SICore.o" -o "$dest/SIKeyboard"
xcrun simctl spawn "$device" "$dest/SIKeyboard"
