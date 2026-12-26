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
LEGACY_ARCH_CFLAGS = $(LEGACY_ARCH_TARGET) $(if $(filter armv6,$(THEOS_CURRENT_ARCH)),-isysroot $(ARMV6_SDK) -marm -ffixed-r9)
LEGACY_ARCH_LDFLAGS = $(LEGACY_ARCH_TARGET) $(if $(filter armv6,$(THEOS_CURRENT_ARCH)),-isysroot $(ARMV6_SDK) -F$(ARMV6_SDK)/VendorFrameworks)
APP_IOS3_TARGET = $(if $(filter armv6 armv7,$(THEOS_CURRENT_ARCH)),-target $(THEOS_CURRENT_ARCH)-apple-ios3.1)
APP_IOS3_LDTARGET = $(if $(filter armv6 armv7,$(THEOS_CURRENT_ARCH)),-target $(THEOS_CURRENT_ARCH)-apple-ios$(if $(filter armv6,$(THEOS_CURRENT_ARCH)),2.0,3.0))
APP_IOS3_CFLAGS = $(if $(filter armv6 armv7,$(THEOS_CURRENT_ARCH)),-D_FORTIFY_SOURCE=0 -fno-stack-protector)
ASSOCIATION_CFLAGS = -include $(CURDIR)/Core/Compat/GHLegacyAssociation.h

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = GitHubLegacy

GitHubLegacy_FILES = Core/Compat/GHLegacyRuntime.m Core/Compat/GHLegacyDyldGlue.m Core/Compat/GHLegacyAssociation.m Core/Compat/GHLegacyiOS3.m Core/Compat/GHLegacyiOS2.m Core/Compat/GHLegacyRegex.m Core/Compat/GHLegacyBezierPath.m \
	App/main.m App/AppDelegate.m Core/Compat/GHLegacyStart.m \
	Core/API/GHTrendingClient.m \
	Controllers/Main/ExploreViewController.m \
	Controllers/Actions/NotificationsViewController.m \
	Controllers/Issues/CommentComposeViewController.m \
	Controllers/Actions/ActionsRunsViewController.m \
	Controllers/Actions/ActionsRunDetailViewController.m Controllers/Main/GHSidebarViewController.m \
	Controllers/Repo/RepoSearchViewController.m \
	Controllers/Repo/RepoOverviewViewController.m \
	Controllers/Repo/RepoDetailViewController.m \
	Controllers/Repo/ReleaseDetailViewController.m \
	Controllers/Profile/StarredReposViewController.m \
	Controllers/Profile/ProfileViewController.m \
	Controllers/Repo/CommitHistoryViewController.m \
	Controllers/Repo/CommitDetailViewController.m \
	Controllers/Repo/ReadmeViewController.m \
	Controllers/Issues/IssueListViewController.m \
	Cells/GHIssueCell.m \
	Controllers/Issues/IssueDetailViewController.m \
	Controllers/Issues/IssueTemplatePickerViewController.m \
	Controllers/Issues/NewIssueViewController.m \
	Controllers/Repo/GHFileBrowserViewController.m \
	Core/API/GHAttachmentUploader.m \
	Core/Auth/GHWebSession.m \
	Controllers/Auth/WebLoginViewController.m \
	Core/API/GHIssueTemplate.m \
	Core/API/GHYAMLParser.m \
	Controllers/Issues/PullRequestListViewController.m \
	Controllers/Issues/PullRequestDetailViewController.m \
	Cells/GHPullRequestCell.m \
	Controllers/Repo/ForkListViewController.m \
	Controllers/Repo/RepoFilesViewController.m \
	Core/API/GHAPIClient.m \
	Core/Auth/GHAuthManager.m \
	Core/Auth/GHDeviceLogin.m \
	Core/UI/GHLoginSuccessView.m \
	Core/UI/GHProfileHeaderView.m \
	Core/UI/GHRepoHeaderView.m \
	Core/Rendering/GHTimelineRenderer.m \
	Controllers/Profile/GHProfileBaseViewController.m \
	Cells/GHPinnedReposCell.m \
	Cells/GHContributionsCell.m \
	Core/Rendering/GHMarkdownRenderer.m \
	Core/API/DownloadManager.m \
	Core/API/GHAppUpdater.m \
	Controllers/Settings/DownloadHistoryViewController.m \
	Controllers/Settings/SettingsViewController.m \
	Core/API/GHAvatarLoader.m Core/API/GHDiskCache.m Core/Rendering/GHTwemojiURLProtocol.m Core/Rendering/GHLegacySVGURLProtocol.m Core/API/GHListPager.m Core/Rendering/GHEmojiShortcodes.m \
	Core/UI/GHThemeManager.m \
	Core/UI/GHIconRenderer.m \
	Core/Compat/GHCompat.m \
	Core/UI/GHLegacyRefreshControl.m \
	Core/UI/GHLegacyScopeBar.m \
	Core/Compat/GHFoundationCompat.m \
	Core/Compat/GHARCLite.m \
	Core/Compat/GHLegacyPolyfills.m \
	Core/Compat/GHJSONSerialization.m \
	Core/Utils/GHURLRouter.m \
	Controllers/Profile/ProfileRepoListViewController.m \
	Controllers/Profile/GHUserListViewController.m \
	Cells/GHStarredRepoCell.m \
	Cells/GHExploreFeedCell.m \
	Controllers/Profile/PublicProfileViewController.m \
	Controllers/Auth/TokenLoginViewController.m \
	Controllers/Auth/DeviceLoginViewController.m \
	Controllers/Auth/SignInOptionsViewController.m \
	Core/Utils/GHLocalization.m \
	Core/Auth/GHQRCode.m \
	Core/API/GHRecentRepos.m \
	Controllers/Settings/LanguageViewController.m \
	Controllers/Profile/GistViewControllers.m

GitHubLegacy_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
GitHubLegacy_CFLAGS = -fobjc-arc -fobjc-runtime=ios-5.0 -Iinclude -IApp -IControllers -ICells -ICore -IControllers/Actions -IControllers/Auth -IControllers/Issues -IControllers/Main -IControllers/Profile -IControllers/Repo -IControllers/Settings -ICore/API -ICore/Auth -ICore/Compat -ICore/Rendering -ICore/UI -ICore/Utils $(LEGACY_ARCH_CFLAGS) $(APP_IOS3_TARGET) $(APP_IOS3_CFLAGS) $(ASSOCIATION_CFLAGS)
GitHubLegacy_LDFLAGS = $(LEGACY_ARCH_LDFLAGS) $(APP_IOS3_LDTARGET)
ifeq ($(THEOS_CURRENT_ARCH),armv6)
GitHubLegacy_LDFLAGS += -lgcc_s.1
endif
Core/Compat/GHARCLite.m_CFLAGS = -fno-objc-arc
Core/Compat/GHLegacyPolyfills.m_CFLAGS = -fno-objc-arc
Core/Compat/GHLegacyRuntime.m_CFLAGS = -fno-objc-arc
Core/Compat/GHLegacyiOS3.m_CFLAGS = -fno-objc-arc
Core/Compat/GHLegacyiOS2.m_CFLAGS = -fno-objc-arc -Wno-deprecated-declarations
Core/Compat/GHLegacyRegex.m_CFLAGS = -fno-objc-arc
Core/Compat/GHLegacyBezierPath.m_CFLAGS = -fno-objc-arc
Core/Compat/GHLegacyAssociation.m_CFLAGS = -fno-objc-arc
ifneq ($(PACKAGE_FORMAT),ipa)
GitHubLegacy_CODESIGN_FLAGS = -SApp/entitlements.plist
endif

include $(THEOS_MAKE_PATH)/application.mk

TWEAK_NAME = GitHubLegacySafariRedirect
GitHubLegacySafariRedirect_FILES = Tweak/Tweak.xm Core/Compat/GHARCLite.m Core/Compat/GHLegacyAssociation.m Core/Compat/GHLegacyDyldGlue.m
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
	@$(PACKAGE_PLIST) legacy "$(STAGED_INFO)" "$(IPA_APP)/Info.plist" --bundle-id "$(IPA_BUNDLE_ID)"
	@rm -f "$(IPA_APP)/Info-Modern.plist"
	@$(TARGET_CODESIGN) -S "$(IPA_APP)/$(APPLICATION_NAME)"
	@mkdir -p "$(IPA_OUTPUT_DIR)"
	@rm -f "$(IPA_OUTPUT_DIR)/$(IPA_FILENAME)"
	@cd .theos/ipa && zip -qr9 -X "$(abspath $(IPA_OUTPUT_DIR))/$(IPA_FILENAME)" Payload -x "*.DS_Store" "*__MACOSX*" "*/Icon-60*.png" "*/Icon-76*.png"
	@echo "[*] $(IPA_OUTPUT_DIR)/$(IPA_FILENAME)"
