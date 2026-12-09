#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN
@interface MEOverlayPresenter : NSObject
/// Attach or reconcile the overlay on the main thread.
+ (void)presentOverlay;
@end
NS_ASSUME_NONNULL_END
