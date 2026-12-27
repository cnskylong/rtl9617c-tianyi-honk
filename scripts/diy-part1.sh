#!/bin/bash
# ================================================
# diy-part1.sh —— 拉取 honk 源码并部署上网时间控制插件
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

# ---- honk 源码（daeuniverse/openwrt-packages 的 honk/Makefile 要求 ./src）----
HONK_PKG_DIR="feeds/daeuniverse/honk"
HONK_TAG="${HONK_TAG:-v0.1.0-beta.8}"
if [ -f "$HONK_PKG_DIR/Makefile" ]; then
  if [ ! -f "$HONK_PKG_DIR/src/Cargo.toml" ]; then
    rm -rf "$HONK_PKG_DIR/src"
    if git clone --depth 1 -b "$HONK_TAG" https://github.com/daeuniverse/honk.git "$HONK_PKG_DIR/src" >/dev/null 2>&1; then
      echo "✅ honk 源码 -> $HONK_PKG_DIR/src ($HONK_TAG)"
    else
      echo "::error::honk 源码拉取失败，编译将失败"
      exit 1
    fi
  else
    echo "跳过 honk：源码已存在"
  fi
else
  echo "::error::未找到 feeds/daeuniverse/honk/Makefile，请检查 daeuniverse feed"
  exit 1
fi

# 修复 honk v0.1.0-beta.8 的 Cargo workspace 清单冲突：
# crates/honk-outbound 与 crates/honk-core 都声明 honk-ebpf-common =
# { workspace = true, default-features = false }，但根 Cargo.toml 的
# [workspace.dependencies] 未声明 default-features，新版 cargo 报
# "`default-features = false` cannot override workspace's `default-features`"。
# 在根依赖显式补 default-features = false（两个下游 crate 的意图一致）。
HONK_CARGO="$HONK_PKG_DIR/src/Cargo.toml"
if [ -f "$HONK_CARGO" ]; then
  sed -i 's|^honk-ebpf-common = { path = "crates/honk-ebpf-common" }$|honk-ebpf-common = { path = "crates/honk-ebpf-common", default-features = false }|' "$HONK_CARGO"
  if grep -q 'honk-ebpf-common = { path = "crates/honk-ebpf-common", default-features = false }' "$HONK_CARGO"; then
    echo "✅ honk Cargo.toml 已补 default-features = false"
  else
    echo "::error::honk Cargo.toml 补丁未生效"
    exit 1
  fi
fi

# 修复 honk 依赖 MSRV 与 OpenWrt rust 工具链的冲突：
# honk v0.1.0-beta.8 的 rust-toolchain.toml 固定 1.100.0，且其 workspace
# 依赖 aya 0.16 / aya-obj 0.6 / aya-log 0.4 要求 rustc >= 1.98.0；而
# ImmortalWrt SDK 自带 rustc 1.96.1，若抢在 PATH 前面会导致
# "rustc 1.96.1 is not supported by ..." 或 1.98+ 语法编译失败。
# 工作流已通过 rustup 安装 honk 要求的 1.100.0 工具链与 musl target，
# 这里让 build.sh 优先使用 $HOME/.cargo/bin 下的 rustup shim，并显式
# 以 cargo +1.100.0 编译 honk-core（eBPF 子工程仍由其 rust-toolchain.toml
# 选择 nightly，不受影响）。
HONK_BUILD_SH="$HONK_PKG_DIR/build.sh"
if [ -f "$HONK_BUILD_SH" ]; then
  if ! grep -q 'export PATH="$HOME/.cargo/bin:$PATH"' "$HONK_BUILD_SH"; then
    sed -i '/^set -eu$/a export PATH="$HOME/.cargo/bin:$PATH"' "$HONK_BUILD_SH"
  fi
  sed -i 's/\bcargo build /cargo +1.100.0 build /g' "$HONK_BUILD_SH"
  if grep -q 'cargo +1.100.0 build' "$HONK_BUILD_SH"; then
    echo "✅ honk build.sh 已显式使用 rustup 1.100.0 工具链"
  else
    echo "::error::honk build.sh 补丁未生效"
    exit 1
  fi
fi

# ---- 上网时间控制（TimouL v4.0.2，随本仓库提供，已内嵌中文与 tc-temp-allow）----
TC_SRC="$GITHUB_WORKSPACE/package/custom/luci-app-timecontrol"
if [ -f "$TC_SRC/Makefile" ]; then
  rm -rf "$PKG_DIR/luci-app-timecontrol"
  cp -r "$TC_SRC" "$PKG_DIR/luci-app-timecontrol"
  echo "✅ luci-app-timecontrol -> $PKG_DIR/luci-app-timecontrol"
else
  echo "::error::未找到 $TC_SRC/Makefile"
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


# ---- OAF (OpenAppFilter) 试验编译：L7 APP + 时段 + 主机 + 随机MAC自动纳管 ----
# 仅用于验证 kernel 6.18.64 兼容性，不预启用；由 configs/common.config 决定是否编入
if [ ! -d "package/OpenAppFilter/luci-app-oaf" ]; then
  rm -rf package/OpenAppFilter
  if git clone --depth 1 https://github.com/destan19/OpenAppFilter.git package/OpenAppFilter >/dev/null 2>&1; then
    echo "✅ OAF 源码 -> package/OpenAppFilter"
  else
    echo "::warning::OAF 拉取失败，跳过"
  fi
else
  echo "跳过 OAF：已存在"
fi

echo "diy-part1.sh 完成（honk 源码 + 上网时间控制 + QModem + rust 修复）"
