#import "MEOverlayPresenter.h"
#import "MEOverlayViewController.h"
#import "MEDebugLog.h"

@implementation MEOverlayPresenter

static MEOverlayViewController *MEOverlay;
static NSTimer *MEReattachTimer;

// UIApplication.windowsはiOS15で非推奨(代替はUIWindowScene.windows)だが、
// Scene対応/非対応どちらのアプリでも全シーン横断でキーウィンドウを取得できる
// 数少ない方法であり、Scene接続状況を自前で判定する必要がなくなる。
// 実際にiOS15+でも引き続き機能する(SatellaJailed等の他tweakでも同様の実績あり)。
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

+ (nullable UIWindow *)findHostWindow {
    NSArray<UIWindow *> *windows = UIApplication.sharedApplication.windows;
    for (UIWindow *window in windows) {
        if (window.isKeyWindow && window.rootViewController != nil) {
            return window;
        }
    }
    // keyWindowがまだ無くても、rootViewControllerを持つウィンドウがあれば拾う。
    for (UIWindow *window in windows) {
        if (window.rootViewController != nil) {
            return window;
        }
    }
    return nil;
}

// Prefer the original window lookup. If it points at a hidden startup
// window, prefer an available visible application window instead.
+ (nullable UIWindow *)currentHostWindow {
    UIWindow *original = [self findHostWindow];
    if (original && !original.hidden && original.alpha > 0) return original;
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window.rootViewController && !window.hidden && window.alpha > 0 && window.isKeyWindow) return window;
    }
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window.rootViewController && !window.hidden && window.alpha > 0 && window.windowLevel == UIWindowLevelNormal) return window;
    }
    return original;
}

+ (void)presentOverlay {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self presentOverlay]; });
        return;
    }
    UIWindow *hostWindow = [self currentHostWindow];
    if (!hostWindow) return;
    UIViewController *hostRootVC = hostWindow.rootViewController;
    if (!hostRootVC) return;

    // Preserve the original root attachment for startup. Only follow a
    // presented controller if its visible view replaces/covers the root.
    UIViewController *host = hostRootVC;
    if (MEOverlay.presentedViewController) return;
    while (host.presentedViewController) {
        UIViewController *next = host.presentedViewController;
        if (next == MEOverlay || [next isKindOfClass:UIAlertController.class] ||
            next.isBeingPresented || next.isBeingDismissed ||
            next.viewIfLoaded.window != hostWindow) break;
        if (host.viewIfLoaded.window != hostWindow ||
            next.modalPresentationStyle == UIModalPresentationFullScreen ||
            next.modalPresentationStyle == UIModalPresentationOverFullScreen) {
            host = next;
        } else {
            break;
        }
    }

    if (!MEOverlay) MEOverlay = [[MEOverlayViewController alloc] init];
    UIView *hostView = host.view;
    UIView *overlayView = MEOverlay.view;
    if (MEOverlay.parentViewController != host || overlayView.superview != hostView) {
        if (MEOverlay.parentViewController) {
            [MEOverlay willMoveToParentViewController:nil];
            [overlayView removeFromSuperview];
            [MEOverlay removeFromParentViewController];
        } else {
            [overlayView removeFromSuperview];
        }
        overlayView.frame = hostView.bounds;
        if (CGRectIsEmpty(overlayView.frame)) overlayView.frame = hostWindow.bounds;
        overlayView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [host addChildViewController:MEOverlay];
        [hostView addSubview:overlayView];
        [MEOverlay didMoveToParentViewController:host];
        MELog(@"presentOverlay: attached to %@ (window=%@)", NSStringFromClass(host.class), hostWindow);
    }

    // Start only after a successful initial attachment. Preserve the
    // constructor's original startup hook and retries.
    if (!MEReattachTimer) {
        MEReattachTimer = [NSTimer timerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
            [MEOverlayPresenter presentOverlay];
        }];
        [NSRunLoop.mainRunLoop addTimer:MEReattachTimer forMode:NSRunLoopCommonModes];
    }
}

#pragma clang diagnostic pop

@end
