#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <stdlib.h>
#include <string.h>

// The isolated audio helper requires this one local AVRouting context check.
// The dyld interposition technique is documented by NoiseBuddy and pods-control
// (https://github.com/raulgg/pods-control). All other queries keep their normal behavior.
static CFTypeRef contextEntitlement(SecTaskRef task, CFStringRef entitlement, CFErrorRef *error) {
    if (strcmp(getprogname(), "ConversationAwarenessHelper") == 0
        && entitlement && CFEqual(entitlement, CFSTR("com.apple.avfoundation.allow-system-wide-context"))) {
        return CFRetain(kCFBooleanTrue);
    }
    return SecTaskCopyValueForEntitlement(task, entitlement, error);
}

__attribute__((used, section("__DATA,__interpose")))
static const struct {
    const void *replacement;
    const void *original;
} interposition = {
    (const void *)contextEntitlement,
    (const void *)SecTaskCopyValueForEntitlement
};
