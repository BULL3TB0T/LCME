#import "MEOverlayWindow.h"
#import "MEOverlayViewController.h"

@implementation MEOverlayWindow

+ (void)presentOverlay {
    static MEOverlayWindow *window = nil;
    if (window) return; // 表示済み

    // UIApplicationSceneManifestを持つアプリ(Unity製アプリ等でよく見られる)では、
    // どのUIWindowSceneにも属さないUIWindow(initWithFrame:で生成したもの)は
    // 描画対象として扱われず、画面に出てこないことがある。接続済みのシーンを
    // 探し、あればそこに属する形でウィンドウを生成する。
    UIWindowScene *targetScene = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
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
        window = [[MEOverlayWindow alloc] initWithWindowScene:targetScene];
    } else if (UIApplication.sharedApplication.connectedScenes.count == 0) {
        // Scene非対応のクラシックなアプリ向けフォールバック。
        window = [[MEOverlayWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    } else {
        // Scene対応アプリだが、まだ利用可能なシーンがない(起動直後など)。
        // 他のトリガー(通知・makeKeyAndVisibleフック等)からの再呼び出しを待つ。
        return;
    }

    window.windowLevel = UIWindowLevelAlert + 1000;
    window.backgroundColor = [UIColor clearColor];
    window.rootViewController = [[MEOverlayViewController alloc] init];
    window.hidden = NO;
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
