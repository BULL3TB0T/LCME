#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "MEOverlayPresenter.h"
#import "MEDebugLog.h"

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
    MELog(@"trigger: -[UIWindow makeKeyAndVisible] called on %@", self);
    [self me_makeKeyAndVisible]; // スワップ後はこの呼び出しが元の実装を指す
    dispatch_async(dispatch_get_main_queue(), ^{
        [MEOverlayPresenter presentOverlay];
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
        MELog(@"makeKeyAndVisible swizzle installed");
    } else {
        MELog(@"makeKeyAndVisible swizzle FAILED (originalMethod=%p swizzledMethod=%p)", originalMethod, swizzledMethod);
    }
}

/// 対象アプリの本体ウィンドウがまだ用意されていない起動直後は、presentOverlayが
/// 何もせず戻ってくることがある。他のトリガーが一切発火しないアプリでも
/// 取りこぼさないよう、数秒間だけ短い間隔でリトライする安全策。
static void MEStartRetryTimer(void) {
    __block NSInteger attemptsRemaining = 20; // 0.5秒間隔 x 20回 = 最大10秒
    __block void (^retry)(void) = nil;
    void (^retryBlock)(void) = ^{
        MELog(@"trigger: retry timer tick (remaining=%ld)", (long)attemptsRemaining);
        [MEOverlayPresenter presentOverlay];
        attemptsRemaining--;
        if (attemptsRemaining > 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), retry);
        }
    };
    retry = retryBlock;
    dispatch_async(dispatch_get_main_queue(), retryBlock);
}

/// dylibロード時に自動実行される。オーバーレイの表示トリガーは複数用意し、
/// アプリ(ゲームエンジン)ごとの起動シーケンスの違いに耐性を持たせている。
///
/// 1. makeKeyAndVisibleのフック(実際に画面が表示された瞬間を捉える)
/// 2. UIApplicationDidFinishLaunchingNotification(標準的なUIKitアプリ向け)
/// 3. 起動時点で既にUIApplication.sharedApplicationが存在する場合の即時試行
///    (LiveContainerは複数アプリを同一プロセス内で動かすことがあり、その場合
///    上記の通知はホストプロセス自体の起動時にしか発火しない可能性があるため)
/// 4. 上記いずれのタイミングでもまだ利用可能なウィンドウが無かった場合に
///    備えた、数秒間の短い間隔でのリトライ(MEOverlayPresenter側も対象が
///    見つからない場合は何もせず戻るだけなので、安全に繰り返し試行できる)
__attribute__((constructor))
static void MEEntryPoint(void) {
    MELog(@"MEEntryPoint: constructor called");

    MESwizzleMakeKeyAndVisible();

    BOOL hasSharedApp = [UIApplication respondsToSelector:@selector(sharedApplication)] && UIApplication.sharedApplication != nil;
    MELog(@"MEEntryPoint: UIApplication.sharedApplication exists = %d", hasSharedApp);
    if (hasSharedApp) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MELog(@"trigger: immediate check (sharedApplication already existed)");
            [MEOverlayPresenter presentOverlay];
        });
    }

    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                        object:nil
                                                         queue:[NSOperationQueue mainQueue]
                                                    usingBlock:^(NSNotification * _Nonnull note) {
        MELog(@"trigger: UIApplicationDidFinishLaunchingNotification fired");
        [MEOverlayPresenter presentOverlay];
    }];

    MEStartRetryTimer();
}
