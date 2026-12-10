#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN
@class PBWebView;
typedef NS_ENUM(NSInteger, PBSitePermissionDecision) {
    PBSitePermissionDecisionDismiss,
    PBSitePermissionDecisionAllowOnce,
    PBSitePermissionDecisionAllowSession,
    PBSitePermissionDecisionAllowAndRemember,
};

@interface PBSitePermissionRequest : NSObject
@property(nonatomic, copy, readonly) NSString *origin;
@property(nonatomic, copy, readonly) NSArray<NSString *> *kinds;
@property(nonatomic, readonly) BOOL allowsOnce;
@property(nonatomic, readonly) BOOL privateBrowsing;
- (void)resolve:(PBSitePermissionDecision)decision;
@end

@protocol PBWebViewDelegate <NSObject>
- (void)page:(PBWebView *)page titleChanged:(NSString *)title;
- (void)page:(PBWebView *)page addressChanged:(NSString *)address;
- (void)page:(PBWebView *)page loading:(BOOL)loading back:(BOOL)back forward:(BOOL)forward;
- (void)page:(PBWebView *)page openURL:(NSString *)url preview:(BOOL)preview;
- (BOOL)page:(PBWebView *)page openLinkAsTab:(NSString *)url background:(BOOL)background;
- (BOOL)page:(PBWebView *)page canOpenLinkInSplit:(NSString *)url;
- (void)page:(PBWebView *)page openLinkInSplit:(NSString *)url;
- (BOOL)page:(PBWebView *)page routeResidentLink:(NSString *)url newContext:(BOOL)newContext background:(BOOL)background;
- (void)pageCloseCancelled:(PBWebView *)page;
- (BOOL)page:(PBWebView *)page adoptPopup:(PBWebView *)popup URL:(NSString *)url background:(BOOL)background
    NS_SWIFT_NAME(page(_:adoptPopup:url:background:));
- (void)pageClosed:(PBWebView *)page;
- (void)pageFocused:(PBWebView *)page;
- (void)page:(PBWebView *)page loadFailed:(NSString *)message;
- (void)page:(PBWebView *)page colorChanged:(NSString *)hex;
- (void)page:(PBWebView *)page contentColorChanged:(NSString *)hex;
- (void)page:(PBWebView *)page iconChanged:(NSImage * _Nullable)image;
- (void)page:(PBWebView *)page download:(NSString *)path complete:(BOOL)complete;
- (void)page:(PBWebView *)page findResult:(int)identifier count:(int)count ordinal:(int)ordinal matchBounds:(NSRect)matchBounds final:(BOOL)finalUpdate;
@optional
- (void)page:(PBWebView *)page copyLinkToSelection:(NSString *)selection address:(NSString *)address;
- (void)page:(PBWebView *)page translateSelection:(NSString *)selection address:(NSString *)address;
- (BOOL)page:(PBWebView *)page routeWebAppNavigation:(NSString *)address canOpenInTab:(BOOL)canOpenInTab;
- (void)pageDocumentStarted:(PBWebView *)page;
- (void)page:(PBWebView *)page mediaPlayingChanged:(BOOL)playing;
- (nullable NSString *)translationMenuTitleForPage:(PBWebView *)page NS_SWIFT_NAME(translationMenuTitle(for:));
- (void)toggleTranslationForPage:(PBWebView *)page NS_SWIFT_NAME(toggleTranslation(for:));
- (BOOL)page:(PBWebView *)page allowsExternalApplication:(NSString *)application scheme:(NSString *)scheme origin:(NSString *)origin;
- (void)page:(PBWebView *)page rememberExternalApplication:(NSString *)application scheme:(NSString *)scheme origin:(NSString *)origin;
- (BOOL)page:(PBWebView *)page presentSitePermission:(PBSitePermissionRequest *)request;
- (void)page:(PBWebView *)page dismissSitePermission:(PBSitePermissionRequest *)request;
- (BOOL)page:(PBWebView *)page rememberSitePermission:(PBSitePermissionRequest *)request;
@end
@interface PBEngine : NSObject
+ (BOOL)startWithCachePath:(NSString *)path
                   locale:(NSString *)locale
               extensions:(NSArray<NSString *> *)extensions
          keychainAccount:(nullable NSString *)keychainAccount;
+ (BOOL)openExtensionBrowserWithURL:(NSString *)url title:(NSString *)title;
+ (BOOL)openCompatibilityWindowWithURL:(NSString *)url;
+ (BOOL)handleExtensionCommand:(NSString *)command;
+ (BOOL)pastePlainTextInFocusedBrowser;
+ (void)setDiagnosticHandler:(void (^)(NSString *level, NSString *event, NSInteger nativeCode))handler;
+ (NSArray<NSString *> *)configureWebsites:(NSDictionary *)preferences;
+ (NSDictionary *)websiteConfiguration;
+ (void)setWebsitePermission:(NSString *)kind origin:(NSString *)origin policy:(NSString *)policy;
+ (void)run;
+ (BOOL)ready;
+ (void)bookmarkRequest:(NSDictionary *)request completion:(void (^)(NSDictionary * _Nullable response, NSString * _Nullable error))completion;
+ (NSDictionary *)bookmarkServiceDiagnostics;
+ (void)shutdown;
+ (void)requestQuit;
+ (void)setClearsWebsiteDataOnQuit:(BOOL)enabled NS_SWIFT_NAME(setClearsWebsiteDataOnQuit(_:));
+ (void)cancelQuit;
+ (BOOL)cancelDownload:(uint32_t)identifier start:(int64_t)start session:(nullable NSString *)session;
+ (BOOL)pauseDownload:(uint32_t)identifier start:(int64_t)start session:(nullable NSString *)session;
+ (BOOL)resumeDownload:(uint32_t)identifier start:(int64_t)start session:(nullable NSString *)session;
+ (NSString *)version;
+ (void)clearCookies:(void (^)(void))completion;
+ (void)clearCache:(void (^)(void))completion;
+ (void)setBrowserTaskSampling:(BOOL)enabled;
+ (NSArray<NSDictionary<NSString *, NSNumber *> *> *)browserTasks;
+ (BOOL)endBrowserTask:(int64_t)identifier;
@end
@interface PBPrivateSession : NSObject
@property(nonatomic, copy, readonly) NSString *identifier;
@end
@interface PBWebView : NSView
@property(nonatomic, weak, nullable) id<PBWebViewDelegate> pageDelegate;
@property(nonatomic, readonly, getter=isLoading) BOOL loading;
@property(nonatomic) BOOL capturingMedia;
@property(nonatomic, copy) NSString *downloadDirectory;
@property(nonatomic) BOOL askDownloadLocation;
@property(nonatomic) BOOL previewEnabled;
@property(nonatomic, copy) NSString *previewModifier;
@property(nonatomic, copy) NSString *interfaceLanguage;
@property(nonatomic, readonly, getter=isPrivateBrowsing) BOOL privateBrowsing;
@property(nonatomic, readonly) int64_t browserTaskIdentifier;
- (instancetype)initWithURL:(NSString *)url;
- (instancetype)initWithURL:(NSString *)url privateSession:(nullable PBPrivateSession *)session;
- (void)loadURL:(NSString *)url;
- (void)downloadURL:(NSString *)url;
- (void)goBack;
- (void)goForward;
- (void)navigationHistory:(void (^)(NSArray<NSString *> *titles, NSInteger currentIndex))completion;
- (void)goToHistoryOffset:(int)offset;
- (void)reload;
- (void)stop;
- (void)closePage;
- (void)closePageWithConfirmationWindow:(nullable NSWindow *)window;
- (void)setPageZoom:(double)factor;
- (void)setWebsiteAppearance:(NSString *)appearance;
- (void)applySiteAppearanceForOrigin:(NSString *)origin css:(NSString *)css NS_SWIFT_NAME(applySiteAppearance(origin:css:));
- (void)pickSiteElementForOrigin:(NSString *)origin completion:(void (^)(NSString * _Nullable selector))completion NS_SWIFT_NAME(pickSiteElement(origin:completion:));
- (void)cancelSiteElementPick;
- (void)fillLoginForOrigin:(NSString *)origin username:(NSString *)username password:(NSString *)password
                completion:(void (^)(BOOL filled))completion NS_SWIFT_NAME(fillLogin(origin:username:password:completion:));
- (void)fillAddressForOrigin:(NSString *)origin values:(NSDictionary<NSString *, NSString *> *)values
                  completion:(void (^)(BOOL filled))completion NS_SWIFT_NAME(fillAddress(origin:values:completion:));
- (void)readWebAppManifest:(void (^)(NSDictionary * _Nullable manifest))completion;
- (void)focusPage;
- (void)refreshPageColor;
- (void)setContentColorTracking:(BOOL)enabled;
- (void)findText:(NSString *)text forward:(BOOL)forward next:(BOOL)next;
- (void)revealFindMatch:(NSRect)bounds query:(NSString *)query;
- (void)stopFinding;
- (void)printPage;
- (void)showDeveloperTools;
- (void)setAudioMuted:(BOOL)muted;
- (void)captureThumbnail:(void (^)(NSImage * _Nullable image))completion;
- (void)capturePageImage:(BOOL)fullPage completion:(void (^)(NSData * _Nullable image, BOOL tooLarge))completion;
- (void)readArticle:(void (^)(NSDictionary * _Nullable article))completion;
- (void)canSuspendDocument:(void (^)(BOOL safe))completion;
- (void)hasLoginForm:(void (^)(BOOL available))completion;
- (void)readLoginDraftForOrigin:(NSString *)origin completion:(void (^)(NSDictionary * _Nullable draft))completion
    NS_SWIFT_NAME(readLoginDraft(origin:completion:));
- (void)toggleVideoPictureInPicture:(void (^)(BOOL changed))completion NS_SWIFT_NAME(toggleVideoPictureInPicture(completion:));
- (void)enterPictureInPictureForPlayingVideo;
- (void)readPageMedia:(void (^)(BOOL available, BOOL playing))completion NS_SWIFT_NAME(readPageMedia(completion:));
- (void)togglePageMediaPlayback:(void (^)(BOOL changed))completion NS_SWIFT_NAME(togglePageMediaPlayback(completion:));
- (void)estimateWebsiteStorage:(void (^)(NSDictionary * _Nullable usage))completion;
- (void)pageTranslationOperation:(NSString *)operation token:(NSString *)token translations:(NSArray<NSString *> *)translations
                       completion:(void (^)(NSDictionary * _Nullable result))completion
    NS_SWIFT_NAME(pageTranslation(_:token:translations:completion:));
@end
FOUNDATION_EXPORT NSArray<NSDictionary *> * _Nullable PBReadBookmarks(NSString *path, NSError * _Nullable * _Nullable error);
FOUNDATION_EXPORT NSArray<NSDictionary *> * _Nullable PBReadBookmarkItems(NSString *path, NSError * _Nullable * _Nullable error);
FOUNDATION_EXPORT NSArray<NSDictionary *> * _Nullable PBReadHistory(NSString *path, NSError * _Nullable * _Nullable error);
NS_ASSUME_NONNULL_END
