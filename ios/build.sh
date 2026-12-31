#!/bin/bash
# DX Launcher для iOS: закреплённая версия Amethyst-iOS (GPLv3) + патчи и ресурсы DX.
#   ios/build.sh prepare [папка]   исходники с патчами (работает и в Linux)
#   ios/build.sh check [папка]     быстрая проверка синтаксиса кода DX (macOS)
#   ios/build.sh ipa [папка]       .ipa без подписи (нужны macOS, Xcode, JDK 8, cmake, gmake, ldid)
#   ios/build.sh simulator [папка] копия приложения для симулятора из уже собранной .ipa
set -euo pipefail

UPSTREAM=https://github.com/AngelAuraMC/Amethyst-iOS
COMMIT=f98c4133c72d39e06ceac42b57cc4477c52105fc
VERSION=1.2.0
# MobileGlues 2 для Minecraft 26+ (LGPL-2.1), правки в patches/mobileglues2
MG2=https://github.com/MobileGL-Dev/MobileGlues
MG2_COMMIT=e341beb88fea57e9e4153d36efa0ba1333f77dc0

IOS=$(cd "$(dirname "$0")" && pwd)
MODE=${1:-ipa}
SRC=${2:-$IOS/build/amethyst}
AGENT=${DX_AGENT_JAR:-$IOS/../dx_optimizer/build/libs/dx_optimizer.jar}

prepare() {
    [ -f "$AGENT" ] || { echo "Нет $AGENT: сначала ./gradlew -p ios/agent :dx_optimizer:shadowJar"; exit 1; }
    rm -rf "$SRC"
    mkdir -p "$SRC"
    git -C "$SRC" init -q -b main
    git -C "$SRC" fetch -q --depth 1 "$UPSTREAM" "$COMMIT"
    git -C "$SRC" checkout -q -B main FETCH_HEAD
    git -C "$SRC" submodule update -q --init --recursive --depth 1
    for p in "$IOS"/patches/*.patch; do git -C "$SRC" apply --whitespace=nowarn "$p"; done

    local mg=$SRC/Natives/external/MobileGlues2
    git init -q -b main "$mg"
    git -C "$mg" fetch -q --depth 1 "$MG2" "$MG2_COMMIT"
    git -C "$mg" checkout -q -B main FETCH_HEAD
    git -C "$mg" submodule update -q --init --depth 1 MobileGlues-cpp/3rdparty/{xxhash,glslang,SPIRV-Cross} MobileGlues-cpp/include/ska
    for p in "$IOS"/patches/mobileglues2/*.patch; do git -C "$mg" apply --whitespace=nowarn "$p"; done

    # Классы LWJGL и SDL для Minecraft 26+; compile/ нужен только компилятору
    cp -R "$IOS/src/lwjgl/." "$SRC/JavaApp/src/lwjgl/"
    cp "$IOS"/resources/lwjgl/*.jar "$SRC/JavaApp/libs/lwjgl/"
    mkdir -p "$SRC/JavaApp/libs/compile"
    cp "$IOS"/resources/lwjgl/compile/*.jar "$SRC/JavaApp/libs/compile/"
    cp "$IOS"/resources/frameworks/*.dylib "$SRC/Natives/resources/Frameworks/"

    # Имя в текстах интерфейса; название скрипта StikDebug «Amethyst-MeloNX.js» остаётся.
    find "$SRC/Natives/resources" -name '*.strings' -print0 \
        | xargs -0 perl -CSD -pi -e 's/\bAmethyst\b(?!-MeloNX)/DX Launcher/g; s/Angel Aura DX Launcher/DX Launcher/g'
    perl -CSD -pi -e 's/\bAmethyst\b(?!-MeloNX)/DX Launcher/g if /showDialog/' "$SRC/Natives/JavaLauncher.m"
    perl -CSD -pi -e 's/(Angel Aura )?\bAmethyst\b/DX Launcher/g; s|<string>1\.0</string>|<string>'$VERSION'</string>|' "$SRC/Natives/Info.plist"
    perl -pi -e 's/^(VERSION\s*:=).*/$1 '$VERSION'/' "$SRC/Makefile"

    perl -pi -e 's|^<dict>$|<dict>\n\t<key>NSAppTransportSecurity</key>\n\t<dict><key>NSAllowsLocalNetworking</key><true/></dict>|' "$SRC/Natives/Info.plist"

    local assets=$SRC/Natives/Assets.xcassets icon
    for icon in Light Dark Development; do
        rm -f "$assets/AppIcon-$icon.appiconset/"*.png
        cp "$IOS/resources/AppIcon-1024.png" "$assets/AppIcon-$icon.appiconset/1024x1024.png"
        echo '{"images":[{"filename":"1024x1024.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}' \
            > "$assets/AppIcon-$icon.appiconset/Contents.json"
    done
    cp "$IOS"/resources/AppLogo@*.png "$assets/AppLogo.imageset/"
    echo '{"images":[{"filename":"AppLogo@1x.png","idiom":"universal","scale":"1x"},{"filename":"AppLogo@2x.png","idiom":"universal","scale":"2x"},{"filename":"AppLogo@3x.png","idiom":"universal","scale":"3x"}],"info":{"author":"xcode","version":1}}' \
        > "$assets/AppLogo.imageset/Contents.json"

    mkdir -p "$SRC/Natives/resources/dx"
    cp -R "$IOS/src/dx" "$SRC/Natives/dx"
    cp -R "$IOS/resources/dx/." "$SRC/Natives/resources/dx/"
    cp "$IOS/resources/welcome.html" "$SRC/Natives/resources/dx/"
    cp "$AGENT" "$SRC/Natives/resources/dx/dx_optimizer.jar"
    cp "$SRC/LICENSE" "$SRC/Natives/resources/dx/LICENSE-GPLv3.txt"
}

check() {
    prepare
    local n=$SRC/Natives f fail=0
    printf '#define CONFIG_%s\n' 'RELEASE 1' 'TYPE "release"' 'BRANCH "x"' 'COMMIT "x"' 'CURSEFORGE_API_KEY nil' > "$n/config.h"
    for f in "$n"/dx/*.m "$n"/dx/*.c "$n"/{JavaLauncher,LauncherSplitViewController,PLPreferences}.m; do
        xcrun -sdk iphoneos clang -fsyntax-only -target arm64-apple-ios14.0 -fobjc-arc -fcommon -ferror-limit=0 -Wall \
            -Wno-deprecated-declarations -Wno-unused-variable -I"$n" -I"$n/external/AFNetworking/AFNetworking" \
            -I"$n/external/AFNetworking/UIKit+AFNetworking" -I"$n/external/DBNumberedSlider/Classes" -I"$n/external/UnzipKit" \
            -I"$n/external/NRFileManager" -I"$n/external/fishhook" "$f" || fail=1
    done
    return $fail
}

ipa() {
    prepare
    # -k: при ошибке собрать всё остальное, чтобы в журнале были сразу все ошибки.
    (cd "$SRC" && MAKEFLAGS=-k gmake package PLATFORM=2 RUNNER=0 BOOTJDK="${BOOTJDK:-$JAVA_HOME/bin}")
    mkdir -p "$IOS/build/out"
    cp "$SRC/artifacts/com.dxlauncher.ios-$VERSION-ios.ipa" "$IOS/build/out/DX-Launcher-iOS-$VERSION.ipa"
    ls -la "$IOS/build/out"
}

simulator() {
    local app=$IOS/build/sim/DXLauncher.app
    rm -rf "$IOS/build/sim"
    mkdir -p "$IOS/build/sim"
    cp -R "$SRC/artifacts/Payload/AngelAuraAmethyst.app" "$app"
    rm -rf "$app/java_runtimes"
    find "$app" -type f | while read -r f; do
        if file -b "$f" | grep -q Mach-O; then
            vtool -arch arm64 -set-build-version 7 14.0 16.0 -replace -output "$f" "$f"
            codesign -f -s - "$f"
        fi
    done
    codesign -f -s - --deep "$app"
}

"$MODE"
