#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <stdlib.h>

// LC 3.8.16 disables Guest tweaks in built-in SideStore. This dylib first loads
// in the LC host UI, then queues itself for LC's one-shot early preload.
// It only changes POST requests to SideSign's GrandSlam authentication endpoint.

static NSString *const kBundleHeader = @"X-Apple-I-Client-Bundle-Id";
static NSString *const kAppHeader = @"X-Apple-Client-App-Name";
static NSString *const kBundleValue = @"com.SideStore.SideStore";
static NSString *const kAppValue = @"SideStore";

typedef void (*SetHeaderIMP)(id, SEL, NSString *, NSString *);
typedef NSURLSessionDataTask *(*DataTaskIMP)(id, SEL, NSURLRequest *);
typedef NSURLSessionDataTask *(*DataTaskCompletionIMP)(id, SEL, NSURLRequest *, id);
typedef BOOL (*LaunchIMP)(id, SEL, NSUInteger);

static SetHeaderIMP originalSetHeader;
static DataTaskIMP originalDataTask;
static DataTaskCompletionIMP originalDataTaskCompletion;
static LaunchIMP originalLaunch;

static BOOL isSideStoreContext(void) {
    SEL selector = NSSelectorFromString(@"isSideStore");
    Class defaults = NSUserDefaults.class;
    if (![defaults respondsToSelector:selector]) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(defaults, selector);
}

// A small on-device diagnostic that never includes request contents.
static void writeStatus(NSString *event) {
    const char *homePath = getenv("LC_HOME_PATH");
    if (!homePath || !homePath[0]) return;
    NSString *home = [NSString stringWithUTF8String:homePath];
    if (!home) return;
    NSString *folder = [home stringByAppendingPathComponent:@"Documents/SideStoreGSHeaders"];
    if (![NSFileManager.defaultManager createDirectoryAtPath:folder
                                withIntermediateDirectories:YES attributes:nil error:nil]) return;
    NSDictionary *status = @{
        @"event": event,
        @"time": NSDate.date.description,
        @"sideStoreContext": @(isSideStoreContext())
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:status options:NSJSONWritingPrettyPrinted error:nil];
    [data writeToFile:[folder stringByAppendingPathComponent:@"status.json"]
             options:NSDataWritingAtomic error:nil];
}

static BOOL isGrandSlamAuthenticationRequest(NSURLRequest *request) {
    if (!isSideStoreContext()) return NO;
    NSURL *url = request.URL;
    if (!url) return NO;
    return [url.scheme.lowercaseString isEqualToString:@"https"] &&
           [url.host.lowercaseString isEqualToString:@"gsa.apple.com"] &&
           [url.path isEqualToString:@"/grandslam/GsService2"] &&
           [request.HTTPMethod.uppercaseString isEqualToString:@"POST"];
}

static void setHeaderIfMissing(NSMutableURLRequest *request,
                               NSString *name,
                               NSString *value,
                               SetHeaderIMP setter,
                               SEL selector,
                               BOOL *changed) {
    if ([request valueForHTTPHeaderField:name] != nil) return;
    setter(request, selector, value, name);
    *changed = YES;
}

static void hookedSetHeader(NSMutableURLRequest *request,
                            SEL selector,
                            NSString *value,
                            NSString *field) {
    originalSetHeader(request, selector, value, field);
    if (!isGrandSlamAuthenticationRequest(request)) return;

    BOOL changed = NO;
    setHeaderIfMissing(request, kBundleHeader, kBundleValue,
                       originalSetHeader, selector, &changed);
    setHeaderIfMissing(request, kAppHeader, kAppValue,
                       originalSetHeader, selector, &changed);
    if (changed) {
        writeStatus(@"headers-added");
        NSLog(@"[SideStoreGSHeaders] Added GrandSlam app identity headers");
    }
}

static NSURLRequest *requestWithMissingHeadersAdded(NSURLRequest *request) {
    if (!isGrandSlamAuthenticationRequest(request)) return request;
    if ([request valueForHTTPHeaderField:kBundleHeader] != nil &&
        [request valueForHTTPHeaderField:kAppHeader] != nil) return request;

    NSMutableURLRequest *copy = [request mutableCopy];
    if ([copy valueForHTTPHeaderField:kBundleHeader] == nil)
        [copy setValue:kBundleValue forHTTPHeaderField:kBundleHeader];
    if ([copy valueForHTTPHeaderField:kAppHeader] == nil)
        [copy setValue:kAppValue forHTTPHeaderField:kAppHeader];
    writeStatus(@"headers-added");
    NSLog(@"[SideStoreGSHeaders] Added headers before URLSession task creation");
    return copy;
}

static NSURLSessionDataTask *hookedDataTask(id session, SEL selector,
                                            NSURLRequest *request) {
    return originalDataTask(session, selector, requestWithMissingHeadersAdded(request));
}

static NSURLSessionDataTask *hookedDataTaskCompletion(id session, SEL selector,
                                                      NSURLRequest *request,
                                                      id completion) {
    return originalDataTaskCompletion(session, selector,
                                      requestWithMissingHeadersAdded(request), completion);
}

// Add the hook to the concrete class. If the method is inherited, this leaves the
// superclass untouched, so a concrete implementation can still call super safely.
static IMP replaceOnConcreteClass(Class cls, SEL selector, IMP replacement) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return NULL;
    IMP previous = method_getImplementation(method);
    const char *types = method_getTypeEncoding(method);
    if (!class_addMethod(cls, selector, replacement, types)) {
        previous = class_replaceMethod(cls, selector, replacement, types);
    }
    return previous;
}

// LiveContainerMainC reads this file before loading LiveContainerShared, then
// deletes it. Preserve entries queued by other host tweaks.
static BOOL queueForNextSideStoreLaunch(void) {
    const char *homePath = getenv("LC_HOME_PATH");
    if (!homePath || !homePath[0]) return NO;
    NSString *home = [[[NSString stringWithUTF8String:homePath]
                       stringByStandardizingPath] stringByResolvingSymlinksInPath];
    if (!home) return NO;

    Dl_info image = {0};
    if (!dladdr((const void *)&queueForNextSideStoreLaunch, &image) || !image.dli_fname)
        return NO;
    NSString *library = [[[NSString stringWithUTF8String:image.dli_fname]
                          stringByStandardizingPath] stringByResolvingSymlinksInPath];
    if (!library) return NO;
    NSString *tweaksRoot = [[home stringByAppendingPathComponent:@"Documents/Tweaks"]
        stringByResolvingSymlinksInPath];
    NSString *prefix = [tweaksRoot stringByAppendingString:@"/"];
    BOOL isDirectory = NO;
    if (![library hasPrefix:prefix] ||
        ![library.pathExtension isEqualToString:@"dylib"] ||
        [library rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound ||
        ![NSFileManager.defaultManager fileExistsAtPath:library isDirectory:&isDirectory] ||
        isDirectory) return NO;

    NSString *file = [home stringByAppendingPathComponent:@"Library/preloadLibraries.txt"];
    BOOL exists = [NSFileManager.defaultManager fileExistsAtPath:file];
    NSString *previous = [NSString stringWithContentsOfFile:file
                                  encoding:NSUTF8StringEncoding error:nil];
    if (exists && !previous) return NO;
    if ([[previous ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]
         containsObject:library]) return YES;
    NSMutableString *next = [NSMutableString stringWithString:previous ?: @""];
    if (next.length && ![next hasSuffix:@"\n"]) [next appendString:@"\n"];
    [next appendFormat:@"%@\n", library];
    return [next writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static BOOL hookedLaunch(id receiver, SEL selector, NSUInteger classicMode) {
    if ([[NSUserDefaults.standardUserDefaults stringForKey:@"selected"]
         isEqualToString:@"builtinSideStore"]) {
        BOOL queued = queueForNextSideStoreLaunch();
        writeStatus(queued ? @"preload-queued" : @"preload-failed");
        NSLog(@"[SideStoreGSHeaders] Built-in SideStore preload queued=%d", queued);
    }
    return originalLaunch(receiver, selector, classicMode);
}

static void installHostLaunchHook(void) {
    SEL infoSelector = NSSelectorFromString(@"guestAppInfo");
    Class defaults = NSUserDefaults.class;
    if (![defaults respondsToSelector:infoSelector] || isSideStoreContext()) return;
    id guest = ((id (*)(id, SEL))objc_msgSend)(defaults, infoSelector);
    if (guest) return;
    Class utils = NSClassFromString(@"LCSharedUtils");
    if (!utils) return;
    originalLaunch = (LaunchIMP)replaceOnConcreteClass(
        object_getClass(utils), @selector(launchToGuestAppWithClassicMode:),
        (IMP)hookedLaunch);
    if (originalLaunch) {
        writeStatus(@"host-hook-ready");
        NSLog(@"[SideStoreGSHeaders] Host launch hook ready");
    }
}

__attribute__((constructor))
static void installSideStoreGrandSlamHeaders(void) {
    @autoreleasepool {
        NSLog(@"[SideStoreGSHeaders] Module entered");

        NSMutableURLRequest *sample = [NSMutableURLRequest requestWithURL:
            [NSURL URLWithString:@"https://gsa.apple.com/grandslam/GsService2"]];
        Class requestClass = object_getClass(sample);
        originalSetHeader = (SetHeaderIMP)replaceOnConcreteClass(
            requestClass, @selector(setValue:forHTTPHeaderField:), (IMP)hookedSetHeader);

        Class sessionClass = object_getClass([NSURLSession sharedSession]);
        originalDataTask = (DataTaskIMP)replaceOnConcreteClass(
            sessionClass, @selector(dataTaskWithRequest:), (IMP)hookedDataTask);
        originalDataTaskCompletion = (DataTaskCompletionIMP)replaceOnConcreteClass(
            sessionClass, @selector(dataTaskWithRequest:completionHandler:),
            (IMP)hookedDataTaskCompletion);

        NSLog(@"[SideStoreGSHeaders] Loaded: request=%@ session=%@",
              originalSetHeader ? @"hooked" : @"unavailable",
              (originalDataTask || originalDataTaskCompletion) ? @"hooked" : @"unavailable");
        installHostLaunchHook();
    }
}
