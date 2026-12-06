#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
project_root="$(cd "$script_dir/../.." && pwd)"
output_dir="$project_root/desktop/dist"
app_dir="$output_dir/LanFT.app"
contents_dir="$app_dir/Contents"
macos_dir="$contents_dir/MacOS"
resources_dir="$contents_dir/Resources"
build_dir="${TMPDIR:-/tmp}/lanft-macos-build-$$"
minimum_macos="12.0"
requested_arch="${LANFT_MACOS_ARCH:-$(uname -m)}"

cleanup() {
  rm -rf "$build_dir"
}
trap cleanup EXIT

for command_name in go xcrun rsync; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "缺少构建工具：$command_name" >&2
    exit 1
  fi
done

mkdir -p "$build_dir" "$output_dir" "$project_root/agent/internal/agentapp/webdist"
rsync -a --delete "$project_root/web/dist/" "$project_root/agent/internal/agentapp/webdist/"

icon_source="$build_dir/AppIcon-1024.png"
iconset_dir="$build_dir/AppIcon.iconset"
xcrun swift "$project_root/desktop/macos/GenerateIcon.swift" "$icon_source"
mkdir -p "$iconset_dir"
for icon_size in 16 32 128 256 512; do
  double_size=$((icon_size * 2))
  sips -z "$icon_size" "$icon_size" "$icon_source" --out "$iconset_dir/icon_${icon_size}x${icon_size}.png" >/dev/null
  sips -z "$double_size" "$double_size" "$icon_source" --out "$iconset_dir/icon_${icon_size}x${icon_size}@2x.png" >/dev/null
done
xcrun iconutil -c icns "$iconset_dir" -o "$build_dir/AppIcon.icns"

build_architecture() {
  local architecture="$1"
  local go_architecture
  case "$architecture" in
    arm64) go_architecture="arm64" ;;
    x86_64) go_architecture="amd64" ;;
    *) echo "不支持的架构：$architecture" >&2; exit 1 ;;
  esac

  (
    cd "$project_root/agent"
    CGO_ENABLED=0 GOOS=darwin GOARCH="$go_architecture" \
      go build -trimpath -ldflags="-s -w" -o "$build_dir/lanft-agent-$architecture" .
  )

  xcrun --sdk macosx swiftc \
    -O \
    -target "$architecture-apple-macosx$minimum_macos" \
    -framework AppKit \
    -framework WebKit \
    "$project_root/desktop/macos/LanFTApp.swift" \
    -o "$build_dir/LanFT-$architecture"
}

if [[ "$requested_arch" == "universal" ]]; then
  build_architecture arm64
  build_architecture x86_64
  xcrun lipo -create "$build_dir/LanFT-arm64" "$build_dir/LanFT-x86_64" -output "$build_dir/LanFT"
  xcrun lipo -create "$build_dir/lanft-agent-arm64" "$build_dir/lanft-agent-x86_64" -output "$build_dir/lanft-agent"
else
  build_architecture "$requested_arch"
  cp "$build_dir/LanFT-$requested_arch" "$build_dir/LanFT"
  cp "$build_dir/lanft-agent-$requested_arch" "$build_dir/lanft-agent"
fi

rm -rf "$app_dir"
mkdir -p "$macos_dir" "$resources_dir"
cp "$project_root/desktop/macos/Info.plist" "$contents_dir/Info.plist"
cp "$build_dir/LanFT" "$macos_dir/LanFT"
cp "$build_dir/lanft-agent" "$resources_dir/lanft-agent"
cp "$build_dir/AppIcon.icns" "$resources_dir/AppIcon.icns"
chmod 755 "$macos_dir/LanFT" "$resources_dir/lanft-agent"

if [[ "${LANFT_SKIP_CODESIGN:-0}" != "1" ]] && command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "$app_dir"
fi

echo "macOS 应用已生成：$app_dir"
echo "运行：open '$app_dir'"
echo "通用包：LANFT_MACOS_ARCH=universal ./desktop/scripts/build-macos.sh"
