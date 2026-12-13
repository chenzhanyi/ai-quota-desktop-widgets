#pragma once
#include <Security/Security.h>

// Existing login-keychain items use macOS's file-based keychain. Its ACL
// dialogs are independent of LAContext. Scope this process-local switch to
// one serialized read, and never retry interactively on failure.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static inline OSStatus AQCopyWithoutInteraction(CFDictionaryRef query, CFTypeRef *result) {
    Boolean previous = false;
    OSStatus status = SecKeychainGetUserInteractionAllowed(&previous);
    if (status != errSecSuccess) return status;
    if (previous) {
        status = SecKeychainSetUserInteractionAllowed(false);
        if (status != errSecSuccess) return status;
    }
    status = SecItemCopyMatching(query, result);
    if (previous) {
        OSStatus restored = SecKeychainSetUserInteractionAllowed(previous);
        if (restored != errSecSuccess) return restored;
    }
    return status;
}
#pragma clang diagnostic pop
