export THEOS_DEVICE_IP =
THEOS_PACKAGE_DIR_NAME ?= .theos/packages
ifeq ($(THEOS_PACKAGE_SCHEME),rootless)
ARCHS = arm64
GitHubLegacySafariRedirect_ARCHS = arm64 arm64e
else
ARCHS = armv6 armv7 arm64
GitHubLegacySafariRedirect_ARCHS = armv6 armv7 arm64 arm64e
endif
TARGET = iphone:clang:9.3:4.0
THEOS_PLATFORM_DEB_COMPRESSION_TYPE = gzip
THEOS_PLATFORM_DEB_COMPRESSION_LEVEL = 6

ARMV6_SDK = $(CURDIR)/.theos/armv6/iPhoneOS9.3.sdk
ifneq ($(filter armv6,$(ARCHS)),)
$(shell if [ ! -f "$(ARMV6_SDK)/.ready" ]; then \
	rm -rf "$(ARMV6_SDK)" && mkdir -p "$(dir $(ARMV6_SDK))" && \
	cp -a "$(THEOS)/sdks/iPhoneOS9.3.sdk" "$(ARMV6_SDK)" && \
	mkdir -p "$(ARMV6_SDK)/VendorFrameworks" && \
	cp -a "$(THEOS)/vendor/lib/CydiaSubstrate.framework" "$(ARMV6_SDK)/VendorFrameworks/" && \
	find "$(ARMV6_SDK)" -name '*.tbd' -exec perl -pi -e 's/(?<=[\[ ])armv7(?=\s*[,\]])/armv6, armv7/g' {} + && \
	touch "$(ARMV6_SDK)/.ready"; \
fi)
endif

LEGACY_ARCH_TARGET = $(if $(filter arm64 arm64e,$(THEOS_CURRENT_ARCH)),-target $(THEOS_CURRENT_ARCH)-apple-ios5.0)
# iPhone OS 2 reserves r9 even though the 3.1 compiler target permits scratch use.
LEGACY_ARCH_CFLAGS = $(LEGACY_ARCH_TARGET) $(if $(filter armv6,$(THEOS_CURRENT_ARCH)),-isysroot $(ARMV6_SDK) -marm -ffixed-r9)
LEGACY_ARCH_LDFLAGS = $(LEGACY_ARCH_TARGET) $(if $(filter armv6,$(THEOS_CURRENT_ARCH)),-isysroot $(ARMV6_SDK) -F$(ARMV6_SDK)/VendorFrameworks)
# iPhone OS 2 and 3 need classic dyld binding. Link armv6 for 2.0 and armv7 for 3.0.
# Compiling still targets 3.1, the first release clang emits
# weak class references for; without them every class newer than the device stops the launch.
# Fortify and stack-protector helpers are left out of the 32-bit slices.
APP_IOS3_TARGET = $(if $(filter armv6 armv7,$(THEOS_CURRENT_ARCH)),-target $(THEOS_CURRENT_ARCH)-apple-ios3.1)
APP_IOS3_LDTARGET = $(if $(filter armv6 armv7,$(THEOS_CURRENT_ARCH)),-target $(THEOS_CURRENT_ARCH)-apple-ios$(if $(filter armv6,$(THEOS_CURRENT_ARCH)),2.0,3.0))
APP_IOS3_CFLAGS = $(if $(filter armv6 armv7,$(THEOS_CURRENT_ARCH)),-D_FORTIFY_SOURCE=0 -fno-stack-protector)
ASSOCIATION_CFLAGS = -include $(CURDIR)/Core/GHLegacyAssociation.h

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = GitHubLegacy

GitHubLegacy_FILES = Core/GHLegacyRuntime.m Core/GHLegacyDyldGlue.m Core/GHLegacyAssociation.m Core/GHLegacyiOS3.m Core/GHLegacyiOS2.m Core/GHLegacyRegex.m Core/GHLegacyBezierPath.m \
	App/main.m App/AppDelegate.m Core/GHLegacyStart.m \
	Core/GHTrendingClient.m \
	Controllers/ExploreViewController.m \
	Controllers/NotificationsViewController.m \
	Controllers/CommentComposeViewController.m \
	Controllers/ActionsRunsViewController.m \
	Controllers/ActionsRunDetailViewController.m Controllers/GHSidebarViewController.m \
	Controllers/RepoSearchViewController.m \
	Controllers/RepoOverviewViewController.m \
	Controllers/RepoDetailViewController.m \
	Controllers/ReleaseDetailViewController.m \
	Controllers/StarredReposViewController.m \
	Controllers/ProfileViewController.m \
	Controllers/CommitHistoryViewController.m \
	Controllers/CommitDetailViewController.m \
	Controllers/ReadmeViewController.m \
	Controllers/IssueListViewController.m \
	Cells/GHIssueCell.m \
	Controllers/IssueDetailViewController.m \
	Controllers/IssueTemplatePickerViewController.m \
	Controllers/NewIssueViewController.m \
	Controllers/GHFileBrowserViewController.m \
	Core/GHAttachmentUploader.m \
	Core/GHWebSession.m \
	Controllers/WebLoginViewController.m \
	Core/GHIssueTemplate.m \
	Core/GHYAMLParser.m \
	Controllers/PullRequestListViewController.m \
	Controllers/PullRequestDetailViewController.m \
	Cells/GHPullRequestCell.m \
	Controllers/ForkListViewController.m \
	Controllers/RepoFilesViewController.m \
	Core/GHAPIClient.m \
	Core/GHAuthManager.m \
	Core/GHDeviceLogin.m \
	Core/GHLoginSuccessView.m \
	Core/GHProfileHeaderView.m \
	Core/GHRepoHeaderView.m \
	Core/GHTimelineRenderer.m \
	Controllers/GHProfileBaseViewController.m \
	Cells/GHPinnedReposCell.m \
	Cells/GHContributionsCell.m \
	Core/GHMarkdownRenderer.m \
	Core/DownloadManager.m \
	Core/GHAppUpdater.m \
	Controllers/DownloadHistoryViewController.m \
	Controllers/SettingsViewController.m \
	Core/GHAvatarLoader.m Core/GHDiskCache.m Core/GHTwemojiURLProtocol.m Core/GHLegacySVGURLProtocol.m Core/GHListPager.m Core/GHEmojiShortcodes.m \
	Core/GHThemeManager.m \
	Core/GHIconRenderer.m \
	Core/GHCompat.m \
	Core/GHLegacyRefreshControl.m \
	Core/GHLegacyScopeBar.m \
	Core/GHFoundationCompat.m \
	Core/GHARCLite.m \
	Core/GHLegacyPolyfills.m \
	Core/GHJSONSerialization.m \
	Core/GHURLRouter.m \
	Controllers/ProfileRepoListViewController.m \
	Controllers/GHUserListViewController.m \
	Cells/GHStarredRepoCell.m \
	Cells/GHExploreFeedCell.m \
	Controllers/PublicProfileViewController.m \
	Controllers/TokenLoginViewController.m \
	Controllers/DeviceLoginViewController.m \
	Controllers/SignInOptionsViewController.m \
	Core/GHLocalization.m \
	Core/GHQRCode.m \
	Core/GHRecentRepos.m \
	Controllers/LanguageViewController.m \
	Controllers/GistViewControllers.m

GitHubLegacy_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
GitHubLegacy_CFLAGS = -fobjc-arc -fobjc-runtime=ios-5.0 -Iinclude -IApp -IControllers -ICells -ICore $(LEGACY_ARCH_CFLAGS) $(APP_IOS3_TARGET) $(APP_IOS3_CFLAGS) $(ASSOCIATION_CFLAGS)
GitHubLegacy_LDFLAGS = $(LEGACY_ARCH_LDFLAGS) $(APP_IOS3_LDTARGET)
# OS 2 exports SjLj unwinding and compiler helpers from libgcc_s, before libSystem.
ifeq ($(THEOS_CURRENT_ARCH),armv6)
GitHubLegacy_LDFLAGS += -lgcc_s.1
endif
Core/GHARCLite.m_CFLAGS = -fno-objc-arc
Core/GHLegacyPolyfills.m_CFLAGS = -fno-objc-arc
Core/GHLegacyRuntime.m_CFLAGS = -fno-objc-arc
Core/GHLegacyiOS3.m_CFLAGS = -fno-objc-arc
Core/GHLegacyiOS2.m_CFLAGS = -fno-objc-arc -Wno-deprecated-declarations
Core/GHLegacyRegex.m_CFLAGS = -fno-objc-arc
Core/GHLegacyBezierPath.m_CFLAGS = -fno-objc-arc
Core/GHLegacyAssociation.m_CFLAGS = -fno-objc-arc
ifneq ($(PACKAGE_FORMAT),ipa)
GitHubLegacy_CODESIGN_FLAGS = -SApp/entitlements.plist
endif

include $(THEOS_MAKE_PATH)/application.mk

TWEAK_NAME = GitHubLegacySafariRedirect
GitHubLegacySafariRedirect_FILES = Tweak/Tweak.xm Core/GHARCLite.m Core/GHLegacyAssociation.m Core/GHLegacyDyldGlue.m
GitHubLegacySafariRedirect_FRAMEWORKS = UIKit
GitHubLegacySafariRedirect_CFLAGS = -fobjc-arc -fobjc-runtime=ios-5.0 -DGH_ARCLITE_NO_BLOCK_IMPORT -DGH_DYLD_GLUE_DYLIB $(LEGACY_ARCH_CFLAGS) $(APP_IOS3_TARGET) $(APP_IOS3_CFLAGS) $(ASSOCIATION_CFLAGS)
GitHubLegacySafariRedirect_LDFLAGS = $(LEGACY_ARCH_LDFLAGS) $(APP_IOS3_LDTARGET)
include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 SpringBoard"

STAGED_APP  = $(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app
STAGED_INFO = $(STAGED_APP)/Info.plist
PACKAGE_PLIST = python3 "$(CURDIR)/scripts/package-plist.py"

after-stage::
ifneq ($(filter armv6,$(ARCHS)),)
	@python3 scripts/bind-armv6.py "$(STAGED_APP)/GitHubLegacy" $(if $(filter 1,$(IOS2_DIAGNOSTICS)),--diagnose)
	@$(TARGET_CODESIGN) $(if $(GitHubLegacy_CODESIGN_FLAGS),$(GitHubLegacy_CODESIGN_FLAGS),-S) "$(STAGED_APP)/GitHubLegacy"
endif
ifeq ($(THEOS_PACKAGE_SCHEME),rootless)
	@$(PACKAGE_PLIST) modern "$(STAGED_INFO)" "$(STAGED_INFO)" --version "$(THEOS_PACKAGE_BASE_VERSION)"
else
	@$(PACKAGE_PLIST) modern "$(STAGED_INFO)" "$(STAGED_APP)/Info-Modern.plist" --version "$(THEOS_PACKAGE_BASE_VERSION)"
	@$(PACKAGE_PLIST) legacy "$(STAGED_INFO)" "$(STAGED_INFO)" --version "$(THEOS_PACKAGE_BASE_VERSION)"
endif
	@find "$(THEOS_STAGING_DIR)" \( -name '.DS_Store' -o -name '._*' -o -name 'Thumbs.db' \) -delete 2>/dev/null || true
	@chmod -R go-w "$(STAGED_APP)"

ifeq ($(THEOS_PACKAGE_SCHEME),rootless)
# Rootless jailbreaks start at iOS 15 and install under /var/jb.
before-package:: $(THEOS_STAGING_DIR)/DEBIAN/control
	@sed -i -e 's/firmware (>= [0-9.]*)/firmware (>= 15.0)/' \
		-e 's|^Icon: file:///Applications/|Icon: file:///var/jb/Applications/|' \
		-e 's/for iOS 2.0+ devices/for iOS 15+ rootless jailbreaks/' \
		"$(THEOS_STAGING_DIR)/DEBIAN/control"
endif

IPA_APP = .theos/ipa/Payload/$(APPLICATION_NAME).app
IPA_BUNDLE_ID = com.githublegacy.ipa
IPA_OUTPUT_DIR ?= $(THEOS_PACKAGE_DIR)
IPA_FILENAME = $(APPLICATION_NAME)_$(THEOS_PACKAGE_BASE_VERSION).ipa

.PHONY: ipa
ipa: stage
	@rm -rf .theos/ipa && mkdir -p .theos/ipa/Payload
	@cp -a "$(STAGED_APP)" .theos/ipa/Payload/
# Separate bundle ID: installd refuses an IPA that shares its ID with the deb's
# /Applications copy ("system app upgrade is missing upgrade entitlement").
	@$(PACKAGE_PLIST) legacy "$(STAGED_INFO)" "$(IPA_APP)/Info.plist" --bundle-id "$(IPA_BUNDLE_ID)"
	@rm -f "$(IPA_APP)/Info-Modern.plist"
	@$(TARGET_CODESIGN) -S "$(IPA_APP)/$(APPLICATION_NAME)"
	@mkdir -p "$(IPA_OUTPUT_DIR)"
	@rm -f "$(IPA_OUTPUT_DIR)/$(IPA_FILENAME)"
	@cd .theos/ipa && zip -qr9 -X "$(abspath $(IPA_OUTPUT_DIR))/$(IPA_FILENAME)" Payload -x "*.DS_Store" "*__MACOSX*" "*/Icon-60*.png" "*/Icon-76*.png"
	@echo "[*] $(IPA_OUTPUT_DIR)/$(IPA_FILENAME)"
