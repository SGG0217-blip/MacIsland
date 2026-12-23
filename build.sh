#!/bin/bash
# MacIsland 本地直编构建脚本（仅装 Command Line Tools，无 Xcode）。
# 用法: ./build.sh
set -e
cd "$(dirname "$0")"

SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk
TARGET=x86_64-apple-macos13.0
FRAMEWORKS="-framework AppKit -framework SwiftUI -framework ApplicationServices -framework IOKit -framework CoreAudio -framework EventKit -framework AVFoundation -framework CoreFoundation -framework IOBluetooth"

# 1. C 桥接（IOKit 读亮度）编成目标文件；swiftc 不能直接编 .c 源码
clang -isysroot "$SDK" -target "$TARGET" -c Sources/MacIsland/bright_bridge.c -o build/bright_bridge.o

# 2. Swift 编译并链接目标文件
swiftc -sdk "$SDK" -target "$TARGET" -Onone Sources/MacIsland/*.swift build/bright_bridge.o \
  $FRAMEWORKS -lsqlite3 -o build/MacIsland

# 3. 装进 .app 包
cp build/MacIsland build/MacIsland.app/Contents/MacOS/MacIsland
cp Info.plist build/MacIsland.app/Contents/Info.plist

# 4. 固定自签证书（ad-hoc 会导致 TCC 授权失效）
codesign --sign "MacIsland Dev" --force --deep build/MacIsland.app

echo "构建完成: build/MacIsland.app"
