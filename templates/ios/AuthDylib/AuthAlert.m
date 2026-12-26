//
//  AuthAlert.m
//  AuthDylib - 单实例授权遮罩
//

#import "AuthAlert.h"
#import <UIKit/UIKit.h>

@interface AuthOverlayView : UIView <UITextFieldDelegate>

@property (nonatomic, copy) void (^onSubmit)(NSString *cardKey);
@property (nonatomic, copy) NSString *buyURL;
@property (nonatomic, copy) void (^onUnbind)(NSString *cardKey);
@property (nonatomic, assign) BOOL showUnbind;

- (void)showLoadingWithTitle:(NSString *)title message:(NSString *)message;
- (void)showInputWithTitle:(NSString *)title
                   message:(NSString *)message
               placeholder:(NSString *)placeholder
                    notice:(NSString *)notice;
- (void)showSuccessWithExpireDate:(NSString *)expireDate;
- (void)showInputError:(NSString *)message;
- (void)showInputSuccess:(NSString *)message;
- (void)setBusy:(BOOL)busy;
- (void)showMessageWithTitle:(NSString *)title
                     message:(NSString *)message
                 buttonTitle:(NSString *)buttonTitle
                      action:(void (^)(void))action;
- (void)attachToWindow:(UIWindow *)window;

@end

@interface AuthOverlayView ()

@property (nonatomic, strong) UIView *panelView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *messageLabel;
@property (nonatomic, strong) UILabel *errorLabel;
@property (nonatomic, strong) UITextField *textField;
@property (nonatomic, strong) UIButton *primaryButton;
@property (nonatomic, strong) UIButton *buyButton;
@property (nonatomic, strong) UIButton *unbindButton;
@property (nonatomic, strong) NSLayoutConstraint *panelCenterYConstraint;
@property (nonatomic, strong) NSLayoutConstraint *textFieldHeightConstraint;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *windowConstraints;
@property (nonatomic, copy) void (^primaryAction)(void);
@property (nonatomic, assign) BOOL inputMode;
@property (nonatomic, assign) BOOL busy;

@end

@implementation AuthOverlayView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;

    self.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.42];
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.accessibilityViewIsModal = YES;
    self.userInteractionEnabled = YES;

    self.panelView = [[UIView alloc] init];
    self.panelView.translatesAutoresizingMaskIntoConstraints = NO;
    self.panelView.backgroundColor = [UIColor systemBackgroundColor];
    self.panelView.layer.cornerRadius = 12.0;
    self.panelView.layer.masksToBounds = YES;
    self.panelView.userInteractionEnabled = YES;
    [self addSubview:self.panelView];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 12.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.panelView addSubview:stack];

    self.titleLabel = [[UILabel alloc] init];
    self.titleLabel.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightSemibold];
    self.titleLabel.textColor = [UIColor labelColor];
    self.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.titleLabel.numberOfLines = 0;

    self.messageLabel = [[UILabel alloc] init];
    self.messageLabel.font = [UIFont systemFontOfSize:14.0];
    self.messageLabel.textColor = [UIColor secondaryLabelColor];
    self.messageLabel.textAlignment = NSTextAlignmentCenter;
    self.messageLabel.numberOfLines = 0;

    self.errorLabel = [[UILabel alloc] init];
    self.errorLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    self.errorLabel.textColor = [UIColor systemRedColor];
    self.errorLabel.textAlignment = NSTextAlignmentCenter;
    self.errorLabel.numberOfLines = 0;
    self.errorLabel.hidden = YES;

    self.textField = [[UITextField alloc] init];
    self.textField.delegate = self;
    self.textField.borderStyle = UITextBorderStyleRoundedRect;
    self.textField.backgroundColor = [UIColor secondarySystemBackgroundColor];
    self.textField.textColor = [UIColor labelColor];
    self.textField.tintColor = [UIColor systemBlueColor];
    self.textField.font = [UIFont systemFontOfSize:16.0];
    self.textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.textField.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    self.textField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.textField.spellCheckingType = UITextSpellCheckingTypeNo;
    self.textField.returnKeyType = UIReturnKeyDone;
    [self.textField addTarget:self
                       action:@selector(textFieldChanged:)
             forControlEvents:UIControlEventEditingChanged];
    self.textFieldHeightConstraint =
        [self.textField.heightAnchor constraintEqualToConstant:46.0];
    self.textFieldHeightConstraint.active = YES;

    self.primaryButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.primaryButton.backgroundColor = [UIColor systemBlueColor];
    self.primaryButton.userInteractionEnabled = YES;
    self.primaryButton.exclusiveTouch = YES;
    self.primaryButton.layer.cornerRadius = 8.0;
    self.primaryButton.titleLabel.font = [UIFont systemFontOfSize:16.0
                                                       weight:UIFontWeightSemibold];
    self.primaryButton.titleLabel.textColor = [UIColor whiteColor];
    [self.primaryButton setTitleColor:[UIColor whiteColor]
                             forState:UIControlStateNormal];
    [self.primaryButton setTitleColor:[UIColor whiteColor]
                             forState:UIControlStateHighlighted];
    [self.primaryButton setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.88]
                             forState:UIControlStateDisabled];
    [self.primaryButton addTarget:self
                           action:@selector(primaryButtonTapped:)
                 forControlEvents:UIControlEventTouchUpInside];
    [self.primaryButton addTarget:self
                           action:@selector(primaryButtonTouchDown:)
                 forControlEvents:UIControlEventTouchDown];
    [self.primaryButton addTarget:self
                           action:@selector(primaryButtonTouchEnded:)
                 forControlEvents:UIControlEventTouchUpInside |
                                  UIControlEventTouchUpOutside |
                                  UIControlEventTouchCancel];
    [self.primaryButton.heightAnchor constraintEqualToConstant:48.0].active = YES;

    self.buyButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.buyButton.backgroundColor = [UIColor secondarySystemBackgroundColor];
    self.buyButton.userInteractionEnabled = YES;
    self.buyButton.exclusiveTouch = YES;
    self.buyButton.layer.cornerRadius = 8.0;
    self.buyButton.layer.borderWidth = 1.0;
    self.buyButton.layer.borderColor = [UIColor systemBlueColor].CGColor;
    self.buyButton.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    [self.buyButton setTitleColor:[UIColor systemBlueColor]
                           forState:UIControlStateNormal];
    [self.buyButton setTitleColor:[UIColor systemBlueColor]
                           forState:UIControlStateHighlighted];
    [self.buyButton setTitle:@"购卡" forState:UIControlStateNormal];
    [self.buyButton addTarget:self
                        action:@selector(buyButtonTapped:)
              forControlEvents:UIControlEventTouchUpInside];
    [self.buyButton.heightAnchor constraintEqualToConstant:46.0].active = YES;
    self.buyButton.hidden = YES;

    self.unbindButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.unbindButton.backgroundColor = [UIColor secondarySystemBackgroundColor];
    self.unbindButton.userInteractionEnabled = YES;
    self.unbindButton.exclusiveTouch = YES;
    self.unbindButton.layer.cornerRadius = 8.0;
    self.unbindButton.layer.borderWidth = 1.0;
    self.unbindButton.layer.borderColor = [UIColor systemOrangeColor].CGColor;
    self.unbindButton.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    [self.unbindButton setTitleColor:[UIColor systemOrangeColor]
                            forState:UIControlStateNormal];
    [self.unbindButton setTitleColor:[UIColor systemOrangeColor]
                            forState:UIControlStateHighlighted];
    [self.unbindButton setTitle:@"解绑" forState:UIControlStateNormal];
    [self.unbindButton addTarget:self
                           action:@selector(unbindButtonTapped:)
                 forControlEvents:UIControlEventTouchUpInside];
    [self.unbindButton.heightAnchor constraintEqualToConstant:46.0].active = YES;
    self.unbindButton.hidden = YES;

    [stack addArrangedSubview:self.titleLabel];
    [stack addArrangedSubview:self.messageLabel];
    [stack addArrangedSubview:self.errorLabel];
    [stack addArrangedSubview:self.textField];
    [stack addArrangedSubview:self.primaryButton];
    [stack addArrangedSubview:self.unbindButton];
    [stack addArrangedSubview:self.buyButton];

    UILayoutGuide *safeArea = self.safeAreaLayoutGuide;
    self.panelCenterYConstraint =
        [self.panelView.centerYAnchor constraintEqualToAnchor:safeArea.centerYAnchor];
    NSLayoutConstraint *panelWidth =
        [self.panelView.widthAnchor constraintEqualToAnchor:safeArea.widthAnchor
                                                 multiplier:0.86];
    panelWidth.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [self.panelView.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        self.panelCenterYConstraint,
        [self.panelView.leadingAnchor constraintGreaterThanOrEqualToAnchor:safeArea.leadingAnchor
                                                                  constant:24.0],
        [self.panelView.trailingAnchor constraintLessThanOrEqualToAnchor:safeArea.trailingAnchor
                                                                 constant:-24.0],
        [self.panelView.widthAnchor constraintLessThanOrEqualToConstant:360.0],
        panelWidth,
        [stack.leadingAnchor constraintEqualToAnchor:self.panelView.leadingAnchor constant:20.0],
        [stack.trailingAnchor constraintEqualToAnchor:self.panelView.trailingAnchor constant:-20.0],
        [stack.topAnchor constraintEqualToAnchor:self.panelView.topAnchor constant:20.0],
        [stack.bottomAnchor constraintEqualToAnchor:self.panelView.bottomAnchor constant:-18.0]
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillChangeFrame:)
                                                 name:UIKeyboardWillChangeFrameNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillHide:)
                                                 name:UIKeyboardWillHideNotification
                                               object:nil];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)attachToWindow:(UIWindow *)window {
    if (!window) return;
    if (self.superview == window && self.windowConstraints.count > 0) return;

    [NSLayoutConstraint deactivateConstraints:self.windowConstraints ?: @[]];
    [self removeFromSuperview];
    [window addSubview:self];
    self.windowConstraints = @[
        [self.leadingAnchor constraintEqualToAnchor:window.leadingAnchor],
        [self.trailingAnchor constraintEqualToAnchor:window.trailingAnchor],
        [self.topAnchor constraintEqualToAnchor:window.topAnchor],
        [self.bottomAnchor constraintEqualToAnchor:window.bottomAnchor]
    ];
    [NSLayoutConstraint activateConstraints:self.windowConstraints];
    [window bringSubviewToFront:self];
}

- (NSString *)combinedMessage:(NSString *)message notice:(NSString *)notice {
    NSString *content = [message ?: @"" stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *noticeText = [notice ?: @"" stringByTrimmingCharactersInSet:
                            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (noticeText.length == 0) return content;
    if (content.length == 0) return [@"公告：" stringByAppendingString:noticeText];
    return [NSString stringWithFormat:@"%@\n\n公告：%@", content, noticeText];
}

- (void)showLoadingWithTitle:(NSString *)title message:(NSString *)message {
    self.inputMode = NO;
    self.busy = YES;
    self.primaryAction = nil;
    self.titleLabel.text = title.length > 0 ? title : @"授权验证";
    self.messageLabel.text = message;
    self.messageLabel.hidden = message.length == 0;
    self.errorLabel.hidden = YES;
    self.textField.hidden = YES;
    self.textFieldHeightConstraint.active = NO;
    self.primaryButton.hidden = YES;
    self.buyButton.hidden = YES;
}

- (void)showInputWithTitle:(NSString *)title
                   message:(NSString *)message
               placeholder:(NSString *)placeholder
                    notice:(NSString *)notice {
    self.inputMode = YES;
    self.busy = NO;
    self.primaryAction = nil;
    self.titleLabel.text = title.length > 0 ? title : @"授权验证";
    NSString *combined = [self combinedMessage:message notice:notice];
    self.messageLabel.text = combined;
    self.messageLabel.hidden = combined.length == 0;
    self.errorLabel.hidden = YES;
    self.textField.hidden = NO;
    self.textFieldHeightConstraint.active = YES;
    self.textField.enabled = YES;
    self.textField.text = nil;
    self.textField.placeholder = placeholder.length > 0 ? placeholder : @"请输入卡密";
    self.primaryButton.hidden = NO;
    self.primaryButton.enabled = YES;
    self.primaryButton.userInteractionEnabled = YES;
    self.primaryButton.alpha = 1.0;
    [self.primaryButton setTitle:@"验证" forState:UIControlStateNormal];
    self.primaryButton.titleLabel.textColor = [UIColor whiteColor];
    [self refreshActionButtons];
}

- (void)showSuccessWithExpireDate:(NSString *)expireDate {
    self.inputMode = NO;
    self.busy = NO;
    self.primaryAction = nil;
    self.titleLabel.text = @"授权成功";
    NSString *displayDate = [expireDate ?: @"" stringByTrimmingCharactersInSet:
                             [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    self.messageLabel.text = [NSString stringWithFormat:@"到期时间：%@",
                              displayDate.length > 0 ? displayDate : @"永久"];
    self.messageLabel.hidden = NO;
    self.errorLabel.hidden = YES;
    self.textField.hidden = YES;
    self.textFieldHeightConstraint.active = NO;
    self.primaryButton.hidden = YES;
    self.buyButton.hidden = YES;
    [self endEditing:YES];
}

- (void)refreshActionButtons {
    BOOL showBuy = self.inputMode
        && self.buyURL.length > 0;
    self.buyButton.hidden = !showBuy;
    BOOL showUnbind = self.inputMode
        && self.showUnbind;
    self.unbindButton.hidden = !showUnbind;
}

- (void)setBuyURL:(NSString *)buyURL {
    _buyURL = [buyURL copy];
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self refreshActionButtons];
        });
        return;
    }
    [self refreshActionButtons];
}

- (void)setShowUnbind:(BOOL)showUnbind {
    _showUnbind = showUnbind;
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self refreshActionButtons];
        });
        return;
    }
    [self refreshActionButtons];
}

- (void)buyButtonTapped:(UIButton *)sender {
    NSString *urlText = [self.buyURL stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSURL *url = urlText.length > 0 ? [NSURL URLWithString:urlText] : nil;
    NSString *scheme = url.scheme.lowercaseString;
    if (!url || !( [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"] )) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    });
}

- (void)unbindButtonTapped:(UIButton *)sender {
    if (self.busy) return;

    NSString *cardKey = [self.textField.text stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (cardKey.length == 0) {
        self.errorLabel.text = @"请输入卡密";
        self.errorLabel.textColor = [UIColor systemRedColor];
        self.errorLabel.hidden = NO;
        [self.textField becomeFirstResponder];
        return;
    }

    if (!self.onUnbind) {
        self.errorLabel.text = @"授权尚未初始化，请重新打开应用";
        self.errorLabel.textColor = [UIColor systemRedColor];
        self.errorLabel.hidden = NO;
        return;
    }

    self.errorLabel.hidden = YES;
    [self setBusy:YES];
    self.onUnbind(cardKey);
}

- (void)showInputError:(NSString *)message {
    self.inputMode = YES;
    self.busy = NO;
    self.errorLabel.text = message.length > 0 ? message : @"验证失败，请重试";
    self.errorLabel.hidden = NO;
    self.textField.enabled = YES;
    self.primaryButton.hidden = NO;
    self.primaryButton.enabled = YES;
    self.primaryButton.userInteractionEnabled = YES;
    self.primaryButton.alpha = 1.0;
    [self.primaryButton setTitle:@"验证" forState:UIControlStateNormal];
    [self refreshActionButtons];
}

- (void)showInputSuccess:(NSString *)message {
    self.inputMode = YES;
    self.busy = NO;
    self.errorLabel.text = message.length > 0 ? message : @"解绑成功";
    self.errorLabel.textColor = [UIColor systemGreenColor];
    self.errorLabel.hidden = NO;
    self.textField.enabled = YES;
    self.primaryButton.hidden = NO;
    self.primaryButton.enabled = YES;
    self.primaryButton.userInteractionEnabled = YES;
    self.primaryButton.alpha = 1.0;
    [self.primaryButton setTitle:@"验证" forState:UIControlStateNormal];
    [self refreshActionButtons];
}

- (void)setBusy:(BOOL)busy {
    _busy = busy;
    self.textField.enabled = !busy;
    self.primaryButton.enabled = !busy;
    self.primaryButton.alpha = busy ? 0.62 : 1.0;
    [self.primaryButton setTitle:busy ? @"验证中..." : @"验证"
                        forState:UIControlStateNormal];
    self.primaryButton.titleLabel.textColor = [UIColor whiteColor];
    self.unbindButton.enabled = !busy;
    self.unbindButton.alpha = busy ? 0.62 : 1.0;
}

- (void)showMessageWithTitle:(NSString *)title
                     message:(NSString *)message
                 buttonTitle:(NSString *)buttonTitle
                      action:(void (^)(void))action {
    self.inputMode = NO;
    self.busy = NO;
    self.primaryAction = [action copy];
    self.titleLabel.text = title.length > 0 ? title : @"授权验证";
    self.messageLabel.text = message;
    self.messageLabel.hidden = message.length == 0;
    self.errorLabel.hidden = YES;
    self.textField.hidden = YES;
    self.textFieldHeightConstraint.active = NO;
    self.primaryButton.hidden = NO;
    self.buyButton.hidden = YES;
    self.primaryButton.enabled = YES;
    self.primaryButton.alpha = 1.0;
    [self.primaryButton setTitle:buttonTitle.length > 0 ? buttonTitle : @"重试"
                        forState:UIControlStateNormal];
    self.primaryButton.titleLabel.textColor = [UIColor whiteColor];
}

- (void)textFieldChanged:(UITextField *)textField {
    if (self.errorLabel.hidden) return;
    self.errorLabel.hidden = YES;
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self primaryButtonTapped:self.primaryButton];
    return YES;
}

- (void)primaryButtonTapped:(UIButton *)sender {
    if (self.busy) return;
    if (!self.inputMode) {
        if (self.primaryAction) self.primaryAction();
        return;
    }

    NSString *cardKey = [self.textField.text stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (cardKey.length == 0) {
        self.errorLabel.text = @"请输入卡密";
        self.errorLabel.hidden = NO;
        [self.textField becomeFirstResponder];
        return;
    }
    if (!self.onSubmit) {
        self.errorLabel.text = @"授权尚未初始化，请重新打开应用";
        self.errorLabel.hidden = NO;
        return;
    }

    self.errorLabel.hidden = YES;
    [self setBusy:YES];
    self.onSubmit(cardKey);
}

- (void)primaryButtonTouchDown:(UIButton *)sender {
    if (self.busy) return;
    sender.alpha = 0.72;
}

- (void)primaryButtonTouchEnded:(UIButton *)sender {
    sender.alpha = self.busy ? 0.62 : 1.0;
}

- (void)keyboardWillChangeFrame:(NSNotification *)notification {
    CGRect keyboardFrame =
        [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect keyboardInView = [self convertRect:keyboardFrame fromView:nil];
    [self layoutIfNeeded];
    CGFloat overlap = CGRectGetMaxY(self.panelView.frame) - CGRectGetMinY(keyboardInView) + 10.0;
    self.panelCenterYConstraint.constant = overlap > 0 ? -MIN(overlap, 150.0) : 0.0;

    NSTimeInterval duration =
        [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    [UIView animateWithDuration:duration animations:^{
        [self layoutIfNeeded];
    }];
}

- (void)keyboardWillHide:(NSNotification *)notification {
    self.panelCenterYConstraint.constant = 0.0;
    NSTimeInterval duration =
        [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    [UIView animateWithDuration:duration animations:^{
        [self layoutIfNeeded];
    }];
}

@end

@interface AuthAlert ()

@property (nonatomic, strong) AuthOverlayView *overlayView;
@property (nonatomic, assign) BOOL windowRetryScheduled;
@property (nonatomic, assign) BOOL observingWindowChanges;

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

- (UIWindow *)targetWindow {
    UIWindow *keyWindow = nil;
    UIWindow *fallbackWindow = nil;
    CGFloat fallbackLevel = -CGFLOAT_MAX;

    if (@available(iOS 13.0, *)) {
        for (UIScene *candidate in [UIApplication sharedApplication].connectedScenes) {
            if (![candidate isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *scene = (UIWindowScene *)candidate;
            if (scene.activationState != UISceneActivationStateForegroundActive &&
                scene.activationState != UISceneActivationStateForegroundInactive) {
                continue;
            }
            for (UIWindow *window in scene.windows) {
                if (window.hidden || window.alpha <= 0.01) continue;
                if (window.windowLevel > UIWindowLevelAlert + 1.0) continue;
                if ([NSStringFromClass(window.class) rangeOfString:@"Keyboard"
                                                           options:NSCaseInsensitiveSearch].location != NSNotFound) {
                    continue;
                }
                if (window.isKeyWindow) {
                    if (!keyWindow || window.windowLevel > keyWindow.windowLevel) {
                        keyWindow = window;
                    }
                } else if (window.windowLevel > fallbackLevel) {
                    fallbackWindow = window;
                    fallbackLevel = window.windowLevel;
                }
            }
        }
    }

    if (keyWindow) return keyWindow;
    if (fallbackWindow) return fallbackWindow;

    NSObject<UIApplicationDelegate> *delegate =
        (NSObject<UIApplicationDelegate> *)[UIApplication sharedApplication].delegate;
    SEL windowSelector = NSSelectorFromString(@"window");
    if (delegate && [delegate respondsToSelector:windowSelector]) {
        id appWindow = [delegate valueForKey:@"window"];
        if ([appWindow isKindOfClass:[UIWindow class]]) {
            UIWindow *window = (UIWindow *)appWindow;
            if (!window.hidden && window.alpha > 0.01) return window;
        }
    }
    return nil;
}

- (AuthOverlayView *)ensureOverlay {
    if (!self.overlayView) {
        self.overlayView = [[AuthOverlayView alloc] initWithFrame:CGRectZero];
        __weak typeof(self) weakSelf = self;
        self.overlayView.onSubmit = ^(NSString *cardKey) {
            if (weakSelf.onVerify) weakSelf.onVerify(cardKey);
        };
        self.overlayView.onUnbind = ^(NSString *cardKey) {
            if (weakSelf.onUnbind) weakSelf.onUnbind(cardKey);
        };
        self.overlayView.buyURL = self.buyURL;
        self.overlayView.showUnbind = self.showUnbind;
        if (!self.observingWindowChanges) {
            self.observingWindowChanges = YES;
            [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeKeyNotification
                                                              object:nil
                                                               queue:[NSOperationQueue mainQueue]
                                                          usingBlock:^(NSNotification *note) {
                [weakSelf attachOverlayIfPossible:0];
            }];
        }
    }
    return self.overlayView;
}

- (void)setBuyURL:(NSString *)buyURL {
    _buyURL = [buyURL copy];
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.overlayView.buyURL = strongSelf.buyURL;
        });
        return;
    }
    self.overlayView.buyURL = buyURL;
}

- (void)setShowUnbind:(BOOL)showUnbind {
    _showUnbind = showUnbind;
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.overlayView.showUnbind = strongSelf.showUnbind;
        });
        return;
    }
    self.overlayView.showUnbind = showUnbind;
}

- (void)attachOverlayIfPossible:(NSUInteger)retryCount {
    AuthOverlayView *overlay = self.overlayView;
    if (!overlay) return;

    UIWindow *window = [self targetWindow];
    if (window) {
        [overlay attachToWindow:window];
        if (window.isKeyWindow && overlay.inputMode && !overlay.busy) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [overlay.textField becomeFirstResponder];
            });
        }
        if (window.isKeyWindow) {
            self.windowRetryScheduled = NO;
            return;
        }
    }

    if (retryCount < 100 && !self.windowRetryScheduled) {
        self.windowRetryScheduled = YES;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            weakSelf.windowRetryScheduled = NO;
            [weakSelf attachOverlayIfPossible:retryCount + 1];
        });
    }
}

- (void)showLoadingWithTitle:(NSString *)title message:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        AuthOverlayView *overlay = [self ensureOverlay];
        [overlay showLoadingWithTitle:title message:message];
        [self attachOverlayIfPossible:0];
    });
}

- (void)showInputWithTitle:(NSString *)title
                   message:(NSString *)message
               placeholder:(NSString *)placeholder
                    notice:(NSString *)notice {
    dispatch_async(dispatch_get_main_queue(), ^{
        AuthOverlayView *overlay = [self ensureOverlay];
        [overlay showInputWithTitle:title
                            message:message
                        placeholder:placeholder
                             notice:notice];
        [self attachOverlayIfPossible:0];
    });
}

- (void)showSuccessWithExpireDate:(NSString *)expireDate {
    dispatch_async(dispatch_get_main_queue(), ^{
        AuthOverlayView *overlay = [self ensureOverlay];
        [overlay showSuccessWithExpireDate:expireDate];
        [self attachOverlayIfPossible:0];
    });
}

- (void)showInputError:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        AuthOverlayView *overlay = [self ensureOverlay];
        [overlay showInputError:message];
        [self attachOverlayIfPossible:0];
    });
}

- (void)showInputSuccess:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        AuthOverlayView *overlay = [self ensureOverlay];
        [overlay showInputSuccess:message];
        [self attachOverlayIfPossible:0];
    });
}

- (void)setBusy:(BOOL)busy {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.overlayView setBusy:busy];
    });
}

- (void)showBlockingMessageWithTitle:(NSString *)title
                             message:(NSString *)message
                         buttonTitle:(NSString *)buttonTitle
                              action:(void (^)(void))action {
    dispatch_async(dispatch_get_main_queue(), ^{
        AuthOverlayView *overlay = [self ensureOverlay];
        [overlay showMessageWithTitle:title
                              message:message
                          buttonTitle:buttonTitle
                               action:action];
        [self attachOverlayIfPossible:0];
    });
}

- (void)dismiss {
    dispatch_async(dispatch_get_main_queue(), ^{
        AuthOverlayView *overlay = self.overlayView;
        self.overlayView = nil;
        self.windowRetryScheduled = NO;
        self.onVerify = nil;
        self.onUnbind = nil;
        [overlay endEditing:YES];
        [NSLayoutConstraint deactivateConstraints:overlay.windowConstraints ?: @[]];
        [overlay removeFromSuperview];
    });
}

@end
