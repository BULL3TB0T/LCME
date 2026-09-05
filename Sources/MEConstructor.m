#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "MEOverlayWindow.h"

// -[UIWindow makeKeyAndVisible]をフックし、実際にウィンドウが可視化されたタイミングで
// オーバーレイを表示する。UIApplicationDidFinishLaunchingNotificationはUnity等の
// ゲームエンジンベースのアプリでは期待通りのタイミングで発火しないことがあるため、
// 「アプリが実際に画面を表示した瞬間」を捉えられるこちらの方が確実。
// 多くの定番tweakでも使われている手法で、他tweakの同種フックとも共存できる。
@interface UIWindow (MEOverlayTrigger)
- (void)me_makeKeyAndVisible;
@end

@implementation UIWindow (MEOverlayTrigger)

- (void)me_makeKeyAndVisible {
    [self me_makeKeyAndVisible]; // スワップ後はこの呼び出しが元の実装を指す
    dispatch_async(dispatch_get_main_queue(), ^{
        [MEOverlayWindow presentOverlay];
    });
}

@end

static void MESwizzleMakeKeyAndVisible(void) {
    Class cls = [UIWindow class];
    SEL originalSelector = @selector(makeKeyAndVisible);
    SEL swizzledSelector = @selector(me_makeKeyAndVisible);

    Method originalMethod = class_getInstanceMethod(cls, originalSelector);
    Method swizzledMethod = class_getInstanceMethod(cls, swizzledSelector);
    if (originalMethod && swizzledMethod) {
        method_exchangeImplementations(originalMethod, swizzledMethod);
    }
}

/// dylibロード時に自動実行される。オーバーレイの表示トリガーは複数用意し、
/// アプリ(ゲームエンジン)ごとの起動シーケンスの違いに耐性を持たせている。
///
/// 1. makeKeyAndVisibleのフック(最も確実。実際に画面が表示された瞬間を捉える)
/// 2. UIApplicationDidFinishLaunchingNotification(標準的なUIKitアプリ向け)
/// 3. 起動時点で既にUIApplication.sharedApplicationが存在する場合の即時表示
///    (LiveContainerは複数アプリを同一プロセス内で動かすことがあり、その場合
///    上記の通知はホストプロセス自体の起動時にしか発火しない可能性があるため)
__attribute__((constructor))
static void MEEntryPoint(void) {
    MESwizzleMakeKeyAndVisible();

    if ([UIApplication respondsToSelector:@selector(sharedApplication)] && UIApplication.sharedApplication != nil) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [MEOverlayWindow presentOverlay];
        });
    }

    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                        object:nil
                                                         queue:[NSOperationQueue mainQueue]
                                                    usingBlock:^(NSNotification * _Nonnull note) {
        [MEOverlayWindow presentOverlay];
    }];
}
