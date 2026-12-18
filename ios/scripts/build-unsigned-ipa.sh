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
zip -qry TingShu-unsigned.ipa Payload
rm -rf Payload

echo "已生成: $(pwd)/TingShu-unsigned.ipa"
unzip -l TingShu-unsigned.ipa | head -10
