#!/bin/bash
# ================================================
# diy-part1.sh —— 参照 bro0k/rtl9617c-immortalwrt：预编译 honk + 内置模块兼容修复
# 已移除：luci-app-openclash、fw876/helloworld（SSR Plus 全套代理核心）
#
# 运行目录：上游源码根目录；时机：feeds install 之后、加载 .config 之前
#
# 本仓库固定拉取：
#   luci-app-openclash  —— 只装 LuCI 界面，clash 核心由用户自行下载
#   helloworld (fw876)  —— SSR Plus 最新版（luci-app-ssr-plus）及其
#                           代理核心包（xray-core / mihomo /
#                           shadowsocks-rust / shadowsocksr-libev /
#                           chinadns-ng / mosdns / shadow-tls /
#                           naiveproxy / simple-obfs / v2ray-plugin /
#                           lua-neturl 等），全部编译进固件
#
# ⚠ 拉进 package/custom 只是让包可被索引；还需要
#   CONFIG_PACKAGE_<包名>=y 写进 configs/common.config 才会真正编译。
# ================================================

set -u

PKG_DIR="package/custom"
mkdir -p "$PKG_DIR"

# name|repo|branch|subdir(可空)
# 原 luci-app-openclash 已移除；不再拉取第三方代理界面
PLUGINS="
"

clone() {
  local url="$1" dir="$2" br="$3"
  if [ -n "$br" ]; then
    git clone --depth 1 -b "$br" "$url" "$dir" >/dev/null 2>&1
  else
    git clone --depth 1 "$url" "$dir" >/dev/null 2>&1
  fi
}

add_plugin() {
  local name="$1" url="$2" br="$3" sub="$4"

  if find package -maxdepth 5 -type d -name "$name" 2>/dev/null | grep -q .; then
    echo "跳过 $name：源码树已存在同名包"
    return 0
  fi

  local tmp src=""
  tmp="$(mktemp -d)/src"
  if ! clone "$url" "$tmp" "$br"; then
    echo "::warning::$name 拉取失败，跳过"
    return 0
  fi

  if [ -n "$sub" ] && [ -f "$tmp/$sub/Makefile" ]; then
    src="$tmp/$sub"
  elif [ -f "$tmp/$name/Makefile" ]; then
    src="$tmp/$name"
  elif [ -f "$tmp/Makefile" ]; then
    src="$tmp"
  fi

  if [ -z "$src" ]; then
    echo "::warning::$name 未找到 Makefile，跳过"
    return 0
  fi

  rm -rf "$PKG_DIR/$name"
  cp -r "$src" "$PKG_DIR/$name"
  echo "✅ $name -> $PKG_DIR/$name"
}

while IFS='|' read -r name url br sub; do
  [ -z "$name" ] && continue
  add_plugin "$name" "$url" "$br" "$sub"
done <<EOF
$PLUGINS
EOF

# ---- ddnsto：已改用官方 feeds（linkease/nas-packages + nas-packages-luci）----
# 见 .github/workflows/build.yml 的 Update & install feeds 步骤。
# 旧 linkease/ddnsto-openwrt 已停止维护（0.3.x 二进制不可用、界面英文且缺少
# 新功能），不再从该仓库拉取，也不再改写二进制版本/下载源。

# ---- honk（参照 bro0k/rtl9617c-immortalwrt）：内置内核模块检测修复 ----
# kenzok8/openwrt-honk 的 control.sh 仅检查可加载模块；内核内置 sch_ingress
# 时系统检查会误报，按 bro0k/.github/fix-honk.sh 注入 module_builtin()
HONK_CONTROL="feeds/honkfeed/honk/files/control.sh"
if [ -f "$HONK_CONTROL" ]; then
  sh "$GITHUB_WORKSPACE/scripts/fix-honk.sh" "$HONK_CONTROL"
else
  echo "::error::未找到 $HONK_CONTROL，请检查 honkfeed 是否安装"
  exit 1
fi

# ---- QModem：整个仓库作为 feed 拉取（多包子目录结构）----
QMODEM_DIR="$PKG_DIR/qmodem-feed"
if [ ! -d "$QMODEM_DIR/application/qmodem" ]; then
  rm -rf "$QMODEM_DIR"
  if git clone --depth 1 -b main https://github.com/FUjr/QModem.git "$QMODEM_DIR" >/dev/null 2>&1; then
    echo "✅ qmodem feed -> $QMODEM_DIR"
  else
    echo "::warning::QModem 拉取失败，跳过"
  fi
else
  echo "跳过 qmodem：已存在"
fi

# ---- rust host 构建修复 ----
# ImmortalWrt packages feed (7a34fbb) 的 rust 1.96.1 Makefile 使用
# --set=llvm.download-ci-llvm=true，会从 ci-artifacts.rust-lang.org 下载
# 预编译 LLVM；该 commit 的 CI 产物已被清理，返回 404 导致编译失败。
# OpenWrt 官方已改为 false（本地从源码构建 LLVM），这里同步该修复。
RUST_MK="feeds/packages/lang/rust/Makefile"
if [ -f "$RUST_MK" ]; then
  if grep -q 'llvm.download-ci-llvm=true' "$RUST_MK"; then
    sed -i 's/llvm\.download-ci-llvm=true/llvm.download-ci-llvm=false/' "$RUST_MK"
    echo "✅ rust Makefile 已修正：download-ci-llvm=true -> false（避免 CI 产物 404）"
  else
    echo "rust Makefile 无需修正（已是 false 或字段不存在）"
  fi
else
  echo "::warning::未找到 $RUST_MK，跳过 rust 修复"
fi

echo "diy-part1.sh 完成（honkfeed 内置模块修复 + QModem + rust 修复）"