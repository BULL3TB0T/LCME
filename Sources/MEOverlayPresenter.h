#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// オーバーレイパネルを対象アプリの画面に載せる役割。
/// 独立したUIWindowは作らず、対象アプリの既存のkeyWindowのrootViewControllerに
/// 子ViewControllerとして追加する(Scene対応/非対応の判定に左右されないため)。
@interface MEOverlayPresenter : NSObject

/// 利用可能なkeyWindowが見つかった時点でオーバーレイを追加する。
/// keyWindowがまだ無い場合は何もせずに戻るので、呼び出し側で複数回リトライしてよい。
/// 一度追加に成功した後の呼び出しは何もしない(冪等)。
+ (void)presentOverlay;

@end

NS_ASSUME_NONNULL_END
