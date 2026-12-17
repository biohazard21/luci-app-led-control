# SPDX-License-Identifier: MIT
include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-led-control
PKG_VERSION:=0.2.0
PKG_RELEASE:=1
PKG_LICENSE:=MIT
PKG_MAINTAINER:=

LUCI_TITLE:=LED-Control: LED modes, supported brightness presets and schedule
LUCI_DEPENDS:=+rpcd +rpcd-mod-file +jshn +luci-base
LUCI_PKGARCH:=all

define Package/luci-app-led-control/conffiles
/etc/config/led-control
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
