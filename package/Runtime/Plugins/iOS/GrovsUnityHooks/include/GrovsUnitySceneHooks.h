#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef BOOL (^GrovsUnityActivityHandler)(NSUserActivity *activity);
typedef BOOL (^GrovsUnityURLHandler)(NSURL *url);

/// Unity 6 builds can run on the UIScene life cycle (`UIApplicationSceneManifest` with
/// `UnityScene` as the delegate). iOS then delivers universal links and URL-scheme opens to the
/// scene delegate, never to UnityAppController, and `UnityScene` doesn't implement
/// `scene:continueUserActivity:`. These hooks add or wrap the scene delegate's link methods
/// so links still reach Grovs. Original implementations always run first.
@interface GrovsUnitySceneHooks : NSObject

/// The application-role scene delegate class named in an Info.plist dictionary, or nil when
/// the app doesn't use the scene life cycle.
+ (nullable NSString *)sceneDelegateClassNameFromInfo:(nullable NSDictionary *)info;

/// Hooks the scene delegate class named in `info`. Returns NO when there is none or it can't
/// be loaded. Safe to call more than once.
+ (BOOL)installForInfo:(nullable NSDictionary *)info
            onActivity:(GrovsUnityActivityHandler)onActivity
                 onURL:(GrovsUnityURLHandler)onURL;

/// Hooks `scene:willConnectToSession:options:` (links that launch the app),
/// `scene:continueUserActivity:` (universal links while running) and `scene:openURLContexts:`
/// (URL schemes while running) on `sceneDelegateClass`. The handlers are shared by every
/// hooked class; a later call replaces them.
+ (void)hookSceneDelegateClass:(Class)sceneDelegateClass
                    onActivity:(GrovsUnityActivityHandler)onActivity
                         onURL:(GrovsUnityURLHandler)onURL;

/// Hands launch activities (web browsing only) and URLs to the installed handlers.
+ (void)deliverActivities:(NSArray<NSUserActivity *> *)activities URLs:(NSArray<NSURL *> *)URLs;

/// NO for a link already delivered within the last second. The same open can arrive through
/// more than one path (Unity's own URL forwarding and the scene hooks), and Grovs should see
/// it once.
+ (BOOL)shouldDeliverLink:(NSURL *)url;

/// Clears the duplicate-link memory. For tests.
+ (void)resetDeliveredLinks;

@end

NS_ASSUME_NONNULL_END
