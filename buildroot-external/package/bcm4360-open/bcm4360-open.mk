################################################################################
# BCM4360 open driver: external module built with FRIEND's own kernel tree.
################################################################################

BCM4360_OPEN_VERSION = 47191ae1b509a5a4ba28923556d1de7bd6be681f
BCM4360_OPEN_SITE = $(call github,xZinio,bcm4360,$(BCM4360_OPEN_VERSION))
BCM4360_OPEN_LICENSE = GPL-2.0 (see individual source notices)
BCM4360_OPEN_LICENSE_FILES = LICENSE
BCM4360_OPEN_MODULE_MAKE_OPTS = BCM4360_MODULES=bcm4360_open

define BCM4360_OPEN_CHECK_KERNEL_VERSION
	case "$(LINUX_VERSION_PROBED)" in 6.6.*) ;; *) echo "bcm4360-open requires a tested Linux 6.6 build" >&2; exit 1;; esac
endef
BCM4360_OPEN_PRE_BUILD_HOOKS += BCM4360_OPEN_CHECK_KERNEL_VERSION

$(eval $(kernel-module))
$(eval $(generic-package))
