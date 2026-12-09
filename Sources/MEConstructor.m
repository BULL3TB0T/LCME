#import <UIKit/UIKit.h>
#import "MEOverlayPresenter.h"
#import "MEDebugLog.h"

// Keep checking the visible application window after startup. Engines may
// replace their window or controller long after their launch notification.
static NSTimer *MEOverlayTimer;

__attribute__((constructor))
static void MEEntryPoint(void) {
    MELog(@"MEEntryPoint: constructor called");
    dispatch_async(dispatch_get_main_queue(), ^{
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        NSArray<NSNotificationName> *names = @[
            UIApplicationDidFinishLaunchingNotification,
            UIApplicationDidBecomeActiveNotification,
            UIWindowDidBecomeKeyNotification,
            UIWindowDidBecomeVisibleNotification,
            UISceneDidActivateNotification
        ];
        for (NSNotificationName name in names) {
            [center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                           usingBlock:^(NSNotification *note) {
                // Let UIKit finish the window/controller transition first.
                dispatch_async(dispatch_get_main_queue(), ^{
                    [MEOverlayPresenter presentOverlay];
                });
            }];
        }
        if (!MEOverlayTimer) {
            MEOverlayTimer = [NSTimer timerWithTimeInterval:0.5 repeats:YES
                                                     block:^(NSTimer *timer) {
                [MEOverlayPresenter presentOverlay];
            }];
            [NSRunLoop.mainRunLoop addTimer:MEOverlayTimer forMode:NSRunLoopCommonModes];
        }
        [MEOverlayPresenter presentOverlay];
    });
}
