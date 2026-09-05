#import "MEOverlayWindow.h"
#import "MEOverlayViewController.h"
#import "MEDebugLog.h"

@implementation MEOverlayWindow

+ (void)presentOverlay {
    static MEOverlayWindow *window = nil;
    if (window) {
        MELog(@"presentOverlay: already presented, skipping");
        return;
    }

    // UIApplicationSceneManifestを持つアプリ(Unity製アプリ等でよく見られる)では、
    // どのUIWindowSceneにも属さないUIWindow(initWithFrame:で生成したもの)は
    // 描画対象として扱われず、画面に出てこないことがある。接続済みのシーンを
    // 探し、あればそこに属する形でウィンドウを生成する。
    NSArray<UIScene *> *connectedScenes = UIApplication.sharedApplication.connectedScenes.allObjects;
    MELog(@"presentOverlay: connectedScenes.count = %lu", (unsigned long)connectedScenes.count);
    for (UIScene *scene in connectedScenes) {
        MELog(@"presentOverlay:   scene class=%@ activationState=%ld", NSStringFromClass(scene.class), (long)scene.activationState);
    }

    UIWindowScene *targetScene = nil;
    for (UIScene *scene in connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        if (scene.activationState == UISceneActivationStateForegroundActive) {
            targetScene = (UIWindowScene *)scene;
            break;
        }
        if (!targetScene && scene.activationState == UISceneActivationStateForegroundInactive) {
            targetScene = (UIWindowScene *)scene; // フォアグラウンドアクティブが無ければ次点として保持
        }
    }

    if (targetScene) {
        MELog(@"presentOverlay: creating window with targetScene");
        window = [[MEOverlayWindow alloc] initWithWindowScene:targetScene];
    } else if (connectedScenes.count == 0) {
        // Scene非対応のクラシックなアプリ向けフォールバック。
        MELog(@"presentOverlay: no scenes at all, falling back to initWithFrame:");
        window = [[MEOverlayWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    } else {
        // Scene対応アプリだが、まだ利用可能なシーンがない(起動直後など)。
        // 他のトリガー(通知・makeKeyAndVisibleフック等)からの再呼び出しを待つ。
        MELog(@"presentOverlay: scenes exist but none usable yet, deferring");
        return;
    }

    window.windowLevel = UIWindowLevelAlert + 1000;
    window.backgroundColor = [UIColor clearColor];
    window.rootViewController = [[MEOverlayViewController alloc] init];
    window.hidden = NO;
    MELog(@"presentOverlay: window created and unhidden (isKeyWindow=%d frame=%@)", window.isKeyWindow, NSStringFromCGRect(window.frame));
}

// パネル・トグルボタン以外の領域へのタップは背後の対象アプリへ通過させる。
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hitView = [super hitTest:point withEvent:event];
    if (hitView == self.rootViewController.view) {
        return nil;
    }
    return hitView;
}

@end
