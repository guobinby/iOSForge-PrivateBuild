from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class AuthFeedbackRegressionTests(unittest.TestCase):
    def test_alert_submits_without_dismissing_auth_overlay(self) -> None:
        source = (ROOT / "templates/ios/AuthDylib/AuthAlert.m").read_text(encoding="utf-8")
        handler = source.split(
            "- (void)primaryButtonTapped:",
            maxsplit=1,
        )[1].split("- (void)secondaryButtonTapped:", maxsplit=1)[0]

        self.assertIn("self.textField.text stringByTrimmingCharactersInSet", handler)
        self.assertIn("self.busy = YES", handler)
        self.assertIn("self.onInputSubmit(cardKey)", handler)
        self.assertNotIn("dismissViewControllerAnimated", handler)

    def test_primary_button_is_always_visible_and_clickable_in_input_state(self) -> None:
        source = (ROOT / "templates/ios/AuthDylib/AuthAlert.m").read_text(encoding="utf-8")
        implementation_start = source.index("@implementation AuthAlertViewController")
        input_config = source[
            source.index("- (void)configureInputWithTitle:", implementation_start):
            source.index("- (void)configureResultWithTitle:", implementation_start)
        ]
        text_changed = source[
            source.index("- (void)textFieldChanged:"):
            source.index("- (BOOL)textFieldShouldReturn:")
        ]
        handler = source[
            source.index("- (void)primaryButtonTapped:"):
            source.index("- (void)secondaryButtonTapped:")
        ]

        self.assertIn("UIButtonTypeCustom", source)
        self.assertIn("UIControlStateDisabled", source)
        self.assertIn("[self loadViewIfNeeded];", input_config)
        self.assertIn("self.primaryButton.enabled = YES", input_config)
        self.assertNotIn("self.primaryButton.enabled = textField.text.length > 0", text_changed)
        self.assertIn("cardKey.length == 0", handler)
        self.assertIn("becomeFirstResponder", handler)

    def test_jailbreak_alert_stays_visible_while_server_responds(self) -> None:
        source = (ROOT / "templates/ios/AuthDylib/AuthAlert.m").read_text(encoding="utf-8")

        self.assertIn("applicationWindowForPresentation", source)
        self.assertIn("presentControllerIfNeeded", source)
        self.assertIn("presentingViewController", source)
        self.assertNotIn("UIAlertController", source)
        self.assertNotIn("UIAlertAction", source)
        self.assertNotIn("dismissCurrentAlert", source)
        self.assertNotIn("retryCount == 20", source)
        self.assertNotIn("alertWindow", source)
        self.assertNotIn("makeKeyAndVisible", source)
        self.assertNotIn("UIWindowLevelAlert", source)
        self.assertNotIn("autoDismissGeneration", source)

    def test_verified_alert_switches_state_in_same_controller(self) -> None:
        source = (ROOT / "templates/ios/AuthDylib/AuthAlert.m").read_text(encoding="utf-8")
        success = source.rsplit(
            "- (void)showSuccessWithExpireDate:",
            maxsplit=1,
        )[1].split("- (void)showError:", maxsplit=1)[0]
        card_error = source.split(
            "- (void)showCardError:",
            maxsplit=1,
        )[1].split("- (void)showFrozenWithReason:", maxsplit=1)[0]

        self.assertIn("configureResultWithTitle", success)
        self.assertIn('primaryTitle:@"进入应用"', success)
        self.assertIn("showResultWithTitle", card_error)
        self.assertIn('primaryTitle:@"重试"', card_error)
        self.assertNotIn("dismissViewControllerAnimated", success)
        self.assertNotIn("dismissViewControllerAnimated", card_error)

    def test_device_id_is_stable_when_keychain_write_fails(self) -> None:
        source = (ROOT / "templates/ios/AuthDylib/DeviceInfo.m").read_text(encoding="utf-8")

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

    def test_auto_authorized_alert_allows_switching_card(self) -> None:
        manager = (ROOT / "templates/ios/AuthDylib/AuthManager.m").read_text(encoding="utf-8")
        alert_header = (ROOT / "templates/ios/AuthDylib/AuthAlert.h").read_text(encoding="utf-8")
        alert_source = (ROOT / "templates/ios/AuthDylib/AuthAlert.m").read_text(encoding="utf-8")

        check_status = manager[
            manager.index("- (void)checkStatus"):
            manager.index("- (void)showInput")
        ]
        verify_success = manager[
            manager.index("if (resp.success)"):
            manager.index("} else {", manager.index("if (resp.success)"))
        ]

        self.assertIn("[self showSuccess:resp]", check_status)
        self.assertNotIn("allowSwitchCard:YES", verify_success)
        self.assertIn("allowSwitchCard:(BOOL)allowSwitchCard", alert_header)
        self.assertIn('secondaryTitle:allowSwitchCard ? @"更换卡密" : nil', alert_source)
        self.assertIn("[weakSelf showInputAlert]", alert_source)
        self.assertIn("allowSwitchCard:YES", manager[
            manager.index("- (void)showSuccess:"):
            manager.index("- (void)startHB")
        ])


if __name__ == "__main__":
    unittest.main()
