#import <XCTest/XCTest.h>
#import <UIKit/UIKit.h>
#import "GrovsUnitySceneHooks.h"

// UIScene, UISceneConnectionOptions and UIOpenURLContext have no public initializers, so the
// tests call the hooked methods with nil scenes and test launch delivery through
// deliverActivities:URLs:, which the willConnect hook feeds.

static NSMutableArray<NSString *> *GrovsSceneCalls;

/// Like Unity 6's UnityScene: implements willConnect, but not continueUserActivity.
@interface GrovsFakeUnityScene : NSObject
@end

@implementation GrovsFakeUnityScene

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options
{
    [GrovsSceneCalls addObject:@"original.willConnect"];
}

@end

/// A delegate that already handles links itself.
@interface GrovsFakeLinkScene : NSObject
@end

@implementation GrovsFakeLinkScene

- (void)scene:(UIScene *)scene continueUserActivity:(NSUserActivity *)userActivity
{
    [GrovsSceneCalls addObject:[@"original.continue " stringByAppendingString:userActivity.webpageURL.absoluteString]];
}

@end

/// Inherits the link handling from a superclass.
@interface GrovsFakeLinkSceneSubclass : GrovsFakeLinkScene
@end

@implementation GrovsFakeLinkSceneSubclass
@end

@interface GrovsUnitySceneHooksTests : XCTestCase
@property (nonatomic, strong) NSMutableArray<NSURL *> *activities;
@property (nonatomic, strong) NSMutableArray<NSURL *> *urls;
@end

@implementation GrovsUnitySceneHooksTests

- (void)setUp
{
    GrovsSceneCalls = [NSMutableArray array];
    self.activities = [NSMutableArray array];
    self.urls = [NSMutableArray array];
    [GrovsUnitySceneHooks resetDeliveredLinks];
}

- (void)hook:(Class)cls
{
    __weak typeof(self) weakSelf = self;
    [GrovsUnitySceneHooks hookSceneDelegateClass:cls
                                      onActivity:^BOOL(NSUserActivity *activity) {
        [weakSelf.activities addObject:activity.webpageURL];
        return YES;
    }
                                           onURL:^BOOL(NSURL *url) {
        [weakSelf.urls addObject:url];
        return YES;
    }];
}

static NSUserActivity *GrovsWebActivity(NSString *url)
{
    NSUserActivity *activity = [[NSUserActivity alloc] initWithActivityType:NSUserActivityTypeBrowsingWeb];
    activity.webpageURL = [NSURL URLWithString:url];
    return activity;
}

#pragma mark - Info.plist

- (void)testReadsTheApplicationSceneDelegateClass
{
    NSDictionary *info = @{
        @"UIApplicationSceneManifest": @{
            @"UISceneConfigurations": @{
                @"UIWindowSceneSessionRoleApplication": @[ @{ @"UISceneDelegateClassName": @"UnityScene" } ]
            }
        }
    };
    XCTAssertEqualObjects([GrovsUnitySceneHooks sceneDelegateClassNameFromInfo:info], @"UnityScene");
}

- (void)testStripsTheSwiftModulePlaceholder
{
    NSDictionary *info = @{
        @"UIApplicationSceneManifest": @{
            @"UISceneConfigurations": @{
                @"UIWindowSceneSessionRoleApplication": @[ @{ @"UISceneDelegateClassName": @"$(PRODUCT_MODULE_NAME).SceneDelegate" } ]
            }
        }
    };
    XCTAssertEqualObjects([GrovsUnitySceneHooks sceneDelegateClassNameFromInfo:info], @"SceneDelegate");
}

- (void)testNoSceneManifestMeansNoHooks
{
    XCTAssertNil([GrovsUnitySceneHooks sceneDelegateClassNameFromInfo:@{}]);
    XCTAssertNil([GrovsUnitySceneHooks sceneDelegateClassNameFromInfo:nil]);
    XCTAssertNil([GrovsUnitySceneHooks sceneDelegateClassNameFromInfo:@{ @"UIApplicationSceneManifest": @"broken" }]);
    XCTAssertFalse([GrovsUnitySceneHooks installForInfo:@{} onActivity:^BOOL(NSUserActivity *a) { return YES; }
                                                  onURL:^BOOL(NSURL *u) { return YES; }]);
}

- (void)testAMissingClassIsNotHooked
{
    NSDictionary *info = @{
        @"UIApplicationSceneManifest": @{
            @"UISceneConfigurations": @{
                @"UIWindowSceneSessionRoleApplication": @[ @{ @"UISceneDelegateClassName": @"GrovsNoSuchSceneDelegate" } ]
            }
        }
    };
    XCTAssertFalse([GrovsUnitySceneHooks installForInfo:info onActivity:^BOOL(NSUserActivity *a) { return YES; }
                                                  onURL:^BOOL(NSURL *u) { return YES; }]);
}

#pragma mark - Hooks

- (void)testAddsContinueUserActivityWhenTheDelegateLacksIt
{
    [self hook:[GrovsFakeUnityScene class]];
    id<UISceneDelegate> scene = (id<UISceneDelegate>)[GrovsFakeUnityScene new];
    XCTAssertTrue([scene respondsToSelector:@selector(scene:continueUserActivity:)]);

    [scene scene:nil continueUserActivity:GrovsWebActivity(@"https://app.example.com/oldcrow")];

    XCTAssertEqualObjects(self.activities, @[ [NSURL URLWithString:@"https://app.example.com/oldcrow"] ]);
}

- (void)testWrapsAnExistingContinueAndRunsItFirst
{
    [self hook:[GrovsFakeLinkScene class]];
    [[GrovsFakeLinkScene new] scene:nil continueUserActivity:GrovsWebActivity(@"https://app.example.com/a")];

    XCTAssertEqualObjects(GrovsSceneCalls, @[ @"original.continue https://app.example.com/a" ]);
    XCTAssertEqual(self.activities.count, 1u);
}

- (void)testKeepsTheOriginalWillConnect
{
    [self hook:[GrovsFakeUnityScene class]];
    [[GrovsFakeUnityScene new] scene:nil willConnectToSession:nil options:nil];

    XCTAssertEqualObjects(GrovsSceneCalls, @[ @"original.willConnect" ]);
    XCTAssertEqual(self.activities.count, 0u);
}

- (void)testHookingTwiceDoesNotRecurseOrDoubleDeliver
{
    [self hook:[GrovsFakeLinkScene class]];
    [self hook:[GrovsFakeLinkScene class]];
    [self hook:[GrovsFakeLinkSceneSubclass class]];

    [[GrovsFakeLinkSceneSubclass new] scene:nil continueUserActivity:GrovsWebActivity(@"https://app.example.com/b")];

    XCTAssertEqualObjects(GrovsSceneCalls, @[ @"original.continue https://app.example.com/b" ]);
    XCTAssertEqual(self.activities.count, 1u);
}

- (void)testOpenURLContextsIsAddedWhenMissing
{
    [self hook:[GrovsFakeUnityScene class]];
    XCTAssertTrue([[GrovsFakeUnityScene new] respondsToSelector:@selector(scene:openURLContexts:)]);
}

#pragma mark - Delivery

- (void)testLaunchDeliveryPassesWebActivitiesAndURLs
{
    [self hook:[GrovsFakeUnityScene class]];
    NSUserActivity *other = [[NSUserActivity alloc] initWithActivityType:@"com.example.handoff"];

    [GrovsUnitySceneHooks deliverActivities:@[ other, GrovsWebActivity(@"https://app.example.com/c") ]
                                       URLs:@[ [NSURL URLWithString:@"drm://open"] ]];

    XCTAssertEqualObjects(self.activities, @[ [NSURL URLWithString:@"https://app.example.com/c"] ]);
    XCTAssertEqualObjects(self.urls, @[ [NSURL URLWithString:@"drm://open"] ]);
}

- (void)testTheSameLinkIsDeliveredOnce
{
    [self hook:[GrovsFakeUnityScene class]];
    NSURL *url = [NSURL URLWithString:@"https://app.example.com/d"];

    [GrovsUnitySceneHooks deliverActivities:@[ GrovsWebActivity(url.absoluteString) ] URLs:@[]];
    [(id<UISceneDelegate>)[GrovsFakeUnityScene new] scene:nil continueUserActivity:GrovsWebActivity(url.absoluteString)];

    XCTAssertEqual(self.activities.count, 1u);
    XCTAssertFalse([GrovsUnitySceneHooks shouldDeliverLink:url]);
    XCTAssertTrue([GrovsUnitySceneHooks shouldDeliverLink:[NSURL URLWithString:@"https://app.example.com/e"]]);
}

@end
