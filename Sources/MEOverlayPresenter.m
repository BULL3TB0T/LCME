#import "MEOverlayPresenter.h"
#import "MEOverlayViewController.h"
#import "MEDebugLog.h"

@implementation MEOverlayPresenter

static MEOverlayViewController *MEOverlay;

+ (BOOL)isUsableWindow:(UIWindow *)window {
    if (window.hidden || window.alpha <= 0.01 || !window.rootViewController ||
        CGRectIsEmpty(window.bounds) || window.windowLevel != UIWindowLevelNormal) {
        return NO;
    }
    UIWindowScene *scene = window.windowScene;
    if (scene && scene.activationState != UISceneActivationStateForegroundActive &&
                 scene.activationState != UISceneActivationStateForegroundInactive) {
        return NO;
    }
    return YES;
}

+ (nullable UIWindow *)findHostWindow {
    UIApplication *app = UIApplication.sharedApplication;
    NSMutableOrderedSet<UIWindow *> *windows = [NSMutableOrderedSet orderedSet];
    for (UIScene *scene in app.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class] &&
            (scene.activationState == UISceneActivationStateForegroundActive ||
             scene.activationState == UISceneActivationStateForegroundInactive)) {
            [windows addObjectsFromArray:((UIWindowScene *)scene).windows];
        }
    }
    // Legacy applications and some container-hosted apps do not expose scenes.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [windows addObjectsFromArray:app.windows];
#pragma clang diagnostic pop

    UIWindow *best = nil;
    CGFloat bestArea = 0;
    for (UIWindow *window in windows) {
        if (![self isUsableWindow:window]) continue;
        if (window.isKeyWindow) return window;
        CGFloat area = CGRectGetWidth(window.bounds) * CGRectGetHeight(window.bounds);
        if (!best || area > bestArea || (area == bestArea && window == MEOverlay.viewIfLoaded.window)) {
            best = window;
            bestArea = area;
        }
    }
    return best;
}

+ (nullable UIViewController *)hostControllerInWindow:(UIWindow *)window {
    UIViewController *host = window.rootViewController;
    // A full-screen presented controller may hide or remove the root's view.
    // Do not move the overlay into an alert or its own selection sheet.
    while (host.presentedViewController) {
        UIViewController *next = host.presentedViewController;
        if (next == MEOverlay || next == MEOverlay.presentedViewController ||
            [next isKindOfClass:UIAlertController.class] || next.isBeingDismissed ||
            next.isBeingPresented) break;
        if (next.viewIfLoaded.window != window) break;
        UIModalPresentationStyle style = next.modalPresentationStyle;
        if (style != UIModalPresentationFullScreen &&
            style != UIModalPresentationOverFullScreen &&
            style != UIModalPresentationCurrentContext &&
            style != UIModalPresentationOverCurrentContext &&
            host.viewIfLoaded.window == window) break;
        host = next;
    }
    if (host.viewIfLoaded.window != window || host.viewIfLoaded.hidden) return nil;
    return host;
}

+ (void)presentOverlay {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self presentOverlay]; });
        return;
    }
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
    UIWindow *window = [self findHostWindow];
    if (!window) return;
    UIViewController *host = [self hostControllerInWindow:window];
    if (!host) return;
    UIView *hostView = host.viewIfLoaded;
    if (!hostView || CGRectIsEmpty(hostView.bounds)) return;
    // Do not interrupt our own modal UI while it is being used.
    if (MEOverlay.presentedViewController && MEOverlay.viewIfLoaded.window == window) return;

    if (!MEOverlay) MEOverlay = [[MEOverlayViewController alloc] init];
    UIView *overlayView = MEOverlay.view;
    BOOL needsAttach = MEOverlay.parentViewController != host || overlayView.superview != hostView;
    if (needsAttach) {
        [overlayView endEditing:YES];
        if (MEOverlay.parentViewController) {
            [MEOverlay willMoveToParentViewController:nil];
            [overlayView removeFromSuperview];
            [MEOverlay removeFromParentViewController];
        } else {
            [overlayView removeFromSuperview];
        }
        [host addChildViewController:MEOverlay];
        overlayView.frame = hostView.bounds;
        overlayView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [hostView addSubview:overlayView];
        [MEOverlay didMoveToParentViewController:host];
        MELog(@"presentOverlay: overlay attached to %@ (window=%@)", NSStringFromClass(host.class), window);
    } else if (!CGRectEqualToRect(overlayView.frame, hostView.bounds)) {
        overlayView.frame = hostView.bounds;
    }
    if (hostView.subviews.lastObject != overlayView) {
        [hostView bringSubviewToFront:overlayView];
    }
    if (needsAttach) {
        [overlayView setNeedsLayout];
        [overlayView layoutIfNeeded];
    }
}

@end
