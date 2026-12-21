#import <Foundation/Foundation.h>

@interface KeyboardWrapper : NSObject
/// Reads the current brightness when the system's keyboard service supports it.
+ (BOOL)getBrightness:(float * _Nonnull)brightness;
/// Returns whether the keyboard service accepted the requested brightness.
+ (BOOL)setBrightness:(float)brightness;
@end
