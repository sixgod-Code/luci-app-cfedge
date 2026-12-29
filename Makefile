include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-cfedge
PKG_VERSION:=1.0.0
PKG_RELEASE:=1
PKG_LICENSE:=MIT
PKG_MAINTAINER:=sixgod-Code

LUCI_TITLE:=LuCI support for CF Edge Preferred IP Optimizer (VPS + Workers)
LUCI_DEPENDS:=+luci-base +curl +rpcd
LUCI_PKGARCH:=all

define Package/$(PKG_NAME)/conffiles
/etc/config/cfedge
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
