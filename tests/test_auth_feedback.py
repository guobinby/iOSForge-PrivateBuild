from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]
AUTH_ROOT = ROOT / "templates/ios/AuthDylib"


class AuthFeedbackRegressionTests(unittest.TestCase):
    def read_auth(self, name: str) -> str:
        return (AUTH_ROOT / name).read_text(encoding="utf-8")

    def test_alert_uses_independent_overlay_without_old_success_page(self) -> None:
        header = self.read_auth("AuthAlert.h")
        source = self.read_auth("AuthAlert.m")

        self.assertIn("@interface AuthAlert", header)
        self.assertIn("showInputError:", header)
        self.assertIn("AuthOverlayView", source)
        self.assertNotIn("AuthAlertViewController", source)
        self.assertNotIn("UIViewController", source)
        self.assertNotIn("UIAlertController", source)
        self.assertNotIn("UIAlertAction", source)
        self.assertNotIn("进入应用", source)

    def test_input_button_is_visible_and_empty_card_is_rejected_inline(self) -> None:
        source = self.read_auth("AuthAlert.m")
        implementation = source.index("@implementation AuthOverlayView")
        show_input = source[
            source.index("- (void)showInputWithTitle:", implementation):
            source.index("- (void)showInputError:", implementation)
        ]
        handler = source[
            source.index("- (void)primaryButtonTapped:", implementation):
            source.index("- (void)keyboardWillChangeFrame:", implementation)
        ]

        self.assertIn("UIButtonTypeCustom", source)
        self.assertIn("UIControlStateDisabled", source)
        self.assertIn("self.primaryButton.hidden = NO", show_input)
        self.assertIn("self.primaryButton.enabled = YES", show_input)
        self.assertIn("self.primaryButton.userInteractionEnabled = YES", show_input)
        self.assertIn("cardKey.length == 0", handler)
        self.assertIn("self.errorLabel.text = @\"请输入卡密\"", handler)
        self.assertIn("becomeFirstResponder", handler)
        self.assertIn("self.onSubmit(cardKey)", handler)
        self.assertIn("授权尚未初始化，请重新打开应用", handler)
        self.assertNotIn("self.onSubmit = nil", source)

    def test_alert_is_attached_to_host_window_and_can_be_dismissed(self) -> None:
        source = self.read_auth("AuthAlert.m")

        self.assertIn("[window addSubview:self]", source)
        self.assertIn("[window bringSubviewToFront:self]", source)
        self.assertIn("[overlay removeFromSuperview]", source)

    def test_overlay_prefers_key_window_and_retries_until_touchable(self) -> None:
        source = self.read_auth("AuthAlert.m")
        target = source[
            source.index("- (UIWindow *)targetWindow"):
            source.index("- (AuthOverlayView *)ensureOverlay")
        ]
        attach = source[
            source.index("- (void)attachOverlayIfPossible:"):
            source.index(
                "- (void)showLoadingWithTitle:",
                source.index("- (void)attachOverlayIfPossible:"),
            )
        ]

        self.assertIn("UIWindow *keyWindow = nil", target)
        self.assertIn("if (keyWindow) return keyWindow", target)
        self.assertIn("if (window.isKeyWindow)", attach)
        self.assertIn("retryCount < 100", attach)
        self.assertIn("windowRetryScheduled", attach)
        self.assertIn("UIWindowDidBecomeKeyNotification", source)

    def test_first_verification_shows_expire_date_once(self) -> None:
        alert_header = self.read_auth("AuthAlert.h")
        alert = self.read_auth("AuthAlert.m")
        manager = self.read_auth("AuthManager.m")
        implementation = manager.index("@implementation AuthManager")
        verify = manager[
            manager.index("- (void)verify:", implementation):
            manager.index("- (void)cancelVerifyTimeout", implementation)
        ]
        success_method = manager[
            manager.index("- (void)showFirstVerificationSuccess:", implementation):
            manager.index("- (void)verify:", implementation)
        ]

        self.assertIn("showSuccessWithExpireDate:", alert_header)
        self.assertIn("到期时间：", alert)
        self.assertIn("[strongSelf showFirstVerificationSuccess:response.expireDate]", verify)
        self.assertIn("[AuthAlert shared] showSuccessWithExpireDate:expireDate", success_method)
        self.assertIn("2.0 * NSEC_PER_SEC", success_method)
        self.assertIn("[strongSelf completeAuthorization]", success_method)
        self.assertNotIn("[strongSelf completeAuthorization]", verify)

    def test_existing_api_contract_remains_unchanged(self) -> None:
        api_header = self.read_auth("AuthAPI.h")
        api_source = self.read_auth("AuthAPI.m")
        manager_header = self.read_auth("AuthManager.h")

        self.assertIn("/index.php/api/iosauth/getAppConfig", api_source)
        self.assertIn("/index.php/api/iosauth/checkAuth", api_source)
        self.assertIn("/index.php/api/iosauth/verify", api_source)
        self.assertIn("getAppConfig:", api_header)
        self.assertIn("checkAuthStatus:", api_header)
        self.assertIn("verifyCard:", api_header)
        self.assertIn("- (void)startAuth;", manager_header)

    def test_verified_card_dismisses_overlay_and_starts_heartbeat(self) -> None:
        manager = self.read_auth("AuthManager.m")
        implementation = manager.index("@implementation AuthManager")
        complete = manager[
            manager.index("- (void)completeAuthorization", implementation):
            manager.index("- (void)showFirstVerificationSuccess:", implementation)
        ]

        self.assertIn("[[AuthAlert shared] dismiss]", complete)
        self.assertIn("[self startHeartbeat]", complete)
        self.assertNotIn("showSuccess", complete)
        self.assertNotIn("进入应用", complete)

    def test_auto_authorized_state_skips_success_dialog(self) -> None:
        manager = self.read_auth("AuthManager.m")
        implementation = manager.index("@implementation AuthManager")
        check_status = manager[
            manager.index("- (void)checkStatusForGeneration:", implementation):
            manager.index("- (void)showStatusForResponse:", implementation)
        ]

        self.assertIn("if (response.authorized)", check_status)
        self.assertIn("[strongSelf enforceMemberStatusForGeneration:generation]", check_status)
        self.assertNotIn("showSuccess", check_status)
        self.assertNotIn("进入应用", check_status)

    def test_verified_launch_checks_silently_without_loading_overlay(self) -> None:
        manager = self.read_auth("AuthManager.m")
        implementation = manager.index("@implementation AuthManager")
        start = manager[
            manager.index("- (void)startAuthOnMainThread", implementation):
            manager.index("- (void)fetchConfigForGeneration:", implementation)
        ]
        check_status = manager[
            manager.index("- (void)checkStatusForGeneration:", implementation):
            manager.index("- (void)showStatusForResponse:", implementation)
        ]
        complete = manager[
            manager.index("- (void)completeAuthorization", implementation):
            manager.index("- (void)showFirstVerificationSuccess:", implementation)
        ]

        self.assertIn("AuthCompletedDefaultsKey", manager)
        self.assertIn("self.silentAuth = [self hasPersistedAuthorization]", start)
        self.assertIn("if (self.silentAuth)", start)
        self.assertIn("if (!self.silentAuth)", check_status)
        self.assertIn("[self persistAuthorization]", complete)

    def test_expired_authorization_terminates_host_in_all_auth_paths(self) -> None:
        manager = self.read_auth("AuthManager.m")
        api_header = self.read_auth("AuthAPI.h")
        api_source = self.read_auth("AuthAPI.m")
        implementation = manager.index("@implementation AuthManager")
        check_status = manager[
            manager.index("- (void)checkStatusForGeneration:", implementation):
            manager.index("- (void)showStatusForResponse:", implementation)
        ]
        verify = manager[
            manager.index("- (void)verify:", implementation):
            manager.index("- (void)cancelVerifyTimeout", implementation)
        ]
        heartbeat_start = manager.index("- (void)heartbeatCheck", implementation)
        heartbeat = manager[heartbeat_start:manager.index("@end", heartbeat_start)]
        termination = manager[
            manager.index("- (void)terminateForExpiry", implementation):
            manager.index("- (void)exitForExpiry", implementation)
        ]

        self.assertIn("#import <stdlib.h>", manager)
        self.assertIn("exit(0)", manager)
        self.assertIn("[strongSelf terminateForExpiry]", check_status)
        self.assertIn("[strongSelf terminateForExpiry]", verify)
        self.assertIn("[strongSelf terminateForExpiry]", heartbeat)
        self.assertIn("enforceMemberStatusForGeneration:generation", check_status)
        self.assertIn("scheduleExpiryCheckForTimestamp:response.expireTime", verify)
        self.assertIn("enforceMemberStatusForGeneration:generation", heartbeat)
        self.assertIn("[self clearPersistedAuthorization]", termination)
        self.assertIn("会员已到期，应用将退出", termination)
        self.assertIn("checkMemberStatus:", manager)
        self.assertIn("@property (nonatomic, assign) BOOL expired;", api_header)
        self.assertIn("@property (nonatomic, assign) NSInteger expireTime;", api_header)
        self.assertIn('resp.expired = [dataDict[@"expired"] boolValue];', api_source)
        self.assertIn('resp.expireTime = [dataDict[@"expire_time"] integerValue];', api_source)

    def test_buy_button_uses_admin_configured_url(self) -> None:
        api_header = self.read_auth("AuthAPI.h")
        api_source = self.read_auth("AuthAPI.m")
        alert_header = self.read_auth("AuthAlert.h")
        alert = self.read_auth("AuthAlert.m")
        manager = self.read_auth("AuthManager.m")

        self.assertIn("@property (nonatomic, copy) NSString *buyUrl;", api_header)
        self.assertIn('dataDict[@"buy_url"]', api_source)
        self.assertIn("@property (nonatomic, copy) NSString *buyURL;", alert_header)
        self.assertIn('setTitle:@"购卡"', alert)
        self.assertIn("buyButtonTapped:", alert)
        self.assertIn("openURL:url options:@{} completionHandler:nil", alert)
        self.assertIn("[AuthAlert shared].buyURL = config.buyUrl ?: @\"\";", manager)
        self.assertIn("[AuthAlert shared].buyURL = response.buyUrl ?: @\"\";", manager)
        # 未配置网址或非输入态时隐藏购卡按钮
        self.assertIn("self.buyButton.hidden = !showBuy;", alert)
        self.assertIn("BOOL showBuy = self.inputMode", alert)

    def test_unbind_button_is_controlled_by_admin_switch(self) -> None:
        api_header = self.read_auth("AuthAPI.h")
        api_source = self.read_auth("AuthAPI.m")
        alert_header = self.read_auth("AuthAlert.h")
        alert = self.read_auth("AuthAlert.m")
        manager = self.read_auth("AuthManager.m")

        self.assertIn("@property (nonatomic, assign) BOOL showUnbind;", api_header)
        self.assertIn('dataDict[@"show_unbind"]', api_source)
        self.assertIn("/index.php/api/iosauth/unbind", api_source)
        self.assertIn('setTitle:@"解绑"', alert)
        self.assertIn("unbindButtonTapped:", alert)
        self.assertIn("@property (nonatomic, assign) BOOL showUnbind;", alert_header)
        self.assertIn("@property (nonatomic, copy) void (^onUnbind)(NSString *cardKey);", alert_header)
        self.assertIn("self.unbindButton.hidden = !showUnbind;", alert)
        self.assertIn("BOOL showUnbind = self.inputMode", alert)
        self.assertIn("self.showUnbind;", alert)
        self.assertIn("[AuthAlert shared].showUnbind = config.showUnbind;", manager)
        self.assertIn("[AuthAlert shared].showUnbind = response.showUnbind;", manager)
        self.assertIn("[weakSelf unbind:cardKey];", manager)
        self.assertIn("[AuthAPI shared] unbindCard:", manager)
        self.assertIn("[strongSelf showInput];", manager)
        self.assertIn("showInputSuccess:", manager)

    def test_failed_card_keeps_overlay_open_and_shows_message(self) -> None:
        manager = self.read_auth("AuthManager.m")
        implementation = manager.index("@implementation AuthManager")
        verify = manager[
            manager.index("- (void)verify:", implementation):
            manager.index("- (void)cancelVerifyTimeout", implementation)
        ]

        self.assertIn("showInputError", verify)
        self.assertIn("if (response.success)", verify)
        self.assertIn("[strongSelf showFirstVerificationSuccess:response.expireDate]", verify)
        error_branch = verify[
            verify.index("if (error.length > 0)"):
            verify.index("if (!response)")
        ]
        self.assertIn("showInputError:error", error_branch)
        self.assertNotIn("dismiss", error_branch)

    def test_verify_generation_and_timeout_prevent_stale_callbacks(self) -> None:
        manager = self.read_auth("AuthManager.m")
        implementation = manager.index("@implementation AuthManager")
        verify = manager[
            manager.index("- (void)verify:", implementation):
            manager.index("- (void)cancelVerifyTimeout", implementation)
        ]

        self.assertIn("NSUInteger generation = ++self.verifyGeneration", verify)
        self.assertIn("generation != strongSelf.verifyGeneration", verify)
        self.assertIn("20 * NSEC_PER_SEC", verify)
        self.assertIn("dispatch_block_cancel", manager)

    def test_heartbeat_rechecks_authorization_and_stops_on_loss(self) -> None:
        manager = self.read_auth("AuthManager.m")
        implementation = manager.index("@implementation AuthManager")
        heartbeat_start = manager.index("- (void)heartbeatCheck", implementation)
        heartbeat = manager[
            heartbeat_start:
            manager.index("@end", heartbeat_start)
        ]

        self.assertIn("[strongSelf stopHeartbeat]", heartbeat)
        self.assertIn("[strongSelf showStatusForResponse:response]", heartbeat)
        self.assertIn("[strongSelf showInput]", heartbeat)

    def test_entry_point_uses_single_notification_based_start(self) -> None:
        source = self.read_auth("Main.m")

        self.assertIn("UIApplicationDidFinishLaunchingNotification", source)
        self.assertIn("UIApplicationDidBecomeActiveNotification", source)
        self.assertIn("dispatch_once", source)
        self.assertIn("[[AuthManager shared] startAuth]", source)
        self.assertNotIn("objc_copyClassList", source)
        self.assertNotIn("method_setImplementation", source)

    def test_device_id_is_stable_when_keychain_write_fails(self) -> None:
        source = self.read_auth("DeviceInfo.m")

        self.assertIn("kDefaultsUDIDKey", source)
        self.assertIn("stringForKey:kDefaultsUDIDKey", source)
        self.assertIn("saveDefaultsUDID", source)
        self.assertIn("getFileUDID", source)
        self.assertIn("saveFileUDID", source)
        self.assertIn("NSApplicationSupportDirectory", source)
        self.assertIn("SecItemUpdate", source)
        self.assertNotIn("SecItemDelete", source)
        self.assertIn("Keychain 保存失败", source)
        self.assertNotIn("[NSUUID UUID]", source)

    def test_build_workflows_accept_http_and_https_server_urls(self) -> None:
        build = (ROOT / ".github/workflows/build.yml").read_text(encoding="utf-8")
        inject = (ROOT / ".github/workflows/ipa-inject.yml").read_text(encoding="utf-8")
        allowed = "http://ios.m3a.cn|https://ios.m3a.cn) ;;"

        self.assertIn(allowed, build)
        self.assertIn(allowed, inject)
        self.assertIn("AUTH_SERVER_URL: ${{ inputs.server_url }}", inject)

    def test_encrypted_runtime_slots_stay_compatible_with_builder(self) -> None:
        runtime = self.read_auth("AuthRuntimeConfig.m")
        workflow = (ROOT / ".github/workflows/build.yml").read_text(encoding="utf-8")

        self.assertIn("__ENCRYPTED_URL_PLACEHOLDER_128B_", runtime)
        self.assertIn("__ENCRYPTED_KEY_PLACEHOLDER_128B_", runtime)
        self.assertIn("def encrypted_slot", workflow)


if __name__ == "__main__":
    unittest.main()
