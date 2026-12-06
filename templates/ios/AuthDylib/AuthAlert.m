//
//  AuthAlert.m
//  AuthDylib - 不中断宿主生命周期的授权遮罩
//

#import "AuthAlert.h"

typedef NS_ENUM(NSInteger, AuthAlertVisualState) {
    AuthAlertVisualStateInput,
    AuthAlertVisualStateResult
};

@interface AuthAlertViewController : UIViewController

@property (nonatomic, copy) void (^onInputSubmit)(NSString *cardKey);
@property (nonatomic, copy) void (^onPrimaryAction)(void);
@property (nonatomic, copy) void (^onSecondaryAction)(void);
@property (nonatomic, assign) AuthAlertVisualState visualState;
@property (nonatomic, assign) BOOL busy;

- (void)configureInputWithTitle:(NSString *)title
                        message:(NSString *)message
                    placeholder:(NSString *)placeholder
                     primaryTitle:(NSString *)primaryTitle
                   onInputSubmit:(void (^)(NSString *cardKey))onInputSubmit;

- (void)configureResultWithTitle:(NSString *)title
                         message:(NSString *)message
                    primaryTitle:(NSString *)primaryTitle
                  primaryAction:(void (^)(void))primaryAction
                  secondaryTitle:(NSString *)secondaryTitle
                 secondaryAction:(void (^)(void))secondaryAction;

@end

@interface AuthAlertViewController () <UITextFieldDelegate>

@property (nonatomic, strong) UIVisualEffectView *panelView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *messageLabel;
@property (nonatomic, strong) UITextField *textField;
@property (nonatomic, strong) UIButton *primaryButton;
@property (nonatomic, strong) UIButton *secondaryButton;
@property (nonatomic, strong) NSLayoutConstraint *panelCenterYConstraint;
@property (nonatomic, copy) NSString *primaryButtonTitle;

@end

@implementation AuthAlertViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.46];
    self.view.accessibilityViewIsModal = YES;
    self.visualState = AuthAlertVisualStateResult;

    UIBlurEffect *effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleLight];
    self.panelView = [[UIVisualEffectView alloc] initWithEffect:effect];
    self.panelView.translatesAutoresizingMaskIntoConstraints = NO;
    self.panelView.layer.cornerRadius = 14.0;
    self.panelView.layer.masksToBounds = YES;
    self.panelView.contentView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.94];
    self.panelView.contentView.userInteractionEnabled = YES;
    [self.view addSubview:self.panelView];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 14.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.panelView.contentView addSubview:stack];

    self.titleLabel = [[UILabel alloc] init];
    self.titleLabel.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightSemibold];
    self.titleLabel.textColor = [UIColor colorWithWhite:0.08 alpha:1.0];
    self.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.titleLabel.numberOfLines = 0;

    self.messageLabel = [[UILabel alloc] init];
    self.messageLabel.font = [UIFont systemFontOfSize:14.0];
    self.messageLabel.textColor = [UIColor colorWithWhite:0.32 alpha:1.0];
    self.messageLabel.textAlignment = NSTextAlignmentCenter;
    self.messageLabel.numberOfLines = 0;

    self.textField = [[UITextField alloc] init];
    self.textField.delegate = self;
    self.textField.borderStyle = UITextBorderStyleRoundedRect;
    self.textField.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1.0];
    self.textField.font = [UIFont systemFontOfSize:16.0];
    self.textField.textColor = [UIColor blackColor];
    self.textField.tintColor = [UIColor systemBlueColor];
    self.textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.textField.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    self.textField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.textField.returnKeyType = UIReturnKeyDone;
    [self.textField addTarget:self
                       action:@selector(textFieldChanged:)
             forControlEvents:UIControlEventEditingChanged];
    [self.textField.heightAnchor constraintEqualToConstant:44.0].active = YES;

    self.primaryButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.primaryButton.backgroundColor = [UIColor systemBlueColor];
    self.primaryButton.layer.cornerRadius = 8.0;
    self.primaryButton.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    self.primaryButton.titleLabel.textColor = [UIColor whiteColor];
    self.primaryButton.tintColor = [UIColor whiteColor];
    [self.primaryButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [self.primaryButton setTitleColor:[UIColor whiteColor] forState:UIControlStateHighlighted];
    [self.primaryButton setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.88]
                             forState:UIControlStateDisabled];
    [self.primaryButton addTarget:self
                           action:@selector(primaryButtonTapped:)
                 forControlEvents:UIControlEventTouchUpInside];
    [self.primaryButton.heightAnchor constraintEqualToConstant:46.0].active = YES;

    self.secondaryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.secondaryButton.titleLabel.font = [UIFont systemFontOfSize:15.0];
    [self.secondaryButton setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    [self.secondaryButton addTarget:self
                             action:@selector(secondaryButtonTapped:)
                   forControlEvents:UIControlEventTouchUpInside];
    [self.secondaryButton.heightAnchor constraintEqualToConstant:38.0].active = YES;

    [stack addArrangedSubview:self.titleLabel];
    [stack addArrangedSubview:self.messageLabel];
    [stack addArrangedSubview:self.textField];
    [stack addArrangedSubview:self.primaryButton];
    [stack addArrangedSubview:self.secondaryButton];

    UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
    self.panelCenterYConstraint = [self.panelView.centerYAnchor constraintEqualToAnchor:safeArea.centerYAnchor];
    NSLayoutConstraint *panelWidth = [self.panelView.widthAnchor constraintEqualToAnchor:safeArea.widthAnchor
                                                                           multiplier:0.86];
    panelWidth.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [self.panelView.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        self.panelCenterYConstraint,
        [self.panelView.leadingAnchor constraintGreaterThanOrEqualToAnchor:safeArea.leadingAnchor constant:24.0],
        [self.panelView.trailingAnchor constraintLessThanOrEqualToAnchor:safeArea.trailingAnchor constant:-24.0],
        [self.panelView.widthAnchor constraintLessThanOrEqualToConstant:340.0],
        panelWidth,
        [stack.leadingAnchor constraintEqualToAnchor:self.panelView.contentView.leadingAnchor constant:20.0],
        [stack.trailingAnchor constraintEqualToAnchor:self.panelView.contentView.trailingAnchor constant:-20.0],
        [stack.topAnchor constraintEqualToAnchor:self.panelView.contentView.topAnchor constant:20.0],
        [stack.bottomAnchor constraintEqualToAnchor:self.panelView.contentView.bottomAnchor constant:-16.0]
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillChangeFrame:)
                                                 name:UIKeyboardWillChangeFrameNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillHide:)
                                                 name:UIKeyboardWillHideNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, self.titleLabel);
    if (self.visualState == AuthAlertVisualStateInput && !self.busy) {
        [self.textField becomeFirstResponder];
    }
}

- (void)configureInputWithTitle:(NSString *)title
                        message:(NSString *)message
                    placeholder:(NSString *)placeholder
                     primaryTitle:(NSString *)primaryTitle
                   onInputSubmit:(void (^)(NSString *cardKey))onInputSubmit {
    [self loadViewIfNeeded];
    self.visualState = AuthAlertVisualStateInput;
    self.busy = NO;
    self.onInputSubmit = onInputSubmit;
    self.onPrimaryAction = nil;
    self.onSecondaryAction = nil;
    self.primaryButtonTitle = primaryTitle.length > 0 ? primaryTitle : @"验证";

    self.titleLabel.text = title.length > 0 ? title : @"授权验证";
    self.messageLabel.text = message;
    self.messageLabel.hidden = message.length == 0;
    self.textField.hidden = NO;
    self.textField.enabled = YES;
    self.textField.text = nil;
    self.textField.placeholder = placeholder.length > 0 ? placeholder : @"请输入卡密";
    self.primaryButton.enabled = YES;
    self.primaryButton.alpha = 1.0;
    [self.primaryButton setTitle:self.primaryButtonTitle forState:UIControlStateNormal];
    self.primaryButton.titleLabel.textColor = [UIColor whiteColor];
    self.secondaryButton.hidden = YES;

    if (self.isViewLoaded && self.view.window) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self.textField becomeFirstResponder];
        });
    }
}

- (void)configureResultWithTitle:(NSString *)title
                         message:(NSString *)message
                    primaryTitle:(NSString *)primaryTitle
                  primaryAction:(void (^)(void))primaryAction
                   secondaryTitle:(NSString *)secondaryTitle
                 secondaryAction:(void (^)(void))secondaryAction {
    [self loadViewIfNeeded];
    self.visualState = AuthAlertVisualStateResult;
    self.busy = NO;
    self.onInputSubmit = nil;
    self.onPrimaryAction = primaryAction;
    self.onSecondaryAction = secondaryAction;
    self.primaryButtonTitle = primaryTitle.length > 0 ? primaryTitle : @"确定";

    [self.view endEditing:YES];
    self.titleLabel.text = title;
    self.messageLabel.text = message;
    self.messageLabel.hidden = message.length == 0;
    self.textField.hidden = YES;
    self.primaryButton.enabled = YES;
    self.primaryButton.alpha = 1.0;
    [self.primaryButton setTitle:self.primaryButtonTitle forState:UIControlStateNormal];
    self.secondaryButton.hidden = secondaryTitle.length == 0;
    [self.secondaryButton setTitle:secondaryTitle forState:UIControlStateNormal];
}

- (void)setBusy:(BOOL)busy {
    _busy = busy;
    self.textField.enabled = !busy;
    self.primaryButton.enabled = !busy;
    self.primaryButton.alpha = self.primaryButton.enabled ? 1.0 : 0.55;
    [self.primaryButton setTitle:busy ? @"验证中..." : self.primaryButtonTitle
                        forState:UIControlStateNormal];
    self.primaryButton.titleLabel.textColor = [UIColor whiteColor];
}

- (void)textFieldChanged:(UITextField *)textField {
    if (self.busy) return;
    self.primaryButton.enabled = YES;
    self.primaryButton.alpha = 1.0;
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self primaryButtonTapped:nil];
    return YES;
}

- (void)primaryButtonTapped:(UIButton *)sender {
    if (self.busy) return;

    if (self.visualState == AuthAlertVisualStateResult) {
        if (self.onPrimaryAction) self.onPrimaryAction();
        return;
    }

    NSString *cardKey = [self.textField.text stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (cardKey.length == 0) {
        [self.textField becomeFirstResponder];
        return;
    }
    if (!self.onInputSubmit) return;

    self.busy = YES;
    self.onInputSubmit(cardKey);
}

- (void)secondaryButtonTapped:(UIButton *)sender {
    if (self.onSecondaryAction) self.onSecondaryAction();
}

- (void)keyboardWillChangeFrame:(NSNotification *)notification {
    CGRect keyboardFrame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect keyboardInView = [self.view convertRect:keyboardFrame fromView:nil];
    CGFloat overlap = CGRectGetMaxY(self.panelView.frame) - CGRectGetMinY(keyboardInView);
    self.panelCenterYConstraint.constant = overlap > 0 ? -MIN(overlap * 0.55, 150.0) : 0.0;

    NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    [UIView animateWithDuration:duration animations:^{
        [self.view layoutIfNeeded];
    }];
}

- (void)keyboardWillHide:(NSNotification *)notification {
    self.panelCenterYConstraint.constant = 0.0;
    NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    [UIView animateWithDuration:duration animations:^{
        [self.view layoutIfNeeded];
    }];
}

@end

@interface AuthAlert ()

@property (nonatomic, strong) AuthAlertViewController *currentController;

@end

@implementation AuthAlert

+ (instancetype)shared {
    static AuthAlert *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[AuthAlert alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _title = @"授权验证";
        _content = @"";
        _notice = @"";
        _placeholder = @"请输入卡密";
    }
    return self;
}

- (void)performOnMainThread:(dispatch_block_t)block {
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_async(dispatch_get_main_queue(), block);
    }
}

- (UIWindow *)applicationWindowForPresentation {
    UIWindow *fallback = nil;

    if (@available(iOS 13.0, *)) {
        for (UIScene *candidate in [UIApplication sharedApplication].connectedScenes) {
            if (![candidate isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *scene = (UIWindowScene *)candidate;
            if (scene.activationState != UISceneActivationStateForegroundActive) continue;

            for (UIWindow *window in scene.windows) {
                if (window.hidden) continue;
                if (window.isKeyWindow) return window;
                if (!fallback && window.windowLevel == UIWindowLevelNormal) fallback = window;
            }
        }
    }

    NSObject<UIApplicationDelegate> *appDelegate =
        (NSObject<UIApplicationDelegate> *)[UIApplication sharedApplication].delegate;
    SEL windowSelector = NSSelectorFromString(@"window");
    if (appDelegate && [appDelegate respondsToSelector:windowSelector]) {
        id delegateWindow = [appDelegate valueForKey:@"window"];
        if ([delegateWindow isKindOfClass:[UIWindow class]] &&
            !((UIWindow *)delegateWindow).hidden) {
            fallback = (UIWindow *)delegateWindow;
        }
    }
    return fallback;
}

- (UIViewController *)topViewControllerFrom:(UIViewController *)root {
    UIViewController *controller = root;
    while (controller) {
        if ([controller isKindOfClass:[UINavigationController class]]) {
            controller = ((UINavigationController *)controller).visibleViewController;
            continue;
        }
        if ([controller isKindOfClass:[UITabBarController class]]) {
            controller = ((UITabBarController *)controller).selectedViewController;
            continue;
        }
        if ([controller isKindOfClass:[UISplitViewController class]]) {
            controller = ((UISplitViewController *)controller).viewControllers.lastObject;
            continue;
        }
        UIViewController *presented = controller.presentedViewController;
        if (presented && presented != self.currentController && !presented.isBeingDismissed) {
            controller = presented;
            continue;
        }
        break;
    }
    return controller;
}

- (AuthAlertViewController *)ensureController {
    if (!self.currentController) {
        self.currentController = [[AuthAlertViewController alloc] init];
        self.currentController.modalPresentationStyle = UIModalPresentationOverFullScreen;
        self.currentController.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    }
    return self.currentController;
}

- (void)presentController:(AuthAlertViewController *)controller retryCount:(NSUInteger)retryCount {
    if (controller != self.currentController || controller.presentingViewController) return;

    UIWindow *window = [self applicationWindowForPresentation];
    UIViewController *presenter = window.rootViewController
        ? [self topViewControllerFrom:window.rootViewController]
        : nil;

    UIViewController *blockingPresentation = presenter.presentedViewController;
    BOOL presentationInProgress = blockingPresentation &&
        (blockingPresentation == self.currentController || blockingPresentation.isBeingDismissed);
    if (!presenter || presenter.isBeingDismissed || !presenter.view.window ||
        presentationInProgress) {
        if (retryCount < 60) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [self presentController:controller retryCount:retryCount + 1];
            });
        } else {
            NSLog(@"[AuthAlert] 未找到可展示授权遮罩的宿主控制器");
        }
        return;
    }

    [presenter presentViewController:controller animated:YES completion:^{
        if (controller != self.currentController) return;
        NSLog(@"[AuthAlert] 授权遮罩已显示");
    }];
}

- (void)presentControllerIfNeeded:(AuthAlertViewController *)controller {
    if (!controller.presentingViewController) {
        [self presentController:controller retryCount:0];
    }
}

- (void)showInputAlert {
    [self performOnMainThread:^{
        NSMutableString *message = [NSMutableString string];
        if (self.content.length > 0) [message appendString:self.content];
        if (self.notice.length > 0) {
            if (message.length > 0) [message appendString:@"\n\n"];
            [message appendFormat:@"公告：%@", self.notice];
        }

        AuthAlertViewController *controller = [self ensureController];
        __weak typeof(self) weakSelf = self;
        [controller configureInputWithTitle:self.title
                                    message:message
                                placeholder:self.placeholder
                                 primaryTitle:@"验证"
                               onInputSubmit:^(NSString *cardKey) {
            if (weakSelf.onVerify) weakSelf.onVerify(cardKey);
        }];
        [self presentControllerIfNeeded:controller];
    }];
}

- (void)showSuccessWithExpireDate:(NSString *)expireDate
                     activateDate:(NSString *)activateDate
                        totalDays:(NSInteger)totalDays
                       remainDays:(NSInteger)remainDays {
    [self showSuccessWithExpireDate:expireDate
                      activateDate:activateDate
                         totalDays:totalDays
                        remainDays:remainDays
                   allowSwitchCard:NO];
}

- (void)showSuccessWithExpireDate:(NSString *)expireDate
                     activateDate:(NSString *)activateDate
                        totalDays:(NSInteger)totalDays
                       remainDays:(NSInteger)remainDays
                  allowSwitchCard:(BOOL)allowSwitchCard {
    [self performOnMainThread:^{
        NSMutableString *message = [NSMutableString string];
        [message appendString:@"授权验证成功\n\n"];
        [message appendFormat:@"激活时间：%@\n", activateDate.length > 0 ? activateDate : @"--"];
        [message appendFormat:@"到期时间：%@\n", expireDate.length > 0 ? expireDate : @"永久"];
        [message appendFormat:@"授权天数：%ld 天\n", (long)totalDays];
        [message appendFormat:@"剩余天数：%ld 天", (long)remainDays];

        AuthAlertViewController *controller = [self ensureController];
        __weak typeof(self) weakSelf = self;
        [controller configureResultWithTitle:@"授权成功"
                                     message:message
                                primaryTitle:@"进入应用"
                              primaryAction:^{
            [weakSelf dismiss];
        }
                              secondaryTitle:allowSwitchCard ? @"更换卡密" : nil
                             secondaryAction:allowSwitchCard ? ^{
            [weakSelf showInputAlert];
        } : nil];
        [self presentControllerIfNeeded:controller];
    }];
}

- (void)showError:(NSString *)message {
    [self performOnMainThread:^{
        NSString *detail = [message stringByTrimmingCharactersInSet:
                            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (detail.length == 0) detail = @"未知错误";
        [self showResultWithTitle:@"验证失败"
                          message:detail
                     primaryTitle:@"重试"];
    }];
}

- (void)showCardError:(NSString *)message {
    [self performOnMainThread:^{
        NSString *detail = [message stringByTrimmingCharactersInSet:
                            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (detail.length == 0 || [detail isEqualToString:@"未知错误"]) {
            detail = @"卡密不存在或输入有误";
        }
        [self showResultWithTitle:@"卡密错误"
                          message:detail
                     primaryTitle:@"重试"];
    }];
}

- (void)showFrozenWithReason:(NSString *)reason {
    [self performOnMainThread:^{
        NSString *message = [NSString stringWithFormat:@"冻结原因：%@\n\n请使用新的卡密重新验证",
                             reason.length > 0 ? reason : @"无"];
        [self showResultWithTitle:@"授权已冻结"
                          message:message
                     primaryTitle:@"重新验证"];
    }];
}

- (void)showBannedWithReason:(NSString *)reason {
    [self performOnMainThread:^{
        NSString *message = [NSString stringWithFormat:@"封禁原因：%@\n\n请使用新的卡密重新验证",
                             reason.length > 0 ? reason : @"无"];
        [self showResultWithTitle:@"授权已封禁"
                          message:message
                     primaryTitle:@"重新验证"];
    }];
}

- (void)showExpired {
    [self performOnMainThread:^{
        [self showResultWithTitle:@"授权已过期"
                          message:@"当前授权已过期，请使用新的卡密重新验证"
                     primaryTitle:@"重新验证"];
    }];
}

- (void)showConfigError:(NSString *)message {
    [self performOnMainThread:^{
        NSString *detail = [message stringByTrimmingCharactersInSet:
                            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        [self showResultWithTitle:@"配置错误"
                          message:detail
                     primaryTitle:@"重新检测"];
    }];
}

- (void)showResultWithTitle:(NSString *)title
                    message:(NSString *)message
               primaryTitle:(NSString *)primaryTitle {
    AuthAlertViewController *controller = [self ensureController];
    __weak typeof(self) weakSelf = self;
    [controller configureResultWithTitle:title
                                 message:message
                            primaryTitle:primaryTitle
                          primaryAction:^{
        if ([title isEqualToString:@"配置错误"] && weakSelf.onRetry) {
            weakSelf.onRetry();
        } else {
            [weakSelf showInputAlert];
        }
    }
                          secondaryTitle:nil
                         secondaryAction:nil];
    [self presentControllerIfNeeded:controller];
}

- (void)dismiss {
    [self performOnMainThread:^{
        AuthAlertViewController *controller = self.currentController;
        if (!controller) return;
        self.currentController = nil;

        if (controller.presentingViewController && !controller.isBeingDismissed) {
            [controller dismissViewControllerAnimated:YES completion:^{
                NSLog(@"[AuthAlert] 授权遮罩已关闭");
            }];
        }
    }];
}

@end
