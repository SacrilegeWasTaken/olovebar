#import <Foundation/Foundation.h>
#import "include/KeyboardWrapper.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>
#import <string.h>

@implementation KeyboardWrapper

+ (id)sharedClient {
    static id client = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSBundle *bundle = [NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/CoreBrightness.framework"];
        if ([bundle load]) {
            Class clientClass = NSClassFromString(@"KeyboardBrightnessClient");
            if (clientClass) {
                client = [[clientClass alloc] init];
            }
        }
    });
    return client;
}

static BOOL hasMethod(id client, SEL selector, const char *encoding) {
    if (![client respondsToSelector:selector]) return NO;
    Method method = class_getInstanceMethod(object_getClass(client), selector);
    const char *actual = method ? method_getTypeEncoding(method) : NULL;
    return actual && strcmp(actual, encoding) == 0;
}

+ (BOOL)getBrightness:(float *)brightness {
    id client = [self sharedClient];
    SEL getter = NSSelectorFromString(@"brightnessForKeyboard:");
    SEL setter = NSSelectorFromString(@"setBrightness:forKeyboard:");
    if (!hasMethod(client, getter, "f24@0:8Q16") || !hasMethod(client, setter, "B28@0:8f16Q20")) return NO;
    float value = ((float(*)(id, SEL, unsigned long long))objc_msgSend)(client, getter, 1);
    if (!isfinite(value) || value < 0.0f || value > 1.0f) return NO;
    *brightness = value;
    return YES;
}

+ (BOOL)setBrightness:(float)brightness {
    id client = [self sharedClient];
    SEL setter = NSSelectorFromString(@"setBrightness:forKeyboard:");
    if (!hasMethod(client, setter, "B28@0:8f16Q20")) return NO;
    return ((BOOL(*)(id, SEL, float, unsigned long long))objc_msgSend)(client, setter, brightness, 1);
}

@end
