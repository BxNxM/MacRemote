#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// Retaining the monitor keeps it attached to the current desktop.
@interface MRVirtualMonitor : NSObject
@property(nonatomic, readonly) uint32_t displayID;
- (nullable instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height;
- (BOOL)resizeToWidth:(uint32_t)width height:(uint32_t)height;
@end
NS_ASSUME_NONNULL_END
