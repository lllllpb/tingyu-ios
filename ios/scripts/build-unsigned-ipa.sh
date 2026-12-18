#!/usr/bin/env bash
# 本机（已安装 Xcode + XcodeGen 的 Mac）一键构建未签名 IPA。
# 用法：cd ios && bash scripts/build-unsigned-ipa.sh
set -euo pipefail

cd "$(dirname "$0")/.."

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "缺少 xcodegen，请先执行: brew install xcodegen" >&2
  exit 1
fi
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "缺少 xcodebuild，请安装 Xcode（不能只有 CommandLineTools）" >&2
  exit 1
fi

xcodegen generate

xcodebuild -quiet build \
  -project TingShu.xcodeproj \
  -scheme TingShu \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM=""

APP="build/Build/Products/Release-iphoneos/TingShu.app"
if [ ! -d "$APP" ]; then
  echo "未找到构建产物: $APP" >&2
  exit 1
fi

rm -rf Payload TingShu-unsigned.ipa
mkdir -p Payload
cp -R "$APP" Payload/

# 阶段 E：未签名 IPA 纯净性 —— 剥掉 SPM 二进制框架自带签名，并把多架构动态库瘦身为 arm64
find Payload -name "_CodeSignature" -exec rm -rf {} + 2>/dev/null || true
if [ -d "Payload/TingShu.app/Frameworks" ]; then
  while IFS= read -r bin; do
    info="$(lipo -info "$bin" 2>/dev/null || true)"
    case "$info" in
      *"Architectures in the fat file"*)
        if echo "$info" | grep -qw "arm64"; then
          lipo -thin arm64 "$bin" -output "$bin.thin" && mv -f "$bin.thin" "$bin"
          echo "thinned arm64: $bin"
        fi
        ;;
    esac
  done < <(find "Payload/TingShu.app/Frameworks" -type f)
fi
find Payload -name "_CodeSignature" -exec rm -rf {} + 2>/dev/null || true

zip -qry TingShu-unsigned.ipa Payload
rm -rf Payload

echo "已生成: $(pwd)/TingShu-unsigned.ipa"
unzip -l TingShu-unsigned.ipa | head -10
