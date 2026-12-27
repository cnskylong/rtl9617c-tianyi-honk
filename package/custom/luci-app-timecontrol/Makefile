include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-timecontrol
PKG_VERSION:=4.0.2
PKG_RELEASE:=1

include $(INCLUDE_DIR)/package.mk

define Package/luci-app-timecontrol
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=Internet Time Control (per-device schedule and daily quota)
  DEPENDS:=+bash +bc +flock +nftables +conntrack +luci-base
  PKGARCH:=all
endef

define Package/luci-app-timecontrol/description
  Per-client internet time control with instant disconnect (conntrack + TCP RST),
  daily quota, 22:00-06:00 style schedules and temporary allow helper tc-temp-allow.
  Supports IPv4/IPv6/CIDR/MAC targets so it works with static DHCP leases when
  clients use randomized private MAC addresses.
endef

define Build/Compile
endef

define Package/luci-app-timecontrol/install
	$(CP) ./files/* $(1)/
endef

$(eval $(call BuildPackage,luci-app-timecontrol))
