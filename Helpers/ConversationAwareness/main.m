#import <CoreAudio/CoreAudio.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <errno.h>
#import <stdint.h>
#import <stdio.h>
#import <stdlib.h>

static IMP checkedMethod(id receiver, SEL selector, const char *encoding) {
    if (!receiver) {
        return NULL;
    }
    Method method = class_getInstanceMethod(object_getClass(receiver), selector);
    if (!method || strcmp(method_getTypeEncoding(method), encoding) != 0) {
        return NULL;
    }
    return method_getImplementation(method);
}

static id objectValue(id receiver, SEL selector) {
    IMP implementation = checkedMethod(receiver, selector, "@16@0:8");
    return implementation ? ((id (*)(id, SEL))implementation)(receiver, selector) : nil;
}

static BOOL booleanValue(id receiver, SEL selector, BOOL *value) {
    IMP implementation = checkedMethod(receiver, selector, "B16@0:8");
    if (!implementation) {
        return NO;
    }
    *value = ((BOOL (*)(id, SEL))implementation)(receiver, selector);
    return YES;
}

static NSString *identifierValue(id receiver, SEL selector) {
    id value = objectValue(receiver, selector);
    if (![value isKindOfClass:NSString.class] || [value length] == 0 || [value length] > 512) {
        return nil;
    }
    return value;
}

static BOOL readProperty(AudioObjectID object, AudioObjectPropertySelector selector, UInt32 size, void *value) {
    AudioObjectPropertyAddress address = {selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    UInt32 actualSize = size;
    return AudioObjectHasProperty(object, &address)
        && AudioObjectGetPropertyData(object, &address, 0, NULL, &actualSize, value) == noErr
        && actualSize == size;
}

static NSString *activeDeviceUID(AudioDeviceID expected) {
    AudioDeviceID selected = kAudioObjectUnknown;
    UInt32 transport = 0;
    UInt32 alive = 0;
    if (!readProperty(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice, sizeof(selected), &selected)
        || selected != expected
        || !readProperty(expected, kAudioDevicePropertyTransportType, sizeof(transport), &transport)
        || transport != kAudioDeviceTransportTypeBluetooth
        || !readProperty(expected, kAudioDevicePropertyDeviceIsAlive, sizeof(alive), &alive)
        || alive == 0) {
        return nil;
    }

    CFStringRef uid = NULL;
    if (!readProperty(expected, kAudioDevicePropertyDeviceUID, sizeof(uid), &uid) || !uid) {
        return nil;
    }
    NSString *value = CFBridgingRelease(uid);
    return [value isKindOfClass:NSString.class] && value.length > 0 && value.length <= 512 ? value : nil;
}

static BOOL translatesToDevice(NSString *uid, AudioDeviceID expected) {
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyTranslateUIDToDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    CFStringRef qualifier = (__bridge CFStringRef)uid;
    AudioDeviceID result = kAudioObjectUnknown;
    UInt32 size = sizeof(result);
    return AudioObjectHasProperty(kAudioObjectSystemObject, &address)
        && AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, sizeof(qualifier), &qualifier, &size, &result) == noErr
        && size == sizeof(result)
        && result == expected;
}

static id boundOutput(id context, AudioDeviceID device, NSString *uid, NSString *expectedEndpointID, NSString **outputEndpointID) {
    if (![activeDeviceUID(device) isEqualToString:uid]) {
        return nil;
    }
    id endpoint = objectValue(context, sel_registerName("outputDevice"));
    NSString *beforeID = identifierValue(endpoint, sel_registerName("deviceID"));
    NSString *associatedUID = identifierValue(context, sel_registerName("associatedAudioDeviceID"));
    id currentEndpoint = objectValue(context, sel_registerName("outputDevice"));
    NSString *afterID = identifierValue(currentEndpoint, sel_registerName("deviceID"));
    if (!beforeID || ![beforeID isEqualToString:afterID]
        || (expectedEndpointID && ![beforeID isEqualToString:expectedEndpointID])
        || ![associatedUID isEqualToString:uid]
        || !translatesToDevice(associatedUID, device)
        || ![activeDeviceUID(device) isEqualToString:uid]) {
        return nil;
    }
    if (outputEndpointID) {
        *outputEndpointID = afterID;
    }
    return currentEndpoint;
}

static BOOL readState(id endpoint, BOOL *enabled) {
    BOOL supported = NO;
    return booleanValue(endpoint, sel_registerName("supportsConversationDetection"), &supported)
        && supported
        && booleanValue(endpoint, sel_registerName("isConversationDetectionEnabled"), enabled)
        && checkedMethod(endpoint, sel_registerName("setConversationDetectionEnabled:error:"), "B28@0:8B16^@20");
}

static BOOL setState(id endpoint, BOOL enabled) {
    SEL selector = sel_registerName("setConversationDetectionEnabled:error:");
    IMP implementation = checkedMethod(endpoint, selector, "B28@0:8B16^@20");
    if (!implementation) {
        return NO;
    }
    NSError *error = nil;
    BOOL accepted = ((BOOL (*)(id, SEL, BOOL, NSError *__autoreleasing *))implementation)(endpoint, selector, enabled, &error);
    return accepted && !error;
}

static void waitForUpdate(void) {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
}

static BOOL parseDevice(const char *text, AudioDeviceID *device) {
    if (!text || !*text || strspn(text, "0123456789") != strlen(text)) {
        return NO;
    }
    errno = 0;
    unsigned long value = strtoul(text, NULL, 10);
    if (errno || value == 0 || value > UINT32_MAX) {
        return NO;
    }
    *device = (AudioDeviceID)value;
    return YES;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        BOOL read = argc == 3 && strcmp(argv[1], "read") == 0;
        BOOL write = argc == 4 && strcmp(argv[1], "set") == 0
            && (strcmp(argv[3], "0") == 0 || strcmp(argv[3], "1") == 0);
        AudioDeviceID device;
        if ((!read && !write) || !parseDevice(argv[2], &device)) {
            return 2;
        }
        NSString *uid = activeDeviceUID(device);
        if (!uid) {
            return 3;
        }
        dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_NOW | RTLD_LOCAL);
        dlopen("/System/Library/Frameworks/AVRouting.framework/AVRouting", RTLD_NOW | RTLD_LOCAL);
        Class contextClass = NSClassFromString(@"AVOutputContext");
        id context = objectValue(contextClass, sel_registerName("sharedSystemAudioContext"));
        if (!context) {
            return 3;
        }

        NSString *endpointID = nil;
        id endpoint = nil;
        BOOL current = NO;
        for (int attempt = 0; attempt < 10; ++attempt) {
            if (![activeDeviceUID(device) isEqualToString:uid]) {
                return 3;
            }
            endpoint = boundOutput(context, device, uid, nil, &endpointID);
            if (endpoint && readState(endpoint, &current)) {
                break;
            }
            endpoint = nil;
            waitForUpdate();
        }
        if (!endpoint || !boundOutput(context, device, uid, endpointID, NULL)) {
            return 3;
        }
        if (read) {
            printf("%d\n", current ? 1 : 0);
            return 0;
        }

        BOOL target = strcmp(argv[3], "1") == 0;
        if (current != target) {
            endpoint = boundOutput(context, device, uid, endpointID, NULL);
            if (!endpoint || !readState(endpoint, &current)) {
                return 3;
            }
            endpoint = boundOutput(context, device, uid, endpointID, NULL);
            if (!endpoint || (current != target && !setState(endpoint, target))) {
                return 3;
            }
        }
        for (int attempt = 0; attempt < 20; ++attempt) {
            endpoint = boundOutput(context, device, uid, endpointID, NULL);
            if (!endpoint || !readState(endpoint, &current)) {
                return 3;
            }
            if (current == target && boundOutput(context, device, uid, endpointID, NULL)) {
                printf("%d\n", current ? 1 : 0);
                return 0;
            }
            waitForUpdate();
        }
        return 3;
    }
}
