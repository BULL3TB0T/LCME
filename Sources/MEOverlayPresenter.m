#import "MEOverlayPresenter.h"
#import "MEOverlayViewController.h"
#import "MEDebugLog.h"

@implementation MEOverlayPresenter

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

+ (void)presentOverlay {
    static BOOL presented = NO;
    if (presented) return;

    UIWindow *hostWindow = [self findHostWindow];
    MELog(@"presentOverlay: UIApplication.windows.count=%lu hostWindow=%@", (unsigned long)UIApplication.sharedApplication.windows.count, hostWindow);
    if (!hostWindow) {
        MELog(@"presentOverlay: no usable host window yet, deferring");
        return;
    }

    UIViewController *hostRootVC = hostWindow.rootViewController;
    MEOverlayViewController *overlayVC = [[MEOverlayViewController alloc] init];
    overlayVC.view.frame = hostWindow.bounds;
    overlayVC.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    [hostRootVC addChildViewController:overlayVC];
    [hostRootVC.view addSubview:overlayVC.view];
    [overlayVC didMoveToParentViewController:hostRootVC];

    presented = YES;
    MELog(@"presentOverlay: overlay attached to hostWindow's rootViewController (%@)", NSStringFromClass(hostRootVC.class));
}

#pragma clang diagnostic pop

@end
