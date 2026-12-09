#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Maintains a single overlay in the visible application view hierarchy.
@interface MEOverlayPresenter : NSObject
/// Reconcile the overlay with the current host window and controller.
/// Safe to call repeatedly; UIKit mutations are performed on the main thread.
+ (void)presentOverlay;
@end

NS_ASSUME_NONNULL_END
