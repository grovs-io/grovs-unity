#import "GrovsUnitySceneHooks.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

typedef void (*GrovsSceneWillConnectIMP)(id, SEL, UIScene *, UISceneSession *, UISceneConnectionOptions *);
typedef void (*GrovsSceneContinueIMP)(id, SEL, UIScene *, NSUserActivity *);
typedef void (*GrovsSceneOpenURLsIMP)(id, SEL, UIScene *, NSSet<UIOpenURLContext *> *);

static GrovsUnityActivityHandler GrovsSceneActivityHandler = nil;
static GrovsUnityURLHandler GrovsSceneURLHandler = nil;
static const NSTimeInterval GrovsDuplicateLinkWindow = 1.0;

// "ClassName selector" -> original IMP (NSValue). A class whose method came from a superclass
// stores the superclass IMP, so the original behaviour always runs.
static NSMutableDictionary<NSString *, NSValue *> *GrovsSceneOriginals(void)
{
    static NSMutableDictionary *originals;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ originals = [NSMutableDictionary dictionary]; });
    return originals;
}

static NSString *GrovsSceneKey(Class cls, SEL selector)
{
    return [NSString stringWithFormat:@"%@ %@", NSStringFromClass(cls), NSStringFromSelector(selector)];
}

/// The original IMP for the nearest hooked class in self's hierarchy, or NULL when the method
/// was added by Grovs.
static IMP GrovsSceneOriginal(id object, SEL selector)
{
    NSDictionary *originals = GrovsSceneOriginals();
    for (Class cls = object_getClass(object); cls != Nil; cls = class_getSuperclass(cls))
    {
        NSValue *value = originals[GrovsSceneKey(cls, selector)];
        if (value != nil)
            return (IMP)value.pointerValue;
    }
    return NULL;
}

static void GrovsSceneWillConnect(id self, SEL _cmd, UIScene *scene, UISceneSession *session,
                                  UISceneConnectionOptions *options)
{
    IMP original = GrovsSceneOriginal(self, _cmd);
    if (original != NULL)
        ((GrovsSceneWillConnectIMP)original)(self, _cmd, scene, session, options);

    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    for (UIOpenURLContext *context in options.URLContexts)
        if (context.URL != nil)
            [urls addObject:context.URL];
    [GrovsUnitySceneHooks deliverActivities:options.userActivities.allObjects ?: @[] URLs:urls];
}

static void GrovsSceneContinue(id self, SEL _cmd, UIScene *scene, NSUserActivity *activity)
{
    IMP original = GrovsSceneOriginal(self, _cmd);
    if (original != NULL)
        ((GrovsSceneContinueIMP)original)(self, _cmd, scene, activity);
    if (activity != nil)
        [GrovsUnitySceneHooks deliverActivities:@[activity] URLs:@[]];
}

static void GrovsSceneOpenURLs(id self, SEL _cmd, UIScene *scene, NSSet<UIOpenURLContext *> *contexts)
{
    IMP original = GrovsSceneOriginal(self, _cmd);
    if (original != NULL)
        ((GrovsSceneOpenURLsIMP)original)(self, _cmd, scene, contexts);

    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    for (UIOpenURLContext *context in contexts)
        if (context.URL != nil)
            [urls addObject:context.URL];
    [GrovsUnitySceneHooks deliverActivities:@[] URLs:urls];
}

static const char *GrovsSceneTypes(Protocol *protocol, SEL selector, const char *fallback)
{
    struct objc_method_description description = protocol_getMethodDescription(protocol, selector, NO, YES);
    return description.types != NULL ? description.types : fallback;
}

static void GrovsSceneHook(Class cls, SEL selector, IMP replacement, const char *types)
{
    Method existing = class_getInstanceMethod(cls, selector);
    if (existing == NULL)
    {
        class_addMethod(cls, selector, replacement, types);
        return;
    }

    IMP current = method_getImplementation(existing);
    // Already hooked here or inherited from a hooked superclass: the replacement runs as is.
    if (current == replacement)
        return;

    NSString *key = GrovsSceneKey(cls, selector);
    if (class_addMethod(cls, selector, replacement, method_getTypeEncoding(existing)))
        GrovsSceneOriginals()[key] = [NSValue valueWithPointer:(const void *)current];  // inherited
    else
        GrovsSceneOriginals()[key] = [NSValue valueWithPointer:(const void *)method_setImplementation(existing, replacement)];
}

@implementation GrovsUnitySceneHooks

+ (NSString *)sceneDelegateClassNameFromInfo:(NSDictionary *)info
{
    NSDictionary *manifest = [info[@"UIApplicationSceneManifest"] isKindOfClass:[NSDictionary class]]
        ? info[@"UIApplicationSceneManifest"] : nil;
    NSDictionary *configurations = [manifest[@"UISceneConfigurations"] isKindOfClass:[NSDictionary class]]
        ? manifest[@"UISceneConfigurations"] : nil;
    NSArray *roles = [configurations[@"UIWindowSceneSessionRoleApplication"] isKindOfClass:[NSArray class]]
        ? configurations[@"UIWindowSceneSessionRoleApplication"] : nil;

    for (id configuration in roles)
    {
        if (![configuration isKindOfClass:[NSDictionary class]])
            continue;
        id name = configuration[@"UISceneDelegateClassName"];
        if ([name isKindOfClass:[NSString class]])
        {
            // Swift delegates may be written as $(PRODUCT_MODULE_NAME).Name; the class name is what follows.
            NSString *trimmed = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if ([trimmed hasPrefix:@"$(PRODUCT_MODULE_NAME)."])
                trimmed = [trimmed substringFromIndex:@"$(PRODUCT_MODULE_NAME).".length];
            if (trimmed.length > 0)
                return trimmed;
        }
    }
    return nil;
}

+ (BOOL)installForInfo:(NSDictionary *)info onActivity:(GrovsUnityActivityHandler)onActivity onURL:(GrovsUnityURLHandler)onURL
{
    NSString *name = [self sceneDelegateClassNameFromInfo:info];
    if (name == nil)
        return NO;
    Class cls = NSClassFromString(name);
    if (cls == Nil)
    {
        NSLog(@"GROVS [WARN] Scene delegate class %@ not found; links delivered to the scene won't reach Grovs.", name);
        return NO;
    }
    [self hookSceneDelegateClass:cls onActivity:onActivity onURL:onURL];
    return YES;
}

+ (void)hookSceneDelegateClass:(Class)sceneDelegateClass onActivity:(GrovsUnityActivityHandler)onActivity onURL:(GrovsUnityURLHandler)onURL
{
    @synchronized(self)
    {
        GrovsSceneActivityHandler = [onActivity copy];
        GrovsSceneURLHandler = [onURL copy];

        GrovsSceneHook(sceneDelegateClass, @selector(scene:willConnectToSession:options:), (IMP)GrovsSceneWillConnect,
                       GrovsSceneTypes(@protocol(UISceneDelegate), @selector(scene:willConnectToSession:options:), "v@:@@@"));
        GrovsSceneHook(sceneDelegateClass, @selector(scene:continueUserActivity:), (IMP)GrovsSceneContinue,
                       GrovsSceneTypes(@protocol(UISceneDelegate), @selector(scene:continueUserActivity:), "v@:@@"));
        GrovsSceneHook(sceneDelegateClass, @selector(scene:openURLContexts:), (IMP)GrovsSceneOpenURLs,
                       GrovsSceneTypes(@protocol(UISceneDelegate), @selector(scene:openURLContexts:), "v@:@@"));
    }
}

+ (void)deliverActivities:(NSArray<NSUserActivity *> *)activities URLs:(NSArray<NSURL *> *)URLs
{
    GrovsUnityActivityHandler onActivity = GrovsSceneActivityHandler;
    GrovsUnityURLHandler onURL = GrovsSceneURLHandler;

    for (NSUserActivity *activity in activities)
    {
        if (onActivity == nil || ![activity.activityType isEqualToString:NSUserActivityTypeBrowsingWeb] || activity.webpageURL == nil)
            continue;
        if ([self shouldDeliverLink:activity.webpageURL])
            onActivity(activity);
    }
    for (NSURL *url in URLs)
    {
        if (onURL != nil && [self shouldDeliverLink:url])
            onURL(url);
    }
}

static NSMutableDictionary<NSString *, NSDate *> *GrovsDeliveredLinks(void)
{
    static NSMutableDictionary *links;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ links = [NSMutableDictionary dictionary]; });
    return links;
}

+ (BOOL)shouldDeliverLink:(NSURL *)url
{
    NSString *key = url.absoluteString;
    if (key.length == 0)
        return YES;
    @synchronized(self)
    {
        NSMutableDictionary *links = GrovsDeliveredLinks();
        NSDate *now = [NSDate date];
        NSDate *last = links[key];
        for (NSString *other in links.allKeys)
            if ([now timeIntervalSinceDate:links[other]] >= GrovsDuplicateLinkWindow)
                [links removeObjectForKey:other];
        if (last != nil && [now timeIntervalSinceDate:last] < GrovsDuplicateLinkWindow)
            return NO;
        links[key] = now;
        return YES;
    }
}

+ (void)resetDeliveredLinks
{
    @synchronized(self) { [GrovsDeliveredLinks() removeAllObjects]; }
}

@end
