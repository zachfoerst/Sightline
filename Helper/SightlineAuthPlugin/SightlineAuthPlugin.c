#include <CoreFoundation/CoreFoundation.h>
#include <Security/Authorization.h>
#include <Security/AuthorizationPlugin.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

typedef struct {
    AuthorizationPluginRef plugin;
    AuthorizationEngineRef engine;
} SightlineMechanism;

static const AuthorizationCallbacks *gCallbacks = NULL;
static int gPluginToken = 0;

static const char *kApprovalPath = "/var/run/ai.sightline/unlock-approval";

static int readApprovalFile(CFDataRef *outData) {
    struct stat info;
    if (lstat(kApprovalPath, &info) != 0) {
        return 0;
    }
    if (!S_ISREG(info.st_mode) || info.st_uid != 0) {
        return 0;
    }
    if ((info.st_mode & 0x077) != 0) {
        return 0;
    }
    FILE *file = fopen(kApprovalPath, "r");
    if (file == NULL) {
        return 0;
    }
    if (fseek(file, 0, SEEK_END) != 0) {
        fclose(file);
        return 0;
    }
    long length = ftell(file);
    if (length <= 0 || length > 65536) {
        fclose(file);
        return 0;
    }
    rewind(file);
    UInt8 *buffer = malloc((size_t)length);
    if (buffer == NULL) {
        fclose(file);
        return 0;
    }
    size_t readCount = fread(buffer, 1, (size_t)length, file);
    fclose(file);
    if ((long)readCount != length) {
        free(buffer);
        return 0;
    }
    CFDataRef data = CFDataCreate(kCFAllocatorDefault, buffer, length);
    free(buffer);
    if (data == NULL) {
        return 0;
    }
    *outData = data;
    return 1;
}

static int approvalIsValid(CFDataRef data) {
    CFPropertyListRef plist = CFPropertyListCreateWithData(
        kCFAllocatorDefault,
        data,
        kCFPropertyListImmutable,
        NULL,
        NULL
    );
    if (plist == NULL || CFGetTypeID(plist) != CFDictionaryGetTypeID()) {
        if (plist != NULL) {
            CFRelease(plist);
        }
        return 0;
    }

    CFDictionaryRef dictionary = (CFDictionaryRef)plist;
    int result = 0;

    CFTypeRef approved = CFDictionaryGetValue(dictionary, CFSTR("approved"));
    CFTypeRef expiresAt = CFDictionaryGetValue(dictionary, CFSTR("expiresAt"));

    if (approved != NULL && expiresAt != NULL
        && CFGetTypeID(approved) == CFBooleanGetTypeID()
        && CFGetTypeID(expiresAt) == CFDateGetTypeID()
        && CFBooleanGetValue((CFBooleanRef)approved)) {
        CFAbsoluteTime expiry = CFDateGetAbsoluteTime((CFDateRef)expiresAt);
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (now < expiry && expiry - now <= 300.0) {
            result = 1;
        }
    }

    CFRelease(plist);
    return result;
}

static OSStatus MechanismCreate(
    AuthorizationPluginRef inPlugin,
    AuthorizationEngineRef inEngine,
    AuthorizationMechanismId mechanismId,
    AuthorizationMechanismRef *outMechanism
) {
    SightlineMechanism *mechanism = calloc(1, sizeof(SightlineMechanism));
    if (mechanism == NULL) {
        return errAuthorizationInternal;
    }
    mechanism->plugin = inPlugin;
    mechanism->engine = inEngine;
    *outMechanism = (AuthorizationMechanismRef)mechanism;
    return noErr;
}

static OSStatus MechanismInvoke(AuthorizationMechanismRef inMechanism) {
    SightlineMechanism *mechanism = (SightlineMechanism *)inMechanism;
    if (gCallbacks == NULL || gCallbacks->SetResult == NULL) {
        return errAuthorizationInternal;
    }

    AuthorizationResult result = kAuthorizationResultDeny;

    CFDataRef data = NULL;
    if (readApprovalFile(&data)) {
        if (approvalIsValid(data)) {
            result = kAuthorizationResultAllow;
        }
        CFRelease(data);
    }

    unlink(kApprovalPath);
    return gCallbacks->SetResult(mechanism->engine, result);
}

static OSStatus MechanismDestroy(AuthorizationMechanismRef inMechanism) {
    free(inMechanism);
    return noErr;
}

static OSStatus MechanismDeactivate(AuthorizationMechanismRef inMechanism) {
    return noErr;
}

static OSStatus PluginDestroy(AuthorizationPluginRef inPlugin) {
    return noErr;
}

static AuthorizationPluginInterface gPluginInterface = {
    kAuthorizationPluginInterfaceVersion,
    PluginDestroy,
    MechanismCreate,
    MechanismInvoke,
    MechanismDeactivate,
    MechanismDestroy
};

OSStatus AuthorizationPluginCreate(
    const AuthorizationCallbacks *inCallbacks,
    AuthorizationPluginRef *outPlugin,
    const AuthorizationPluginInterface **outPluginInterface
) {
    gCallbacks = inCallbacks;
    *outPlugin = (AuthorizationPluginRef)&gPluginToken;
    *outPluginInterface = &gPluginInterface;
    return noErr;
}
