#import <UIKit/UIKit.h>
#import "MEOverlayWindow.h"

/// dylibロード時に自動実行される。
///
/// LiveContainerは複数の対象アプリを同一プロセス内で動かす都合上、
/// UIApplicationDidFinishLaunchingNotificationは「LCというホストプロセス自体の起動」で
/// 一度しか発火しない可能性がある。既にLCが起動済みの状態へ後から読み込まれたtweakは
/// この通知を待っても二度と来ず、オーバーレイが出ないままになる。
/// そのためUIApplication.sharedApplicationが既に存在するかを確認し、存在するなら
/// 通知を待たずに即座に表示する。まだ存在しない場合(dylibがUIApplicationMainより
/// 先に読み込まれる、LCの初回起動時など)のみ従来通り通知を待つ。
__attribute__((constructor))
static void MEEntryPoint(void) {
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
