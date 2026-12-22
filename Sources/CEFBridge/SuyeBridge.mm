#import "SuyeBridge.h"
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "include/cef_app.h"
#include "include/cef_application_mac.h"
#include "include/cef_browser.h"
#include "include/cef_client.h"
#include "include/cef_cookie.h"
#include "include/cef_request_context.h"
#include "include/cef_version.h"
#include "include/cef_process_message.h"
#include "include/cef_find_handler.h"
#include "include/cef_devtools_message_observer.h"
#include "include/cef_request_handler.h"
#include "include/cef_resource_request_handler.h"
#include "include/cef_permission_handler.h"
#include "include/cef_jsdialog_handler.h"
#include "include/cef_parser.h"
#include "include/cef_id_mappers.h"
#include "include/wrapper/cef_helpers.h"
#include "include/wrapper/cef_library_loader.h"
#include "include/views/cef_browser_view.h"
#include "include/views/cef_fill_layout.h"
#include "include/views/cef_window.h"
#include "include/cef_task_manager.h"
#include <map>
#include <memory>
#include <set>
#include <string_view>
#include <cmath>
#include <sys/stat.h>
#include <tuple>
#include "BookmarkIdentity.h"
#include "FeishuLinks.h"
#include "LoginFillScript.h"
#include "AddressFillScript.h"
#include "FindRevealScript.h"
#include "PageTranslationScripts.h"
#include "ReaderScript.h"
#include "SiteAppearanceScripts.h"

static std::unique_ptr<CefScopedLibraryLoader> loader;
static CefRefPtr<CefTaskManager> browserTaskManager;
static void (^diagnosticHandler)(NSString *, NSString *, NSInteger);
static void Diagnostics(NSString *level, NSString *event, NSInteger code = 0) {
  if(diagnosticHandler) diagnosticHandler(level,event,code);
}
static BOOL PastePlainText(CefRefPtr<CefBrowser> browser) {
  auto frame=browser ? browser->GetFocusedFrame() : nullptr;
  if(!frame || !frame->IsValid()) return NO;
  frame->PasteAndMatchStyle();
  return YES;
}
static std::map<int,CefRefPtr<CefBrowser>> browsers;
static NSEventModifierFlags linkModifiers = 0;
static NSTimeInterval linkTime = 0;
static NSInteger linkWindow = -1;
static __weak PBWebView *externalLinkInputView;
static NSTimeInterval externalLinkInputTime;
static bool quitting = false;
static bool clearsWebsiteDataOnQuit = false;
static int quitBrowserID = -1;
static NSUUID *quitCleanupRequest;
static void ContinuePendingQuit();
static bool ready = false;
using DownloadIdentity=std::tuple<std::string,uint32_t,int64_t>;
static DownloadIdentity DownloadKey(NSString *session,uint32_t identifier,int64_t start) {
  return {(session ?: @"").UTF8String,identifier,start};
}
static int64_t DownloadStart(CefRefPtr<CefDownloadItem> item) {
  // CefBaseTime stores microseconds since 1601. Match chrome.downloads startTime.
  return item->GetStartTime().val/1000-11644473600000LL;
}
static std::map<DownloadIdentity,CefRefPtr<CefDownloadItemCallback>> downloadCallbacks;
static std::map<DownloadIdentity,std::string> downloadNames;
static std::map<DownloadIdentity,std::string> automaticDownloadPaths;

static NSString *AvailableDownloadPath(NSString *directory, NSString *name) {
  directory=directory.stringByStandardizingPath.stringByResolvingSymlinksInPath;
  NSString *extension=name.pathExtension;
  NSString *base=name.stringByDeletingPathExtension;
  NSString *path=[directory stringByAppendingPathComponent:name];
  for(NSUInteger suffix=1;;++suffix) {
    struct stat entry;
    const bool exists=lstat(path.fileSystemRepresentation,&entry)==0;
    bool reserved=false;
    for(const auto& download:automaticDownloadPaths) {
      if([path caseInsensitiveCompare:@(download.second.c_str())]==NSOrderedSame) { reserved=true; break; }
    }
    if(!exists && !reserved) return path;
    name=[NSString stringWithFormat:@"%@ (%lu)",base,(unsigned long)suffix];
    if(extension.length) name=[name stringByAppendingPathExtension:extension];
    path=[directory stringByAppendingPathComponent:name];
  }
}
static void CancelPendingQuit() {
  if(!quitting) return;
  quitting=false;
  quitBrowserID=-1;
  quitCleanupRequest=nil;
  [[NSNotificationCenter defaultCenter] postNotificationName:@"SuyeQuitCancelled" object:nil];
}
static std::string extensionPaths;
static CefRefPtr<CefBrowser> extensionBrowser;
static CefRefPtr<CefBrowser> bookmarkBrowser;
static bool IsBookmarkServiceURL(const CefString& url) {
  return url.ToString().starts_with(SUYE_BOOKMARK_ORIGIN);
}
static CefRefPtr<CefWindow> bookmarkWindow;
static bool bookmarkCreating = false;
static unsigned int bookmarkHostCount = 0;
static bool bookmarkHostWasVisible = false;
static bool bookmarkHostWasActive = false;
static bool bookmarksReady = false;
static NSUInteger bookmarkSequence = 0;
static NSMutableDictionary<NSString *, id> *bookmarkCompletions;
static NSMutableDictionary<NSString *, NSString *> *bookmarkRequests;
static void BookmarkTrace(const char *event) {
  if([NSBundle.mainBundle.bundleIdentifier hasSuffix:@".qa"]) fprintf(stderr,"Suye bookmarks: %s\n",event);
}
static void CheckBookmarkHost(CefRefPtr<CefWindow> window) {
  if(!window || window->IsClosed()) return;
  bookmarkHostWasVisible |= window->IsVisible();
  bookmarkHostWasActive |= window->IsActive();
}
static void SendBookmarkRequest(NSString *json) {
  if(!bookmarkBrowser || !bookmarksReady) return;
  auto message=CefProcessMessage::Create("Suye.Bookmarks.Request");
  message->GetArgumentList()->SetString(0,json.UTF8String);
  bookmarkBrowser->GetMainFrame()->SendProcessMessage(PID_RENDERER,message);
}
class BookmarkClient final : public CefClient, public CefLifeSpanHandler, public CefRequestHandler, public CefLoadHandler {
 public:
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  void OnLoadError(CefRefPtr<CefBrowser>,CefRefPtr<CefFrame> frame,ErrorCode code,const CefString&,const CefString& failedURL) override {
    if(frame->IsMain() && code!=ERR_ABORTED && failedURL.ToString()==SUYE_BOOKMARK_URL) {
      BookmarkTrace("load error");
      lastLoadError_=code;
    }
  }
  void OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser,TerminationStatus,int errorCode,const CefString&) override {
    Diagnostics(@"error",@"bookmarks.adapter_renderer_terminated",errorCode);
    const bool restart=bookmarksReady;
    bookmarksReady=false;
    NSDictionary *pending=[bookmarkCompletions copy]; [bookmarkCompletions removeAllObjects]; [bookmarkRequests removeAllObjects];
    for(NSString *key in pending) { void (^reply)(NSDictionary*,NSString*)=pending[key]; reply(nil,@"Bookmark renderer restarted; retry the operation"); }
    if(restart) AwaitPage(browser,15,NSEC_PER_SEC/4);
  }
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    BookmarkTrace("browser created");
    bookmarkBrowser=browser; browsers[browser->GetIdentifier()]=browser;
    AwaitPage(browser,15,NSEC_PER_SEC/4);
  }
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    browsers.erase(browser->GetIdentifier()); bookmarkBrowser=nullptr; bookmarksReady=false;
    NSDictionary *pending=[bookmarkCompletions copy]; [bookmarkCompletions removeAllObjects]; [bookmarkRequests removeAllObjects];
    for(NSString *key in pending) { void (^reply)(NSDictionary*,NSString*)=pending[key]; reply(nil,@"Bookmark service closed"); }
    if(quitting) dispatch_async(dispatch_get_main_queue(), ^{ ContinuePendingQuit(); });
  }
  bool OnBeforeBrowse(CefRefPtr<CefBrowser>,CefRefPtr<CefFrame> frame,CefRefPtr<CefRequest> request,bool,bool) override {
    const auto url=request->GetURL().ToString();
    return frame->IsMain() && url!=SUYE_BOOKMARK_URL && url!="about:blank";
  }
  bool OnProcessMessageReceived(CefRefPtr<CefBrowser> browser,CefRefPtr<CefFrame> frame,CefProcessId source,CefRefPtr<CefProcessMessage> message) override {
    if(source!=PID_RENDERER || !frame->IsMain() || frame->GetURL().ToString()!=SUYE_BOOKMARK_URL ||
       !bookmarkBrowser || !bookmarkBrowser->IsSame(browser) || message->GetName()!="Suye.Bookmarks.Reply") return false;
    NSString *json=[NSString stringWithUTF8String:message->GetArgumentList()->GetString(0).ToString().c_str()];
    if(!json || json.length>64*1024*1024) return true;
    id value=[NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if(![value isKindOfClass:NSDictionary.class]) return true;
    NSDictionary *reply=value;
    if([reply[@"event"] isEqual:@"ready"]) {
      BookmarkTrace("page ready");
      if(lastLoadError_!=ERR_NONE) Diagnostics(@"info",@"bookmarks.adapter_load_recovered",lastLoadError_);
      lastLoadError_=ERR_NONE;
      bookmarksReady=true;
      CheckBookmarkHost(bookmarkWindow);
      for(NSString *key in [bookmarkRequests allKeys]) SendBookmarkRequest(bookmarkRequests[key]);
    } else if([reply[@"event"] isEqual:@"changed"]) {
      [[NSNotificationCenter defaultCenter] postNotificationName:@"SuyeBookmarksChanged" object:nil];
    } else if([reply[@"id"] isKindOfClass:NSString.class]) {
      NSString *key=reply[@"id"]; void (^block)(NSDictionary*,NSString*)=bookmarkCompletions[key];
      if(block) { [bookmarkCompletions removeObjectForKey:key]; [bookmarkRequests removeObjectForKey:key]; block(reply,[reply[@"error"] isKindOfClass:NSString.class]?reply[@"error"]:nil); }
      BookmarkTrace("operation replied");
    }
    return true;
  }
 private:
  ErrorCode lastLoadError_=ERR_NONE;
  void AwaitPage(CefRefPtr<CefBrowser> browser,int remaining,int64_t delay) {
    CefRefPtr<BookmarkClient> self(this);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,delay),dispatch_get_main_queue(),^{
      if(quitting || bookmarksReady || !bookmarkBrowser || !bookmarkBrowser->IsSame(browser)) return;
      if(remaining==0) {
        Diagnostics(@"warning",@"bookmarks.adapter_load_failed",self->lastLoadError_);
        return;
      }
      auto frame=browser->GetMainFrame();
      if(frame) frame->LoadURL(SUYE_BOOKMARK_URL);
      self->AwaitPage(browser,remaining-1,2*NSEC_PER_SEC);
    });
  }
  IMPLEMENT_REFCOUNTING(BookmarkClient);
};
class BookmarkViewDelegate final : public CefBrowserViewDelegate {
 public:
  // Chrome-style popups enter Chromium's session history even when hidden.
  cef_runtime_style_t GetBrowserRuntimeStyle() override { return CEF_RUNTIME_STYLE_ALLOY; }
 private: IMPLEMENT_REFCOUNTING(BookmarkViewDelegate);
};
class BookmarkWindowDelegate final : public CefWindowDelegate {
 public:
  explicit BookmarkWindowDelegate(CefRefPtr<CefBrowserView> view): view_(view) {}
  void OnWindowCreated(CefRefPtr<CefWindow> window) override {
    ++bookmarkHostCount;
    CheckBookmarkHost(window);
    window->SetToFillLayout();
    window->AddChildView(view_);
    view_->SetFocusable(false);
    window->Layout();
    CheckBookmarkHost(window);
    // Adding the view starts the service while the host is hidden.
  }
  void OnWindowActivationChanged(CefRefPtr<CefWindow> window,bool active) override {
    bookmarkHostWasActive |= active; CheckBookmarkHost(window);
  }
  void OnWindowDestroyed(CefRefPtr<CefWindow> window) override {
    if(bookmarkWindow.get()==window.get()) bookmarkWindow=nullptr;
    view_=nullptr;
  }
  bool CanClose(CefRefPtr<CefWindow>) override {
    auto browser=view_ ? view_->GetBrowser() : nullptr;
    return !browser || browser->GetHost()->TryCloseBrowser();
  }
  cef_show_state_t GetInitialShowState(CefRefPtr<CefWindow>) override { return CEF_SHOW_STATE_HIDDEN; }
  CefRect GetInitialBounds(CefRefPtr<CefWindow>) override { return CefRect(0,0,160,120); }
  bool IsFrameless(CefRefPtr<CefWindow>) override { return true; }
  bool WithStandardWindowButtons(CefRefPtr<CefWindow>) override { return false; }
  bool CanResize(CefRefPtr<CefWindow>) override { return false; }
  bool CanMaximize(CefRefPtr<CefWindow>) override { return false; }
  bool CanMinimize(CefRefPtr<CefWindow>) override { return false; }
  cef_runtime_style_t GetWindowRuntimeStyle() override { return CEF_RUNTIME_STYLE_ALLOY; }
 private:
  CefRefPtr<CefBrowserView> view_;
  IMPLEMENT_REFCOUNTING(BookmarkWindowDelegate);
};
static NSString *String(const CefString& s) { return [NSString stringWithUTF8String:s.ToString().c_str()] ?: @""; }
static NSString *PageLabel(PBWebView *view, NSString *key) {
  NSString *path=[NSBundle.mainBundle pathForResource:view.interfaceLanguage ofType:@"lproj"];
  return path ? [[NSBundle bundleWithPath:path] localizedStringForKey:key value:key table:nil] : key;
}
static NSURL *GoogleTranslationURL(const CefString& address, NSString *language) {
  NSURLComponents *page=[NSURLComponents componentsWithString:String(address)];
  NSString *host=page.host.lowercaseString;
  if(![@[@"http",@"https"] containsObject:page.scheme.lowercaseString ?: @""] ||
     ![host containsString:@"."] || page.user || page.password || [host containsString:@":"]) return nil;
  if([host hasSuffix:@"."]) host=[host substringToIndex:host.length-1];
  if([host hasSuffix:@".localhost"] || [host hasSuffix:@".local"] || [host hasSuffix:@".internal"] ||
     [host hasSuffix:@".invalid"] || [host hasSuffix:@".test"] ||
     [host stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789."]].length==0 ||
     [host isEqualToString:@"translate.google.com"] || [host hasSuffix:@".translate.goog"]) return nil;
  page.fragment=nil;
  NSString *source=page.URL.absoluteString;
  if(!source.length) return nil;
  NSURLComponents *translation=[NSURLComponents componentsWithString:@"https://translate.google.com/translate"];
  translation.queryItems=@[[NSURLQueryItem queryItemWithName:@"sl" value:@"auto"],
                           [NSURLQueryItem queryItemWithName:@"tl" value:[language hasPrefix:@"zh"] ? @"zh-CN" : @"en"],
                           [NSURLQueryItem queryItemWithName:@"u" value:source]];
  translation.percentEncodedQuery=[translation.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
  return translation.URL;
}
class EngineApp final : public CefApp, public CefBrowserProcessHandler {
 public:
  CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override { return this; }
  CefRefPtr<CefClient> GetDefaultClient() override;
  void OnContextInitialized() override { ready=true; [[NSNotificationCenter defaultCenter] postNotificationName:@"SuyeEngineReady" object:nil]; }
  bool OnAlreadyRunningAppRelaunch(CefRefPtr<CefCommandLine> command, const CefString&) override {
    CefCommandLine::ArgumentList arguments;
    command->GetArguments(arguments);
    NSMutableArray<NSString *> *addresses=[NSMutableArray array];
    for(const auto& argument : arguments) [addresses addObject:String(argument)];
    if(command->HasSwitch("url")) [addresses addObject:String(command->GetSwitchValue("url"))];
    NSArray<NSString *> *payload=[addresses copy];
    dispatch_async(dispatch_get_main_queue(), ^{
      [[NSNotificationCenter defaultCenter] postNotificationName:@"SuyeEngineRelaunch" object:payload];
    });
    // Let Suye handle the request so CEF skips its default Chrome window.
    return true;
  }
  void OnBeforeCommandLineProcessing(const CefString& type,CefRefPtr<CefCommandLine> command) override {
    if(!type.empty()) return;
    if(!extensionPaths.empty()) {
      command->AppendSwitchWithValue("load-extension",extensionPaths);
      command->AppendSwitchWithValue("disable-extensions-except",extensionPaths);
    } else { command->AppendSwitch("disable-extensions"); }
  }
 private: IMPLEMENT_REFCOUNTING(EngineApp);
};
@interface PBWebView ()
- (void)savePageArchive;
- (BOOL)pastePlainText;
@property(nonatomic, weak, nullable) NSWindow *closeConfirmationWindow;
@property(nonatomic) NSTimeInterval downloadClickTime;
@property(nonatomic) NSPoint downloadClickPoint;
@property(nonatomic, copy, nullable) NSString *downloadClickWindowID;
- (instancetype)initForPopupWithPrivateBrowsing:(BOOL)privateBrowsing;
- (void)attachBrowser:(CefRefPtr<CefBrowser>)browser;
- (void)browserClosed;
- (void)invalidateFindReveal;
@end
@protocol SuyeQuitDelegate <NSApplicationDelegate>
- (BOOL)suyeWillQuit;
@end
@interface SuyeApplication : NSApplication <CefAppProtocol>
@property(nonatomic) BOOL handlingSendEvent;
@end
@implementation SuyeApplication
- (BOOL)isHandlingSendEvent { return _handlingSendEvent; }
- (void)sendEvent:(NSEvent *)event {
  if(event.type==NSEventTypeRightMouseDown || event.type==NSEventTypeLeftMouseDown || event.type==NSEventTypeLeftMouseUp || event.type==NSEventTypeOtherMouseUp || event.type==NSEventTypeKeyDown) {
    linkModifiers=event.modifierFlags; linkTime=NSProcessInfo.processInfo.systemUptime; linkWindow=event.windowNumber;
  }
  if(event.type==NSEventTypeLeftMouseDown || event.type==NSEventTypeLeftMouseUp || event.type==NSEventTypeKeyDown) {
    NSView *hit=nil;
    if(event.type==NSEventTypeKeyDown) {
      NSResponder *responder=event.window.firstResponder;
      if([responder isKindOfClass:NSView.class]) hit=(NSView *)responder;
    } else {
      hit=[event.window.contentView.superview hitTest:event.locationInWindow];
    }
    while(hit && ![hit isKindOfClass:PBWebView.class]) hit=hit.superview;
    PBWebView *webView=(PBWebView *)hit;
    if(event.type==NSEventTypeLeftMouseUp && webView) {
      NSView *root=event.window.contentView;
      NSPoint point=[root convertPoint:event.locationInWindow fromView:nil];
      NSRect bounds=root.bounds;
      webView.downloadClickPoint=NSMakePoint(point.x-NSMinX(bounds),
        root.isFlipped ? point.y-NSMinY(bounds) : NSMaxY(bounds)-point.y);
      webView.downloadClickWindowID=event.window.identifier;
      webView.downloadClickTime=NSProcessInfo.processInfo.systemUptime;
    } else if(event.type==NSEventTypeKeyDown) {
      webView.downloadClickWindowID=nil;
    }
    externalLinkInputView=webView;
    externalLinkInputTime=NSProcessInfo.processInfo.systemUptime;
  }
  CefScopedSendingEvent scope; [super sendEvent:event];
}
- (void)terminate:(id)sender {
  if([self.delegate respondsToSelector:@selector(suyeWillQuit)] && ![(id<SuyeQuitDelegate>)self.delegate suyeWillQuit]) return;
  [PBEngine requestQuit];
}
@end

@interface PBPrivateSession ()
- (CefRefPtr<CefRequestContext>)requestContext;
@end

#include "WebsitePermissions.h"

class Completion final : public CefCompletionCallback {
 public:
  explicit Completion(void (^block)(void)) : block_(block) {}
  void OnComplete() override { dispatch_async(dispatch_get_main_queue(),block_); }
 private: void (^block_)(void); IMPLEMENT_REFCOUNTING(Completion);
};
class CookieCompletion final : public CefDeleteCookiesCallback {
 public:
  explicit CookieCompletion(void (^block)(void)) : block_(block) {}
  void OnComplete(int) override { dispatch_async(dispatch_get_main_queue(),block_); }
 private: void (^block_)(void); IMPLEMENT_REFCOUNTING(CookieCompletion);
};
class FaviconCompletion final : public CefDownloadImageCallback {
 public:
  FaviconCompletion(PBWebView* view,CefRefPtr<CefBrowser> browser) : view_(view),browser_(browser),pageURL_(browser->GetMainFrame()->GetURL()) {}
  void OnDownloadImageFinished(const CefString&,int,CefRefPtr<CefImage> image) override {
    PBWebView* view=view_; if(!view || !browser_->IsValid() || !browser_->GetMainFrame() || browser_->GetMainFrame()->GetURL()!=pageURL_ || !image || image->IsEmpty()) return;
    int width=0,height=0; auto png=image->GetAsPNG(1.0f,true,width,height); if(!png || png->GetSize()>1024*1024) return;
    NSMutableData* data=[NSMutableData dataWithLength:png->GetSize()]; png->GetData(data.mutableBytes,data.length,0);
    [view.pageDelegate page:view iconChanged:[[NSImage alloc] initWithData:data]];
  }
 private: __weak PBWebView* view_; CefRefPtr<CefBrowser> browser_; CefString pageURL_; IMPLEMENT_REFCOUNTING(FaviconCompletion);
};
class ExtensionClient final : public CefClient, public CefLifeSpanHandler, public CefRequestHandler {
 public:
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,CefRefPtr<CefFrame> frame,CefRefPtr<CefRequest> request,bool,bool) override {
    if(!IsBookmarkServiceURL(request->GetURL())) return false;
    if(frame->IsMain()) {
      const auto current=frame->GetURL();
      // Older releases recorded the service page in Chromium's window session.
      // Close its restored tab, but keep an existing user page if it tried to navigate here.
      if(current.empty() || current=="about:blank" || IsBookmarkServiceURL(current)) browser->GetHost()->CloseBrowser(true);
    }
    return true;
  }
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    browsers[browser->GetIdentifier()]=browser;
    browser->GetHost()->SetAccessibilityState(STATE_ENABLED);
  }
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    browsers.erase(browser->GetIdentifier());
    if(extensionBrowser && extensionBrowser->IsSame(browser)) extensionBrowser=nullptr;
    if(quitting) dispatch_async(dispatch_get_main_queue(), ^{ ContinuePendingQuit(); });
  }
 private: IMPLEMENT_REFCOUNTING(ExtensionClient);
};
CefRefPtr<CefClient> EngineApp::GetDefaultClient() { return new ExtensionClient; }
@implementation PBEngine
+ (void)setBrowserTaskSampling:(BOOL)enabled {
  if (!self.ready || !CefCurrentlyOn(TID_UI)) return;
  if (!enabled) browserTaskManager = nullptr;
  else if (!browserTaskManager) browserTaskManager = CefTaskManager::GetTaskManager();
}
+ (NSArray<NSDictionary<NSString *, NSNumber *> *> *)browserTasks {
  if (!self.ready || !CefCurrentlyOn(TID_UI)) return @[];
  const auto manager = browserTaskManager;
  CefTaskManager::TaskIdList identifiers;
  if (!manager || !manager->GetTaskIdsList(identifiers)) return @[];
  NSMutableArray<NSDictionary<NSString *, NSNumber *> *> *rows = [NSMutableArray arrayWithCapacity:identifiers.size()];
  for (const auto identifier : identifiers) {
    CefTaskInfo info;
    if (!manager->GetTaskInfo(identifier, info)) continue;
    [rows addObject:@{@"id": @(identifier), @"type": @(info.type), @"memory": @(info.memory),
                      @"cpu": @(info.cpu_usage), @"killable": @(info.type != CEF_TASK_TYPE_BROWSER && info.is_killable)}];
  }
  return rows;
}
+ (BOOL)endBrowserTask:(int64_t)identifier {
  if (!self.ready || !CefCurrentlyOn(TID_UI)) return NO;
  const auto manager = browserTaskManager;
  CefTaskInfo info;
  return manager && manager->GetTaskInfo(identifier, info) && info.type != CEF_TASK_TYPE_BROWSER &&
      info.is_killable && manager->KillTask(identifier);
}
+ (void)setDiagnosticHandler:(void (^)(NSString *, NSString *, NSInteger))handler {
  diagnosticHandler=[handler copy];
}
+ (BOOL)startWithCachePath:(NSString *)path
                   locale:(NSString *)locale
               extensions:(NSArray<NSString *> *)extensions
          keychainAccount:(nullable NSString *)keychainAccount {
  loader = std::make_unique<CefScopedLibraryLoader>();
  if (!loader->LoadInMain()) {
    Diagnostics(@"error",@"engine.framework_load_failed");
    return NO;
  }
  [SuyeApplication sharedApplication];
  CefSettings settings;
  // Leave both defaults in place for profiles encrypted by older builds.
  if (keychainAccount) {
    CefString(&settings.keychain_service_name) = "Suye Safe Storage";
    CefString(&settings.keychain_account_name) = keychainAccount.UTF8String;
  }
  settings.no_sandbox = false;
  NSString *policyDomain=NSBundle.mainBundle.bundleIdentifier;
  if(policyDomain.length) CefString(&settings.chrome_policy_id)=policyDomain.UTF8String;
  CefString(&settings.root_cache_path) = path.UTF8String;
  CefString(&settings.cache_path) = [path stringByAppendingPathComponent:@"Default"].UTF8String;
  CefString(&settings.locale) = locale.UTF8String;
  CefString(&settings.log_file) = [path stringByAppendingPathComponent:@"chromium.log"].UTF8String;
  settings.log_severity = LOGSEVERITY_WARNING;
  settings.persist_session_cookies = true;
  NSMutableArray *paths=[extensions mutableCopy];
  NSString *adapter=[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"BookmarkAdapter"];
  if([[NSFileManager defaultManager] fileExistsAtPath:[adapter stringByAppendingPathComponent:@"manifest.json"]]) [paths addObject:adapter];
  extensionPaths=[paths componentsJoinedByString:@","].UTF8String;
  auto args = [[NSProcessInfo processInfo] arguments];
  std::vector<std::string> strings; for(NSString *arg in args) strings.push_back(arg.UTF8String);
  std::vector<char *> argv; for(auto& arg:strings) argv.push_back(arg.data());
  if(CefInitialize(CefMainArgs((int)argv.size(),argv.data()),settings,new EngineApp,nullptr)) return YES;
  const int code=CefGetExitCode();
  if(code==CEF_RESULT_CODE_NORMAL_EXIT_PROCESS_NOTIFIED) Diagnostics(@"info",@"engine.relaunch_forwarded",code);
  else Diagnostics(@"error",@"engine.initialize_failed",code);
  return NO;
}
+ (BOOL)openExtensionBrowserWithURL:(NSString *)url title:(NSString *)title {
  if(!ready || IsBookmarkServiceURL(url.UTF8String)) return NO;
  if(extensionBrowser) {
    if(extensionBrowser->GetMainFrame()->GetURL().ToString()!=std::string(url.UTF8String)) extensionBrowser->GetMainFrame()->LoadURL(url.UTF8String);
    NSView* view=(__bridge NSView*)extensionBrowser->GetHost()->GetWindowHandle(); view.window.title=title; [view.window makeKeyAndOrderFront:nil];
    return YES;
  }
  CefWindowInfo info; info.runtime_style=CEF_RUNTIME_STYLE_CHROME; info.bounds=CefRect(80,80,1100,760); CefString(&info.window_name)=title.UTF8String;
  CefBrowserSettings settings;
  extensionBrowser=CefBrowserHost::CreateBrowserSync(info,new ExtensionClient,url.UTF8String,settings,nullptr,nullptr);
  const bool opened=extensionBrowser && extensionBrowser->GetHost()->GetRuntimeStyle()==CEF_RUNTIME_STYLE_CHROME;
  if(!opened) Diagnostics(@"error",@"engine.extension_window_failed");
  return opened;
}
+ (BOOL)openCompatibilityWindowWithURL:(NSString *)url {
  if(!ready || ![SiteOrigin(url) hasPrefix:@"https://"] || IsBookmarkServiceURL(url.UTF8String)) return NO;
  CefWindowInfo info;
  info.runtime_style=CEF_RUNTIME_STYLE_CHROME;
  info.bounds=CefRect(80,80,1100,760);
  CefBrowserSettings settings;
  auto browser=CefBrowserHost::CreateBrowserSync(info,new ExtensionClient,url.UTF8String,settings,nullptr,nullptr);
  return browser && browser->GetHost()->GetRuntimeStyle()==CEF_RUNTIME_STYLE_CHROME;
}
+ (BOOL)pastePlainTextInFocusedBrowser {
  NSWindow *window=NSApp.keyWindow;
  NSResponder *responder=window.firstResponder;
  if(![responder isKindOfClass:NSView.class]) return NO;
  for(NSView *view=(NSView *)responder; view; view=view.superview) {
    if([view isKindOfClass:PBWebView.class]) return [(PBWebView *)view pastePlainText];
  }
  if(!extensionBrowser) return NO;
  NSView *view=(__bridge NSView *)extensionBrowser->GetHost()->GetWindowHandle();
  return view.window && view.window==window && PastePlainText(extensionBrowser);
}
+ (BOOL)handleExtensionCommand:(NSString *)command {
  for(const auto& entry:browsers) {
    auto host=entry.second->GetHost(); if(host->GetRuntimeStyle()!=CEF_RUNTIME_STYLE_CHROME) continue;
    NSView* view=(__bridge NSView*)host->GetWindowHandle();
    if(view.window && view.window==NSApp.keyWindow) {
      int identifier=cef_id_for_command_id_name(command.UTF8String);
      if(identifier>0 && host->CanExecuteChromeCommand(identifier)) host->ExecuteChromeCommand(identifier,CEF_WOD_CURRENT_TAB);
      return YES;
    }
  }
  return NO;
}
+ (NSArray<NSString *> *)configureWebsites:(NSDictionary *)preferences { return ConfigureWebsites(preferences); }
+ (void)setWebsitePermission:(NSString *)kind origin:(NSString *)origin policy:(NSString *)policy {
  if(ready && [SiteOrigin(origin) isEqual:origin] && [@[@"allow",@"block",@"default"] containsObject:policy]) ApplySitePolicy(origin,kind,policy);
}
+ (NSDictionary *)websiteConfiguration {
  if(!ready) return @{};
  auto context=CefRequestContext::GetGlobalContext(); auto value=context->GetPreference("profile.cookie_controls_mode");
  return @{@"blockThirdPartyCookies": @(value && value->GetInt()==1)};
}
+ (void)run { CefRunMessageLoop(); }
+ (BOOL)ready { return ready; }
+ (void)bookmarkRequest:(NSDictionary *)request completion:(void (^)(NSDictionary*,NSString*))completion {
  if(!NSThread.isMainThread) {
    dispatch_async(dispatch_get_main_queue(),^{ [PBEngine bookmarkRequest:request completion:completion]; }); return;
  }
  BookmarkTrace("native request");
  bool quitCleanup=quitting && quitCleanupRequest && bookmarkBrowser && browsers.size()==1 &&
    [request[@"op"] isEqual:@"clearBrowsingData"];
  if(!ready || (quitting && !quitCleanup)) { completion(nil,@"Bookmark service unavailable"); return; }
  if(!bookmarkCompletions) { bookmarkCompletions=[NSMutableDictionary dictionary]; bookmarkRequests=[NSMutableDictionary dictionary]; }
  NSString *key=[NSString stringWithFormat:@"%lu",(unsigned long)++bookmarkSequence];
  NSMutableDictionary *payload=[request mutableCopy]; payload[@"id"]=key;
  NSData *data=[NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
  if(!data) { completion(nil,@"Invalid bookmark request"); return; }
  NSString *json=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
  bookmarkCompletions[key]=[completion copy]; bookmarkRequests[key]=json;
  if(!bookmarkBrowser && !bookmarkWindow && !bookmarkCreating) {
    bookmarkCreating=true;
    CefBrowserSettings settings;
    // The unpacked adapter can still be registering when its host is created.
    auto view=CefBrowserView::CreateBrowserView(new BookmarkClient,"about:blank",settings,nullptr,nullptr,new BookmarkViewDelegate);
    bookmarkWindow=view ? CefWindow::CreateTopLevelWindow(new BookmarkWindowDelegate(view)) : nullptr;
    bookmarkCreating=false;
    if(!bookmarkWindow) {
      Diagnostics(@"error",@"bookmarks.adapter_create_failed");
      [bookmarkCompletions removeObjectForKey:key]; [bookmarkRequests removeObjectForKey:key];
      completion(nil,@"Cannot initialize bookmark service"); return;
    }
  }
  if(bookmarksReady) SendBookmarkRequest(json);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,120*NSEC_PER_SEC),dispatch_get_main_queue(),^{
    void (^block)(NSDictionary*,NSString*)=bookmarkCompletions[key];
    if(block) {
      Diagnostics(@"error",@"bookmarks.adapter_request_timeout");
      [bookmarkCompletions removeObjectForKey:key]; [bookmarkRequests removeObjectForKey:key]; block(nil,@"Bookmark request timed out");
    }
  });
}
+ (NSDictionary *)bookmarkServiceDiagnostics {
  CheckBookmarkHost(bookmarkWindow);
  return @{@"hostCount": @(bookmarkHostCount), @"visible": @(bookmarkWindow && bookmarkWindow->IsVisible()),
           @"everVisible": @(bookmarkHostWasVisible), @"everActive": @(bookmarkHostWasActive),
           @"chromeStyle": @(bookmarkBrowser && bookmarkBrowser->GetHost()->GetRuntimeStyle()==CEF_RUNTIME_STYLE_CHROME)};
}
+ (void)shutdown { browserTaskManager = nullptr; downloadCallbacks.clear(); downloadNames.clear(); automaticDownloadPaths.clear(); CefShutdown(); loader.reset(); }
+ (void)requestQuit {
  quitting=true;
  ContinuePendingQuit();
}
+ (void)setClearsWebsiteDataOnQuit:(BOOL)enabled { clearsWebsiteDataOnQuit=enabled; }
+ (void)cancelQuit { CancelPendingQuit(); }
+ (BOOL)cancelDownload:(uint32_t)identifier start:(int64_t)start session:(NSString *)session {
  auto it=downloadCallbacks.find(DownloadKey(session,identifier,start));
  if(it==downloadCallbacks.end()) return NO;
  it->second->Cancel(); return YES;
}
+ (BOOL)pauseDownload:(uint32_t)identifier start:(int64_t)start session:(NSString *)session {
  auto it=downloadCallbacks.find(DownloadKey(session,identifier,start));
  if(it==downloadCallbacks.end()) return NO;
  it->second->Pause(); return YES;
}
+ (BOOL)resumeDownload:(uint32_t)identifier start:(int64_t)start session:(NSString *)session {
  auto it=downloadCallbacks.find(DownloadKey(session,identifier,start));
  if(it==downloadCallbacks.end()) return NO;
  it->second->Resume(); return YES;
}
+ (NSString *)version { return [NSString stringWithFormat:@"%d.%d.%d.%d",CHROME_VERSION_MAJOR,CHROME_VERSION_MINOR,CHROME_VERSION_BUILD,CHROME_VERSION_PATCH]; }
+ (void)clearCookies:(void (^)(void))completion { CefCookieManager::GetGlobalManager(nullptr)->DeleteCookies("","",new CookieCompletion(completion)); }
+ (void)clearCache:(void (^)(void))completion { CefRequestContext::GetGlobalContext()->ClearHttpCache(new Completion(completion)); }
@end

static void ContinuePendingQuit() {
  if(!quitting) return;
  if(browsers.empty()) { CefQuitMessageLoop(); return; }
  if(browsers.count(quitBrowserID)) return;
  if(clearsWebsiteDataOnQuit && bookmarkBrowser && browsers.size()==1) {
    if(quitCleanupRequest) return;
    NSUUID *token=[NSUUID UUID];
    quitCleanupRequest=token;
    auto finish=^(BOOL succeeded) {
      if(!quitting || quitCleanupRequest!=token) return;
      quitCleanupRequest=nil;
      clearsWebsiteDataOnQuit=false;
      Diagnostics(succeeded ? @"info" : @"error",succeeded ? @"website.quit_cleanup_completed" : @"website.quit_cleanup_failed");
      ContinuePendingQuit();
    };
    [PBEngine bookmarkRequest:@{@"op":@"clearBrowsingData",@"since":@0,
      @"types":@[@"cookies",@"cache",@"localStorage",@"indexedDB",@"cacheStorage",@"fileSystems",@"serviceWorkers"]}
      completion:^(NSDictionary *response,NSString *error){ finish(!error && response!=nil); }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,8*NSEC_PER_SEC),dispatch_get_main_queue(), ^{ finish(NO); });
    return;
  }
  for(auto const& entry:browsers) {
    if(bookmarkBrowser && browsers.size()>1 && entry.first==bookmarkBrowser->GetIdentifier()) continue;
    quitBrowserID=entry.first;
    auto browser=entry.second;
    browser->GetHost()->CloseBrowser(false);
    return;
  }
}

class PlaybackObserver final : public CefDevToolsMessageObserver {
 public:
  explicit PlaybackObserver(PBWebView *view) : view_(view) {}

  void Start(CefRefPtr<CefBrowserHost> host) {
    Subscribe(host, nil);
  }

  void Reset() {
    playing_.clear();
    Publish();
  }

  bool OnDevToolsMessage(CefRefPtr<CefBrowser> browser,const void *bytes,size_t size) override {
    // Ignore unrelated DevTools payloads, which can include full-page captures.
    std::string_view message(static_cast<const char *>(bytes),size);
    if(message.find("\"Media.playerEventsAdded\"")==std::string_view::npos &&
       message.find("\"Target.attachedToTarget\"")==std::string_view::npos &&
       message.find("\"Target.detachedFromTarget\"")==std::string_view::npos) return false;
    NSData *data=[NSData dataWithBytes:bytes length:size];
    NSDictionary *event=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSString *method=event[@"method"];
    NSDictionary *params=event[@"params"];
    if([method isEqualToString:@"Target.attachedToTarget"]) {
      NSString *session=params[@"sessionId"];
      if(session.length && [params[@"targetInfo"][@"type"] isEqualToString:@"iframe"]) Subscribe(browser->GetHost(),session);
    } else if([method isEqualToString:@"Target.detachedFromTarget"]) {
      NSString *session=params[@"sessionId"];
      if(session.length) playing_.erase(session.UTF8String);
      Publish();
    } else if([method isEqualToString:@"Media.playerEventsAdded"]) {
      NSString *player=params[@"playerId"];
      if(!player.length) return false;
      NSString *sessionID=event[@"sessionId"] ?: @"";
      std::string session=sessionID.UTF8String;
      for(NSDictionary *entry in params[@"events"]) {
        NSData *value=[entry[@"value"] dataUsingEncoding:NSUTF8StringEncoding];
        if(!value) continue;
        NSDictionary *detail=[NSJSONSerialization JSONObjectWithData:value options:0 error:nil];
        NSString *state=detail[@"event"];
        if([state isEqualToString:@"kPlay"]) playing_[session].insert(player.UTF8String);
        // A looping player logs the end of each pass while staying in playback.
        // Non-looping HTML media transitions to pause at the end of the resource.
        else if([state isEqualToString:@"kPause"] || [state isEqualToString:@"kWebMediaPlayerDestroyed"]) {
          auto active=playing_.find(session);
          if(active!=playing_.end()) {
            active->second.erase(player.UTF8String);
            if(active->second.empty()) playing_.erase(active);
          }
        }
      }
      Publish();
    }
    return false;
  }

  void OnDevToolsAgentDetached(CefRefPtr<CefBrowser>) override { Reset(); }

 private:
  void Subscribe(CefRefPtr<CefBrowserHost> host, NSString *session) {
    // Out-of-process iframes have their own Media domain. Attach without pausing them.
    auto filter=CefListValue::Create();
    auto iframe=CefDictionaryValue::Create(), exclude=CefDictionaryValue::Create();
    iframe->SetString("type","iframe");
    exclude->SetBool("exclude",true);
    filter->SetDictionary(0,iframe);
    filter->SetDictionary(1,exclude);
    auto options=CefDictionaryValue::Create();
    options->SetBool("autoAttach",true);
    options->SetBool("waitForDebuggerOnStart",false);
    options->SetBool("flatten",true);
    options->SetList("filter",filter);
    if(!session) {
      host->ExecuteDevToolsMethod(0,"Media.enable",nullptr);
      host->ExecuteDevToolsMethod(0,"Target.setAutoAttach",options);
      return;
    }
    auto send=[&](const char *method,CefRefPtr<CefDictionaryValue> params) {
      auto command=CefDictionaryValue::Create();
      command->SetInt("id",++messageID_);
      command->SetString("sessionId",session.UTF8String);
      command->SetString("method",method);
      if(params) command->SetDictionary("params",params);
      auto value=CefValue::Create();
      value->SetDictionary(command);
      const auto payload=CefWriteJSON(value,JSON_WRITER_DEFAULT).ToString();
      host->SendDevToolsMessage(payload.data(),payload.size());
    };
    send("Media.enable",nullptr);
    send("Target.setAutoAttach",options);
  }

  void Publish() {
    const bool playing=!playing_.empty();
    if(playing==lastPlaying_) return;
    lastPlaying_=playing;
    PBWebView *view=view_;
    id<PBWebViewDelegate> delegate=view.pageDelegate;
    if([delegate respondsToSelector:@selector(page:mediaPlayingChanged:)]) [delegate page:view mediaPlayingChanged:playing];
  }

  __weak PBWebView *view_;
  std::map<std::string,std::set<std::string>> playing_;
  bool lastPlaying_=false;
  int messageID_=1000000000;
  IMPLEMENT_REFCOUNTING(PlaybackObserver);
};

class SuyeClient final : public CefClient, public CefLifeSpanHandler, public CefDisplayHandler,
 public CefPermissionHandler, public CefLoadHandler, public CefContextMenuHandler, public CefDownloadHandler, public CefFocusHandler, public CefFindHandler, public CefRequestHandler, public CefResourceRequestHandler, public CefJSDialogHandler {
 public:
  explicit SuyeClient(PBWebView *view, NSString *privateSessionID) : view_(view), privateSessionID_([privateSessionID copy]) {}
  SuyeClient(PBWebView *popup, NSString *privateSessionID, PBWebView *opener, NSString *url, bool background)
    : view_(popup), privateSessionID_([privateSessionID copy]), pendingPopup_(popup), popupOpener_(opener),
      popupURL_([url copy]), popupBackground_(background) {}
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override {return this;}
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override {return this;}
  CefRefPtr<CefLoadHandler> GetLoadHandler() override {return this;}
  CefRefPtr<CefContextMenuHandler> GetContextMenuHandler() override {return this;}
  CefRefPtr<CefDownloadHandler> GetDownloadHandler() override {return this;}
  CefRefPtr<CefFocusHandler> GetFocusHandler() override {return this;}
  CefRefPtr<CefFindHandler> GetFindHandler() override {return this;}
  CefRefPtr<CefRequestHandler> GetRequestHandler() override {return this;}
  CefRefPtr<CefJSDialogHandler> GetJSDialogHandler() override {return this;}
  CefRefPtr<CefPermissionHandler> GetPermissionHandler() override { return this; }
  void OnMediaAccessChange(CefRefPtr<CefBrowser>,bool video,bool audio) override {
    view_.capturingMedia=video || audio;
  }
  bool OnShowPermissionPrompt(CefRefPtr<CefBrowser> browser,uint64_t prompt,const CefString& origin,uint32_t permissions,CefRefPtr<CefPermissionPromptCallback> callback) override {
    NSArray *kinds=PermissionKinds(permissions);
    NSString *address=String(origin);
    const uint32_t singleRequest=CEF_PERMISSION_TYPE_LOCAL_NETWORK|CEF_PERMISSION_TYPE_LOOPBACK_NETWORK;
    RequestSitePermissions(view_,browser,address,kinds,prompt,permissions && !(permissions & ~singleRequest),
        ^(cef_permission_request_result_t result,BOOL once) {
      RespondToPermissionPrompt(browser,address,kinds,callback,result,once);
    }); return true;
  }
  void OnDismissPermissionPrompt(CefRefPtr<CefBrowser> browser,uint64_t prompt,cef_permission_request_result_t) override { CancelSitePrompts(browser->GetIdentifier(),prompt,false); }
  bool OnRequestMediaAccessPermission(CefRefPtr<CefBrowser> browser,CefRefPtr<CefFrame> frame,const CefString& origin,uint32_t permissions,CefRefPtr<CefMediaAccessCallback> callback) override {
    // Screen capture requires an OS source picker; never silently grant it here.
    if(!frame || !frame->IsMain() || (permissions & ~(CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE|CEF_MEDIA_PERMISSION_DEVICE_VIDEO_CAPTURE))) { callback->Cancel(); return true; }
    NSMutableArray *kinds=[NSMutableArray array];
    if(permissions&CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE) [kinds addObject:@"microphone"];
    if(permissions&CEF_MEDIA_PERMISSION_DEVICE_VIDEO_CAPTURE) [kinds addObject:@"camera"];
    RequestSitePermissions(view_,browser,String(origin),kinds,MediaPermissionPromptID,YES,
        ^(cef_permission_request_result_t result,BOOL) {
      if(result==CEF_PERMISSION_RESULT_ACCEPT) callback->Continue(permissions); else callback->Cancel();
    });
    return true;
  }
  bool previewLink(PBWebView *view, const CefString& address, bool gesture) {
    if(!view.previewEnabled || !gesture) return false;
    NSURL *url=[NSURL URLWithString:String(address)];
    if(!([url.scheme isEqualToString:@"https"] || [url.scheme isEqualToString:@"http"])) return false;
    NSEventModifierFlags modifier=[view.previewModifier isEqualToString:@"shift"] ? NSEventModifierFlagShift : [view.previewModifier isEqualToString:@"command"] ? NSEventModifierFlagCommand : [view.previewModifier isEqualToString:@"control"] ? NSEventModifierFlagControl : NSEventModifierFlagOption;
    const auto navigationModifiers=NSEventModifierFlagShift|NSEventModifierFlagCommand|NSEventModifierFlagControl|NSEventModifierFlagOption;
    bool modified=linkWindow==view.window.windowNumber && NSProcessInfo.processInfo.systemUptime-linkTime<1.5 && (linkModifiers&navigationModifiers)==modifier;
    return modified;
  }
  CefRefPtr<CefResourceRequestHandler> GetResourceRequestHandler(CefRefPtr<CefBrowser> browser,CefRefPtr<CefFrame> frame,
    CefRefPtr<CefRequest> request,bool navigation,bool download,const CefString&,bool&) override {
    if(browser && !download && (isFeishuScheme(String(request->GetURL())) || isCodeScheme(String(request->GetURL())))) return this;
    if(browser && !download && request->GetResourceType()!=RT_MAIN_FRAME) {
      auto main=browser->GetMainFrame();
      if(main && ShouldBlockContent(String(main->GetURL()),String(request->GetURL()))) return this;
    }
    return nullptr;
  }
  cef_return_value_t OnBeforeResourceLoad(CefRefPtr<CefBrowser> browser,CefRefPtr<CefFrame>,
    CefRefPtr<CefRequest> request,CefRefPtr<CefCallback>) override {
    auto main=browser ? browser->GetMainFrame() : nullptr;
    return main && request->GetResourceType()!=RT_MAIN_FRAME &&
      ShouldBlockContent(String(main->GetURL()),String(request->GetURL())) ? RV_CANCEL : RV_CONTINUE;
  }
  void OnProtocolExecution(CefRefPtr<CefBrowser> browser,CefRefPtr<CefFrame> frame,CefRefPtr<CefRequest> request,bool& allow) override {
    allow=false;
    if(!browser) return;
    const auto address=request->GetURL();
    const auto referrer=request->GetReferrerURL();
    CefRefPtr<SuyeClient> self(this);
    dispatch_async(dispatch_get_main_queue(),^{
      if(!browser->IsValid()) return;
      const auto source=externalSource(browser,frame,referrer);
      if(!self->handleCodeLink(browser,address,source,false)) self->handleFeishuLink(browser,frame,address,source,false);
    });
  }
  static bool isFeishuScheme(NSString *address) {
    NSString *scheme=[NSURL URLWithString:address].scheme.lowercaseString;
    return [@[@"feishu",@"lark",@"x-feishu",@"x-lark"] containsObject:scheme ?: @""];
  }
  static bool isCodeScheme(NSString *address) {
    NSString *scheme=[NSURL URLWithString:address].scheme.lowercaseString;
    return [scheme isEqual:@"vscode"] || [scheme isEqual:@"vscode-insiders"];
  }
  bool handleStandardExternal(CefRefPtr<CefFrame> frame,const CefString& address,bool gesture) {
    NSURL *url=[NSURL URLWithString:String(address)];
    NSString *scheme=url.scheme.lowercaseString;
    if(![scheme isEqual:@"mailto"] && ![scheme isEqual:@"tel"]) return false;
    PBWebView *view=view_;
    NSWindow *window=view.window;
    if(!frame || !frame->IsMain() || !SiteOrigin(String(frame->GetURL())) || !window || !window.isKeyWindow || window.attachedSheet) return true;
    if(!gesture) return true;
    NSDictionary *policies=[websitePolicies[@"externalProtocols"] isKindOfClass:NSDictionary.class] ? websitePolicies[@"externalProtocols"] : @{};
    NSString *policy=view.isPrivateBrowsing ? nil : policies[scheme];
    if([policy isEqual:@"block"]) return true;
    if([policy isEqual:@"open"]) { [NSWorkspace.sharedWorkspace openURL:url]; return true; }
    NSAlert *alert=[NSAlert new];
    alert.messageText=PageLabel(view,[scheme isEqual:@"mailto"] ? @"使用邮件应用打开链接？" : @"使用电话应用打开链接？");
    alert.informativeText=SiteOrigin(String(frame->GetURL()));
    [alert addButtonWithTitle:PageLabel(view,@"打开")];
    [alert addButtonWithTitle:PageLabel(view,@"取消")];
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response){
      if(response==NSAlertFirstButtonReturn) [NSWorkspace.sharedWorkspace openURL:url];
    }];
    return true;
  }
  static CefString externalSource(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString& referrer) {
    if(!referrer.empty()) return referrer;
    if(frame) {
      auto source=frame->GetURL();
      if(SiteOrigin(String(source))) return source;
      if(auto parent=frame->GetParent()) return parent->GetURL();
    }
    if(auto main=browser->GetMainFrame()) return main->GetURL();
    return {};
  }
  bool handleFeishuLink(CefRefPtr<CefBrowser> browser,CefRefPtr<CefFrame> frame,const CefString& target,const CefString& source,bool gesture) {
    NSString *address=String(target);
    NSURL *url=[NSURL URLWithString:address];
    const bool webLink=!isFeishuScheme(address);
    if(webLink && (!gesture || ![url.scheme.lowercaseString isEqualToString:@"https"])) return false;
    NSURL *referrer=[NSURL URLWithString:String(source)];
    NSString *host=referrer.host.lowercaseString;
    NSString *trustedDomain=FeishuTrustedDomain(referrer);
    PBWebView *view=view_;
    NSWindow *window=view.window;
    NSString *origin=FeishuOrigin(referrer);
    auto main=browser->GetMainFrame();
    NSString *topOrigin=main ? FeishuOrigin([NSURL URLWithString:String(main->GetURL())]) : nil;
    NSString *frameOrigin=frame && frame->IsValid() ? FeishuOrigin([NSURL URLWithString:String(frame->GetURL())]) : nil;
    if(webLink) {
      // Handle the document click before a new/background tab loses the opener's window.
      if(!window.isKeyWindow || window.attachedSheet) return false;
      url=FeishuChatAppLink(url,origin,frameOrigin,topOrigin,gesture);
      if(!url) return false;
    }
    const bool fromBits=[host isEqualToString:@"bits.bytedance.net"];
    const bool bitsOrigin=fromBits && IsBitsChatOrigin(origin,frameOrigin,topOrigin);
    const bool bitsChat=bitsOrigin && IsBitsChatRoute(url);
    NSString *scheme=url.scheme.lowercaseString;
    NSString *sourceClass=fromBits ? @"bits.bytedance.net" : trustedDomain ?: @"other";
    const bool canLog=view && !view.isPrivateBrowsing;
    auto report=^(NSString *reason) {
      if(canLog) Diagnostics(@"warning",[NSString stringWithFormat:@"external.feishu.%@.%@.%@",sourceClass,scheme,reason]);
    };
    if(!origin || (!trustedDomain && !bitsChat)) {
      report(bitsOrigin ? @"bits_route_rejected" : @"source_rejected");
      return true;
    }
    if(!url.host.length || url.user || url.password) { report(@"invalid_target"); return true; }
    if(!window.isKeyWindow) { report(@"inactive_window"); return true; }
    if(window.attachedSheet) { report(@"sheet_already_open"); return true; }
    NSWorkspace *workspace=NSWorkspace.sharedWorkspace;
    NSURL *application=[workspace URLForApplicationToOpenURL:url];
    NSBundle *applicationBundle=application ? [NSBundle bundleWithURL:application] : nil;
    NSString *identifier=applicationBundle.bundleIdentifier;
    auto localized=^(NSString *key) {
      NSBundle *bundle=[NSBundle bundleWithPath:[[NSBundle mainBundle] pathForResource:view.interfaceLanguage ofType:@"lproj"]];
      return [bundle localizedStringForKey:key value:key table:nil] ?: key;
    };
    NSAlert *alert=[NSAlert new];
    if(![@[@"com.bytedance.macos.feishu",@"com.bytedance.macos.lark",@"com.electron.lark",@"com.larksuite.suite"] containsObject:identifier ?: @""]) {
      report(application ? @"unrecognized_client" : @"client_not_found");
      if(webLink) return false;
      alert.messageText=localized(@"找不到可打开链接的飞书客户端");
      [alert addButtonWithTitle:localized(@"好")];
      [alert beginSheetModalForWindow:window completionHandler:nil];
      return true;
    }
    id<PBWebViewDelegate> delegate=view.pageDelegate;
    bool canRemember=!bitsChat && !privateSessionID_.length && [origin isEqualToString:topOrigin] &&
      [delegate respondsToSelector:@selector(page:allowsExternalApplication:scheme:origin:)] &&
      [delegate respondsToSelector:@selector(page:rememberExternalApplication:scheme:origin:)];
    bool recentlyClicked=externalLinkInputView==view && NSProcessInfo.processInfo.systemUptime-externalLinkInputTime<1.5;
    auto open=^{
      [workspace openURLs:@[url] withApplicationAtURL:application configuration:[NSWorkspaceOpenConfiguration configuration]
        completionHandler:^(NSRunningApplication *,NSError *error){ if(error) report(@"open_failed"); }];
    };
    if(canRemember && (gesture || recentlyClicked) &&
       [delegate page:view allowsExternalApplication:identifier scheme:scheme origin:origin]) {
      externalLinkInputView=nil;
      open();
      return true;
    }
    alert.messageText=localized(@"打开飞书客户端？");
    alert.informativeText=[NSString stringWithFormat:localized(@"%@ 请求在飞书客户端中打开链接。"),referrer.port ? origin : host];
    [alert addButtonWithTitle:localized(@"打开")];
    [alert addButtonWithTitle:localized(@"取消")];
    if(canRemember) [alert addButtonWithTitle:localized(@"始终允许此网站打开飞书")];
    __weak PBWebView *weakView=view;
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
      if(response==NSAlertFirstButtonReturn || (canRemember && response==NSAlertThirdButtonReturn)) {
        if(response==NSAlertThirdButtonReturn) {
          PBWebView *current=weakView;
          [current.pageDelegate page:current rememberExternalApplication:identifier scheme:scheme origin:origin];
        }
        open();
      }
    }];
    return true;
  }
  bool handleCodeLink(CefRefPtr<CefBrowser> browser,const CefString& target,const CefString& source,bool gesture) {
    NSString *address=String(target);
    if(!isCodeScheme(address)) return false;
    NSURL *url=[NSURL URLWithString:address];
    PBWebView *view=view_;
    NSWindow *window=view.window;
    NSString *origin=SiteOrigin(String(source));
    auto main=browser->GetMainFrame();
    NSString *topOrigin=main ? SiteOrigin(String(main->GetURL())) : nil;
    bool recentlyClicked=externalLinkInputView==view && NSProcessInfo.processInfo.systemUptime-externalLinkInputTime<1.5;
    if(!origin || ![origin isEqual:topOrigin] || (!gesture && !recentlyClicked) || !window.isKeyWindow ||
       window.attachedSheet || !url.host.length || url.user || url.password) return true;
    externalLinkInputView=nil;

    NSString *scheme=url.scheme.lowercaseString;
    const bool insiders=[scheme isEqual:@"vscode-insiders"];
    NSString *identifier=insiders ? @"com.microsoft.VSCodeInsiders" : @"com.microsoft.VSCode";
    NSString *name=insiders ? @"Visual Studio Code - Insiders" : @"Visual Studio Code";
    NSWorkspace *workspace=NSWorkspace.sharedWorkspace;
    NSURL *application=[workspace URLForApplicationToOpenURL:url];
    NSAlert *alert=[NSAlert new];
    if(!application || ![[NSBundle bundleWithURL:application].bundleIdentifier isEqual:identifier]) {
      alert.messageText=[NSString stringWithFormat:PageLabel(view,@"找不到可打开链接的 %@"),name];
      [alert addButtonWithTitle:PageLabel(view,@"好")];
      [alert beginSheetModalForWindow:window completionHandler:nil];
      return true;
    }
    auto open=^{
      [workspace openURLs:@[url] withApplicationAtURL:application configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
    };
    id<PBWebViewDelegate> delegate=view.pageDelegate;
    bool canRemember=!view.isPrivateBrowsing && [delegate respondsToSelector:@selector(page:allowsExternalApplication:scheme:origin:)] &&
      [delegate respondsToSelector:@selector(page:rememberExternalApplication:scheme:origin:)];
    if(canRemember && [delegate page:view allowsExternalApplication:identifier scheme:scheme origin:origin]) {
      open();
      return true;
    }
    alert.messageText=[NSString stringWithFormat:PageLabel(view,@"打开 %@？"),name];
    alert.informativeText=[NSString stringWithFormat:PageLabel(view,@"%@ 请求在关联的应用中打开此链接。"),origin];
    [alert addButtonWithTitle:PageLabel(view,@"打开")];
    [alert addButtonWithTitle:PageLabel(view,@"取消")];
    if(canRemember) {
      alert.showsSuppressionButton=YES;
      alert.suppressionButton.title=PageLabel(view,@"始终允许此网站打开此应用");
    }
    __weak PBWebView *weakView=view;
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
      if(response!=NSAlertFirstButtonReturn) return;
      PBWebView *current=weakView;
      if(canRemember && alert.suppressionButton.state==NSControlStateValueOn)
        [current.pageDelegate page:current rememberExternalApplication:identifier scheme:scheme origin:origin];
      open();
    }];
    return true;
  }
  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,CefRefPtr<CefFrame> frame,CefRefPtr<CefRequest> request,bool gesture,bool redirect) override {
    PBWebView *view=view_;
    const auto address=request->GetURL();
    if(IsBookmarkServiceURL(address)) return true;
    if(handleStandardExternal(frame,address,gesture && !redirect)) return true;
    if(isCodeScheme(String(address))) return handleCodeLink(browser,address,externalSource(browser,frame,request->GetReferrerURL()),gesture);
    if((isFeishuScheme(String(address)) || (gesture && request->GetMethod()=="GET")) &&
       handleFeishuLink(browser,frame,address,externalSource(browser,frame,request->GetReferrerURL()),gesture)) return true;
    if(frame->IsMain()) {
      id<PBWebViewDelegate> delegate=view.pageDelegate;
      if([delegate respondsToSelector:@selector(page:routeWebAppNavigation:canOpenInTab:)] &&
         [delegate page:view routeWebAppNavigation:String(address) canOpenInTab:request->GetMethod()=="GET"]) return true;
      const auto transition=request->GetTransitionType();
      // Leave initial loads, history traversal and form submissions in Chromium.
      if(gesture && (transition & TT_SOURCE_MASK)==TT_LINK && !(transition & (TT_DIRECT_LOAD_FLAG|TT_FORWARD_BACK_FLAG))) {
        const auto url=request->GetURL();
        if(!redirect && previewLink(view,url,true)) {
          [view.pageDelegate page:view openURL:String(url) preview:YES]; return true;
        }
        if(!redirect && request->GetMethod()=="GET" && [view.pageDelegate page:view routeResidentLink:String(url) newContext:NO background:NO]) return true;
      }
      CancelSitePrompts(browser->GetIdentifier());
    }
    return false;
  }
  bool OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,CefRefPtr<CefFrame> frame,const CefString& url,WindowOpenDisposition disposition,bool gesture) override {
    if(isCodeScheme(String(url))) return handleCodeLink(browser,url,externalSource(browser,frame,{}),gesture);
    if((gesture || isFeishuScheme(String(url))) && handleFeishuLink(browser,frame,url,externalSource(browser,frame,{}),gesture)) return true;
    if(disposition==CEF_WOD_NEW_FOREGROUND_TAB || disposition==CEF_WOD_NEW_BACKGROUND_TAB || disposition==CEF_WOD_NEW_POPUP || disposition==CEF_WOD_NEW_WINDOW) {
      PBWebView *view=view_;
      if(disposition==CEF_WOD_NEW_POPUP) return false;
      if(previewLink(view,url,gesture)) {
        [view.pageDelegate page:view openURL:String(url) preview:YES]; return true;
      }
      bool background=disposition==CEF_WOD_NEW_BACKGROUND_TAB;
      if([view.pageDelegate page:view routeResidentLink:String(url) newContext:YES background:background]) return true;
      if(gesture && (background || disposition==CEF_WOD_NEW_FOREGROUND_TAB))
        return [view.pageDelegate page:view openLinkAsTab:String(url) background:background];
    }
    return false;
  }
  bool OnBeforeUnloadDialog(CefRefPtr<CefBrowser>,const CefString&,bool,CefRefPtr<CefJSDialogCallback> callback) override {
    PBWebView *view=view_;
    NSWindow *window=view.window ?: view.closeConfirmationWindow;
    if(!window) { view.closeConfirmationWindow=nil; CancelPendingQuit(); [view.pageDelegate pageCloseCancelled:view]; callback->Continue(false,""); return true; }
    NSBundle *bundle=[NSBundle bundleWithPath:[[NSBundle mainBundle] pathForResource:view.interfaceLanguage ofType:@"lproj"]];
    auto text=^(NSString *key){ return [bundle localizedStringForKey:key value:key table:nil]; };
    NSAlert *alert=[NSAlert new]; alert.messageText=text(@"离开此网页？"); alert.informativeText=text(@"所做的更改可能尚未保存。");
    [alert addButtonWithTitle:text(@"留在此页")]; [alert addButtonWithTitle:text(@"离开")];
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response){
      view.closeConfirmationWindow=nil;
      bool leave=response==NSAlertSecondButtonReturn;
      if(!leave) { CancelPendingQuit(); [view.pageDelegate pageCloseCancelled:view]; }
      callback->Continue(leave,"");
    }]; return true;
  }
  void OnFindResult(CefRefPtr<CefBrowser>,int identifier,int count,const CefRect& rect,int ordinal,bool finalUpdate) override {
    PBWebView *view=view_;
    NSRect bounds=NSMakeRect(rect.x,rect.y,rect.width,rect.height);
    [view.pageDelegate page:view findResult:identifier count:count ordinal:ordinal matchBounds:bounds final:finalUpdate];
  }
  bool OnProcessMessageReceived(CefRefPtr<CefBrowser>,CefRefPtr<CefFrame> frame,CefProcessId source,CefRefPtr<CefProcessMessage> message) override {
    if(source!=PID_RENDERER || !frame->IsMain() || (message->GetName()!="Suye.PageColor" && message->GetName()!="Suye.ContentColor")) return false;
    NSString* value=String(message->GetArgumentList()->GetString(0));
    if(value.length==6 && [value rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"] invertedSet]].location==NSNotFound) { PBWebView* view=view_; if(message->GetName()=="Suye.ContentColor") [view.pageDelegate page:view contentColorChanged:value]; else [view.pageDelegate page:view colorChanged:value]; }
    return true;
  }
  void OnFaviconURLChange(CefRefPtr<CefBrowser> browser,const std::vector<CefString>& urls) override {
    if(!urls.empty()) browser->GetHost()->DownloadImage(urls.back(),true,32,false,new FaviconCompletion(view_,browser));
  }
  void OnGotFocus(CefRefPtr<CefBrowser>) override { PBWebView *view=view_; [view.pageDelegate pageFocused:view]; }
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    browsers[browser->GetIdentifier()]=browser;
    auto host=browser->GetHost();
    host->SetAccessibilityState(STATE_ENABLED);
    playback_=new PlaybackObserver(view_);
    playbackRegistration_=host->AddDevToolsMessageObserver(playback_);
    if(playbackRegistration_) playback_->Start(host);
    PBWebView *popup=pendingPopup_;
    if(!popup) return;
    pendingPopup_=nil;
    PBWebView *opener=popupOpener_;
    [popup attachBrowser:browser];
    if(![opener.pageDelegate page:opener adoptPopup:popup URL:popupURL_ background:popupBackground_]) {
      dispatch_async(dispatch_get_main_queue(),^{ browser->GetHost()->CloseBrowser(true); });
    }
  }
  bool DoClose(CefRefPtr<CefBrowser> browser) override {
    // An Alloy child view must be torn down after unload approval. Returning
    // false would close the entire native window, including its other tabs.
    if(closeApproved_) return true;
    closeApproved_=true;
    browser->GetHost()->SetAccessibilityState(STATE_DISABLED);
    NSView *child=(__bridge NSView *)browser->GetHost()->GetWindowHandle();
    dispatch_async(dispatch_get_main_queue(),^{
      NSWindow *window=child.window;
      NSResponder *focused=window.firstResponder;
      if([focused isKindOfClass:NSView.class] && [(NSView *)focused isDescendantOf:child]) [window makeFirstResponder:nil];
      // AppKit's focus/accessibility objects may retain the WebContents view.
      // Detach its children as well, so they cannot keep the CEF host view
      // alive in a half-closed state after unload has been approved.
      for(NSView *content in child.subviews.copy) [content removeFromSuperview];
      [child removeFromSuperview];
      browser->GetHost()->CloseBrowser(true);
    });
    return true;
  }
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    playbackRegistration_=nullptr;
    playback_=nullptr;
    CancelSitePrompts(browser->GetIdentifier());
    browsers.erase(browser->GetIdentifier());
    PBWebView *view=view_; [view browserClosed]; [view.pageDelegate pageClosed:view];
    if(quitting) dispatch_async(dispatch_get_main_queue(), ^{ ContinuePendingQuit(); });
  }
  bool OnBeforePopup(CefRefPtr<CefBrowser> browser,CefRefPtr<CefFrame> frame,int,const CefString& url,const CefString&,
    WindowOpenDisposition disposition,bool gesture,const CefPopupFeatures&,CefWindowInfo& info,CefRefPtr<CefClient>& client,
    CefBrowserSettings&,CefRefPtr<CefDictionaryValue>&,bool*) override {
    PBWebView *view=view_;
    if(!view.pageDelegate || handleStandardExternal(frame,url,gesture) || handleCodeLink(browser,url,externalSource(browser,frame,{}),gesture) ||
       handleFeishuLink(browser,frame,url,frame->GetURL(),gesture)) return true;
    const auto background=disposition==CEF_WOD_NEW_BACKGROUND_TAB;
    NSString *address=url.empty() ? @"about:blank" : String(url);
    NSURL *destination=[NSURL URLWithString:address];
    if(![@[@"http",@"https"] containsObject:destination.scheme.lowercaseString ?: @""] &&
       ![address isEqualToString:@"about:blank"]) return true;
    if(disposition!=CEF_WOD_NEW_POPUP && previewLink(view,url,gesture)) {
      [view.pageDelegate page:view openURL:address preview:YES];
      return true;
    }
    if(disposition!=CEF_WOD_NEW_POPUP && [view.pageDelegate page:view routeResidentLink:address newContext:YES background:background])
      return true;
    // A modified click can open a background WebContents before AppKit has a host window.
    const bool commandClick=linkWindow==view.window.windowNumber && (linkModifiers&NSEventModifierFlagCommand) &&
      NSProcessInfo.processInfo.systemUptime-linkTime<1.5;
    if(gesture && commandClick && (background || disposition==CEF_WOD_NEW_FOREGROUND_TAB) &&
       [view.pageDelegate page:view openLinkAsTab:address background:background]) return true;

    // Keep the original Chromium WebContents and opener for OAuth and window.close().
    PBWebView *popup=[[PBWebView alloc] initForPopupWithPrivateBrowsing:view.isPrivateBrowsing];
    info.SetAsChild((__bridge void *)popup,CefRect(0,0,900,700));
    info.runtime_style=CEF_RUNTIME_STYLE_ALLOY;
    client=new SuyeClient(popup,privateSessionID_,view,address,background);
    return false;
  }
  void OnTitleChange(CefRefPtr<CefBrowser>,const CefString& title) override {
    PBWebView *view=view_; [view.pageDelegate page:view titleChanged:String(title)];
  }
  void OnAddressChange(CefRefPtr<CefBrowser>,CefRefPtr<CefFrame> frame,const CefString& url) override {
    if(frame->IsMain()){ PBWebView *view=view_; [view.pageDelegate page:view addressChanged:String(url)]; }
  }
  void OnLoadStart(CefRefPtr<CefBrowser>,CefRefPtr<CefFrame> frame,TransitionType) override {
    PBWebView *view=view_;
    id<PBWebViewDelegate> delegate=view.pageDelegate;
    if(frame->IsMain()) {
      if(playback_) playback_->Reset();
      [view invalidateFindReveal];
      if([delegate respondsToSelector:@selector(pageDocumentStarted:)]) [delegate pageDocumentStarted:view];
    }
  }
  void OnLoadingStateChange(CefRefPtr<CefBrowser>,bool loading,bool back,bool forward) override {
    PBWebView *view=view_; [view.pageDelegate page:view loading:loading back:back forward:forward];
  }
  void OnLoadError(CefRefPtr<CefBrowser>,CefRefPtr<CefFrame> frame,ErrorCode code,const CefString& text,const CefString&) override {
    if(frame->IsMain() && code!=ERR_ABORTED){
      PBWebView *view=view_;
      if(!view.isPrivateBrowsing) Diagnostics(@"warning",@"page.navigation_failed",code);
      NSString *message=code==ERR_CONNECTION_REFUSED
        ? PageLabel(view,@"目标服务拒绝连接。请确认服务已启动、地址及端口正确，再重试。（-102）")
        : String(text);
      [view.pageDelegate page:view loadFailed:message];
    }
  }
  void OnRenderProcessTerminated(CefRefPtr<CefBrowser>,TerminationStatus status,int errorCode,const CefString&) override {
    if(playback_) playback_->Reset();
    PBWebView *view=view_;
    if(!view.isPrivateBrowsing) {
      Diagnostics(@"error",@"page.renderer_terminated",status);
      Diagnostics(@"error",@"page.renderer_exit_code",errorCode);
    }
    [view.pageDelegate page:view loadFailed:PageLabel(view,@"网页进程已退出。可重试加载此网页。")];
  }
  enum PageMenuCommand {
    PreviewLink=MENU_ID_USER_FIRST+1, SplitLink,
    PageBack, PageForward, PageReload, SavePage, PrintPage, ViewPageSource, InspectPage, TranslatePage, GoogleTranslatePage, CopyLinkToSelection, TranslateSelection
  };
  void OnBeforeContextMenu(CefRefPtr<CefBrowser> browser,CefRefPtr<CefFrame> frame,CefRefPtr<CefContextMenuParams> params,CefRefPtr<CefMenuModel> model) override {
    PBWebView *view=view_;
    const auto type=params->GetTypeFlags();
    if((type & (CM_TYPEFLAG_PAGE | CM_TYPEFLAG_FRAME)) &&
       !(type & (CM_TYPEFLAG_LINK | CM_TYPEFLAG_MEDIA | CM_TYPEFLAG_SELECTION | CM_TYPEFLAG_EDITABLE)) &&
       params->GetSelectionText().empty() &&
       (model->GetCount()==0 || model->GetIndexOf(MENU_ID_BACK)>=0)) {
      model->Clear();
      model->AddItem(PageBack,PageLabel(view,@"返回").UTF8String);
      model->SetEnabled(PageBack,browser->CanGoBack());
      model->AddItem(PageForward,PageLabel(view,@"前进").UTF8String);
      model->SetEnabled(PageForward,browser->CanGoForward());
      model->AddItem(PageReload,PageLabel(view,@"重新加载").UTF8String);
      model->AddSeparator();
      model->AddItem(SavePage,PageLabel(view,@"存储为…").UTF8String);
      model->SetEnabled(SavePage,!browser->IsLoading());
      model->AddItem(PrintPage,PageLabel(view,@"打印…").UTF8String);
      if(@available(macOS 15.0,*)) {
        id<PBWebViewDelegate> delegate=view.pageDelegate;
        NSString *title=[delegate respondsToSelector:@selector(translationMenuTitleForPage:)] ? [delegate translationMenuTitleForPage:view] : nil;
        if(title.length) model->AddItem(TranslatePage,title.UTF8String);
      } else if(GoogleTranslationURL(params->GetPageUrl(),view.interfaceLanguage)) {
        model->AddItem(GoogleTranslatePage,PageLabel(view,@"用 Google 翻译打开此页…").UTF8String);
      }
      model->AddSeparator();
      model->AddItem(ViewPageSource,PageLabel(view,@"显示网页源代码").UTF8String);
      model->AddItem(InspectPage,PageLabel(view,@"检查").UTF8String);
      return;
    }
    if(!params->GetLinkUrl().empty()){
      if([view.previewModifier isEqualToString:@"control"] && previewLink(view,params->GetLinkUrl(),true)) {
        model->Clear(); [view.pageDelegate page:view openURL:String(params->GetLinkUrl()) preview:YES]; return;
      }
      if(model->GetCount()) model->AddSeparator();
      model->AddItem(PreviewLink,PageLabel(view,@"预览链接").UTF8String);
      if([view.pageDelegate page:view canOpenLinkInSplit:String(params->GetLinkUrl())]) {
        model->AddItem(SplitLink,PageLabel(view,@"在右侧分屏打开").UTF8String);
      }
    }
    if(model->GetCount()) model->AddSeparator();
    if(frame && frame->IsMain() && !(type & CM_TYPEFLAG_EDITABLE) && !params->GetSelectionText().empty() &&
       params->GetSelectionText().ToString().size() <= 2048) {
      model->AddItem(CopyLinkToSelection,PageLabel(view,@"复制所选文字的链接").UTF8String);
      if(@available(macOS 15.0,*)) model->AddItem(TranslateSelection,PageLabel(view,@"翻译所选文字…").UTF8String);
    }
    model->AddItem(InspectPage,PageLabel(view,@"检查").UTF8String);
  }
  bool OnContextMenuCommand(CefRefPtr<CefBrowser> browser,CefRefPtr<CefFrame> frame,CefRefPtr<CefContextMenuParams> params,int command,EventFlags) override {
    PBWebView *view=view_;
    switch(command) {
      case PageBack: browser->GoBack(); return true;
      case PageForward: browser->GoForward(); return true;
      case PageReload: browser->Reload(); return true;
      case CopyLinkToSelection: {
        id<PBWebViewDelegate> delegate=view.pageDelegate;
        if(frame && frame->IsMain() && [delegate respondsToSelector:@selector(page:copyLinkToSelection:address:)])
          [delegate page:view copyLinkToSelection:String(params->GetSelectionText()) address:String(params->GetPageUrl())];
        return true;
      }
      case TranslateSelection: {
        id<PBWebViewDelegate> delegate=view.pageDelegate;
        if(frame && frame->IsMain() && [delegate respondsToSelector:@selector(page:translateSelection:address:)])
          [delegate page:view translateSelection:String(params->GetSelectionText()) address:String(params->GetPageUrl())];
        return true;
      }
      case SavePage: {
        dispatch_async(dispatch_get_main_queue(),^{ [view savePageArchive]; });
        return true;
      }
      case PrintPage: {
        dispatch_async(dispatch_get_main_queue(),^{ [view printPage]; });
        return true;
      }
      case ViewPageSource: if(frame && frame->IsValid()) frame->ViewSource(); return true;
      case TranslatePage: {
        id<PBWebViewDelegate> delegate=view.pageDelegate;
        if([delegate respondsToSelector:@selector(toggleTranslationForPage:)]) [delegate toggleTranslationForPage:view];
        return true;
      }
      case GoogleTranslatePage: {
        NSURL *url=GoogleTranslationURL(params->GetPageUrl(),view.interfaceLanguage);
        if(url) [view.pageDelegate page:view openURL:url.absoluteString preview:NO];
        return true;
      }
      case InspectPage: {
        CefWindowInfo info;
        info.runtime_style=CEF_RUNTIME_STYLE_CHROME;
        CefBrowserSettings settings;
        browser->GetHost()->ShowDevTools(info,new ExtensionClient,settings,CefPoint(params->GetXCoord(),params->GetYCoord()));
        return true;
      }
    }
    if(command==SplitLink) { [view.pageDelegate page:view openLinkInSplit:String(params->GetLinkUrl())]; return true; }
    if(command!=PreviewLink)return false;
    [view.pageDelegate page:view openURL:String(params->GetLinkUrl()) preview:YES]; return true;
  }
  bool CanDownload(CefRefPtr<CefBrowser>,const CefString& url,const CefString&) override {
    PBWebView *view=view_;
    if(previewLink(view,url,true)) { [view.pageDelegate page:view openURL:String(url) preview:YES]; return false; }
    return true;
  }
  bool OnBeforeDownload(CefRefPtr<CefBrowser>,CefRefPtr<CefDownloadItem> item,const CefString& suggested,CefRefPtr<CefBeforeDownloadCallback> callback) override {
    const auto identity=DownloadKey(privateSessionID_,item->GetId(),DownloadStart(item));
    downloadNames[identity]=suggested.ToString();
    PBWebView *view=view_;
    NSString *windowID=view.window.identifier;
    if(windowID.length) {
      DownloadOrigin origin{windowID.UTF8String};
      if([view.downloadClickWindowID isEqualToString:windowID] &&
         NSProcessInfo.processInfo.systemUptime-view.downloadClickTime<5.0) {
        origin.hasClick=true;
        origin.click=view.downloadClickPoint;
        view.downloadClickWindowID=nil;
      }
      downloadOrigins_[item->GetId()]=origin;
    }
    NSString *name=[String(suggested) lastPathComponent];
    if(!name.length || [@[@".",@"..",@"/"] containsObject:name]) name=@"download";
    NSString *directory=view.downloadDirectory;
    if(!directory.length) directory=[NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
    const bool ask=view.askDownloadLocation;
    NSString *path=ask ? [directory stringByAppendingPathComponent:name] : AvailableDownloadPath(directory,name);
    if(!ask) automaticDownloadPaths[identity]=path.UTF8String;
    callback->Continue(path.UTF8String,ask);
    return true;
  }
  void OnDownloadUpdated(CefRefPtr<CefBrowser>,CefRefPtr<CefDownloadItem> item,CefRefPtr<CefDownloadItemCallback> callback) override {
    if(!item->IsValid()) return;
    const int64_t startMilliseconds=DownloadStart(item);
    const auto identity=DownloadKey(privateSessionID_,item->GetId(),startMilliseconds);
    const auto reason=item->GetInterruptReason();
    const bool resumable=item->IsPaused() || (item->IsInterrupted() && item->GetReceivedBytes()>0 &&
        (reason==CEF_DOWNLOAD_INTERRUPT_REASON_NETWORK_FAILED || reason==CEF_DOWNLOAD_INTERRUPT_REASON_NETWORK_TIMEOUT ||
         reason==CEF_DOWNLOAD_INTERRUPT_REASON_NETWORK_DISCONNECTED || reason==CEF_DOWNLOAD_INTERRUPT_REASON_NETWORK_SERVER_DOWN ||
         reason==CEF_DOWNLOAD_INTERRUPT_REASON_SERVER_FAILED || reason==CEF_DOWNLOAD_INTERRUPT_REASON_SERVER_UNREACHABLE ||
         reason==CEF_DOWNLOAD_INTERRUPT_REASON_SERVER_CONTENT_LENGTH_MISMATCH));
    if(item->IsInProgress() || resumable) downloadCallbacks[identity]=callback;
    else { downloadCallbacks.erase(identity); automaticDownloadPaths.erase(identity); }
    NSString *status=item->IsComplete()?@"complete":item->IsCanceled()?@"cancelled":item->IsInterrupted()?@"failed":item->IsPaused()?@"paused":@"running";
    NSString *failure=@"下载失败";
    switch(reason) {
      case CEF_DOWNLOAD_INTERRUPT_REASON_FILE_FAILED:
      case CEF_DOWNLOAD_INTERRUPT_REASON_FILE_TRANSIENT_ERROR: failure=@"无法保存下载文件"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_FILE_NAME_TOO_LONG: failure=@"下载文件名过长"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_FILE_TOO_LARGE: failure=@"下载文件超过磁盘限制"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_FILE_VIRUS_INFECTED:
      case CEF_DOWNLOAD_INTERRUPT_REASON_FILE_BLOCKED:
      case CEF_DOWNLOAD_INTERRUPT_REASON_FILE_SECURITY_CHECK_FAILED: failure=@"下载被安全检查阻止"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_FILE_TOO_SHORT:
      case CEF_DOWNLOAD_INTERRUPT_REASON_FILE_HASH_MISMATCH:
      case CEF_DOWNLOAD_INTERRUPT_REASON_SERVER_CONTENT_LENGTH_MISMATCH: failure=@"下载文件不完整或校验失败"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_FILE_SAME_AS_SOURCE: failure=@"下载源与目标文件相同"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_NETWORK_FAILED: failure=@"下载网络错误"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_NETWORK_INVALID_REQUEST: failure=@"下载请求无效"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_NETWORK_SERVER_DOWN:
      case CEF_DOWNLOAD_INTERRUPT_REASON_SERVER_FAILED:
      case CEF_DOWNLOAD_INTERRUPT_REASON_SERVER_UNREACHABLE: failure=@"下载服务器暂时不可用"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_SERVER_NO_RANGE: failure=@"服务器不支持继续下载"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_SERVER_BAD_CONTENT: failure=@"下载响应无效"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_SERVER_CROSS_ORIGIN_REDIRECT: failure=@"下载重定向被拒绝"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_USER_SHUTDOWN:
      case CEF_DOWNLOAD_INTERRUPT_REASON_CRASH: failure=@"下载因应用退出而中断"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_FILE_NO_SPACE: failure=@"磁盘空间不足"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_FILE_ACCESS_DENIED: failure=@"无法写入下载位置"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_NETWORK_TIMEOUT: failure=@"下载连接超时"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_NETWORK_DISCONNECTED: failure=@"网络连接已断开"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_SERVER_UNAUTHORIZED:
      case CEF_DOWNLOAD_INTERRUPT_REASON_SERVER_FORBIDDEN: failure=@"服务器拒绝下载，请重新登录或检查权限"; break;
      case CEF_DOWNLOAD_INTERRUPT_REASON_SERVER_CERT_PROBLEM: failure=@"下载服务器证书无效"; break;
      default: break;
    }
    auto suggested=item->GetSuggestedFileName();
    if(suggested.empty() && downloadNames.contains(identity)) suggested=downloadNames[identity];
    const auto origin=downloadOrigins_.find(item->GetId());
    NSString *windowID=origin==downloadOrigins_.end() ? (view_.window.identifier ?: @"") : @(origin->second.window.c_str());
    NSMutableDictionary *data=[@{@"id":@(item->GetId()),@"url":String(item->GetOriginalUrl()),@"name":String(suggested),
      @"startMilliseconds":@(startMilliseconds),@"resumable":@(resumable),
      @"path":String(item->GetFullPath()),@"received":@(item->GetReceivedBytes()),@"total":@(item->GetTotalBytes()),
      @"status":status,@"failure":failure,@"privateSession":privateSessionID_ ?: @"",@"window":windowID} mutableCopy];
    if(origin!=downloadOrigins_.end() && origin->second.hasClick) {
      data[@"clickPoint"]=[NSValue valueWithPoint:origin->second.click];
    }
    // A download may outlive the tab that started it. Its state belongs to the
    // app, rather than the weak PBWebView delegate.
    [[NSNotificationCenter defaultCenter] postNotificationName:@"SuyeDownloadUpdated" object:nil userInfo:data];
    if(!item->IsInProgress() && !resumable) {
      downloadNames.erase(identity);
      downloadOrigins_.erase(item->GetId());
    }
  }
 private:
  bool closeApproved_=false;
  struct DownloadOrigin {
    std::string window;
    NSPoint click{};
    bool hasClick=false;
  };
  std::map<uint32_t,DownloadOrigin> downloadOrigins_;
  __weak PBWebView *view_;
  NSString *privateSessionID_;
  PBWebView *pendingPopup_=nil;
  __weak PBWebView *popupOpener_=nil;
  NSString *popupURL_=nil;
  bool popupBackground_=false;
  CefRefPtr<PlaybackObserver> playback_;
  CefRefPtr<CefRegistration> playbackRegistration_;
  IMPLEMENT_REFCOUNTING(SuyeClient);
};
// Capture the existing compositor surface without navigating, focusing, or
// moving the browser. Each observer unregisters on completion or timeout.
class PageImageObserver final : public CefDevToolsMessageObserver {
 public:
  explicit PageImageObserver(void (^completion)(NSData *, BOOL)) : completion_([completion copy]) {}
  CefRefPtr<CefRegistration> registration;
  void Begin(CefRefPtr<CefBrowserHost> host, bool fullPage, bool thumbnail) {
    registration=host->AddDevToolsMessageObserver(this);
    if(fullPage) {
      measuring_=true;
      messageID_=host->ExecuteDevToolsMethod(0,"Page.getLayoutMetrics",nullptr);
    } else RequestImage(host,thumbnail,nullptr);
    if(!messageID_) Finish(nil);
  }
  void Finish(NSData *image, BOOL tooLarge=NO) {
    if(!completion_) return;
    auto reply=completion_; completion_=nil; registration=nullptr; reply(image,tooLarge);
  }
  void OnDevToolsMethodResult(CefRefPtr<CefBrowser> browser,int message_id,bool success,const void *result,size_t size) override {
    if(message_id!=messageID_ || !completion_) return;
    if(!success || !result || !size || size>80*1024*1024) { Finish(nil,size>80*1024*1024); return; }
    id json=[NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:result length:size] options:0 error:nil];
    if(![json isKindOfClass:NSDictionary.class]) { Finish(nil); return; }
    if(measuring_) {
      measuring_=false;
      id content=json[@"cssContentSize"];
      if(![content isKindOfClass:NSDictionary.class]) { Finish(nil); return; }
      auto clip=CefDictionaryValue::Create();
      for(NSString *key in @[@"x",@"y",@"width",@"height"]) {
        id value=content[key];
        if(![value isKindOfClass:NSNumber.class] || !std::isfinite([value doubleValue])) { Finish(nil); return; }
        clip->SetDouble(key.UTF8String,[value doubleValue]);
      }
      const double width=clip->GetDouble("width"), height=clip->GetDouble("height");
      if(width<1 || height<1) { Finish(nil); return; }
      // Bound compositor allocation before asking Chromium to render the whole document.
      if(width>8000 || height>8000 || width*height>8000000) { Finish(nil,YES); return; }
      clip->SetDouble("scale",1);
      RequestImage(browser->GetHost(),false,clip);
      if(!messageID_) Finish(nil);
      return;
    }
    id encoded=json[@"data"];
    Finish([encoded isKindOfClass:NSString.class] ? [[NSData alloc] initWithBase64EncodedString:encoded options:0] : nil);
  }
 private:
  void RequestImage(CefRefPtr<CefBrowserHost> host,bool thumbnail,CefRefPtr<CefDictionaryValue> clip) {
    auto params=CefDictionaryValue::Create();
    params->SetString("format",thumbnail ? "jpeg" : "png");
    if(thumbnail) params->SetInt("quality",65);
    params->SetBool("fromSurface",true);
    params->SetBool("captureBeyondViewport",!!clip);
    if(clip) params->SetDictionary("clip",clip);
    messageID_=host->ExecuteDevToolsMethod(0,"Page.captureScreenshot",params);
  }
  int messageID_=0;
  bool measuring_=false;
  void (^completion_)(NSData *, BOOL);
  IMPLEMENT_REFCOUNTING(PageImageObserver);
};
class SiteElementObserver final : public CefDevToolsMessageObserver {
 public:
  explicit SiteElementObserver(void (^completion)(NSString *)) : completion_([completion copy]) {}
  CefRefPtr<CefRegistration> registration;
  int messageID = 0;
  void Finish(NSString *selector) {
    if(!completion_) return;
    auto reply=completion_; completion_=nil; registration=nullptr; reply(selector);
  }
  void OnDevToolsMethodResult(CefRefPtr<CefBrowser>,int resultID,bool success,const void *result,size_t size) override {
    if(resultID!=messageID || !completion_) return;
    if(!success || !result || !size || size>8192) { Finish(nil); return; }
    id json=[NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:result length:size] options:0 error:nil];
    id remote=[json isKindOfClass:NSDictionary.class] ? json[@"result"] : nil;
    id value=[remote isKindOfClass:NSDictionary.class] ? remote[@"value"] : nil;
    Finish([value isKindOfClass:NSString.class] ? value : nil);
  }
 private:
  void (^completion_)(NSString *);
  IMPLEMENT_REFCOUNTING(SiteElementObserver);
};
class IsolatedPageEvaluation final : public CefDevToolsMessageObserver {
 public:
  explicit IsolatedPageEvaluation(std::string expression,bool userGesture,BOOL (^shouldEvaluate)(void),void (^completion)(NSDictionary *))
    : expression_(std::move(expression)), userGesture_(userGesture), shouldEvaluate_([shouldEvaluate copy]), completion_([completion copy]) {}
  void Begin(CefRefPtr<CefBrowserHost> host) {
    registration_=host->AddDevToolsMessageObserver(this);
    Send(host,Step::Frame,"Page.getFrameTree",nullptr);
  }
  void Finish(NSDictionary *value) {
    if(!completion_) return;
    auto reply=completion_; completion_=nil;
    registration_=nullptr; expression_.clear();
    reply(value);
  }
  void OnDevToolsMethodResult(CefRefPtr<CefBrowser> browser,int resultID,bool success,const void *result,size_t size) override {
    if(resultID!=messageID_ || !completion_) return;
    if((shouldEvaluate_ && !shouldEvaluate_()) || !success || !result || !size || size>4*1024*1024) { Finish(nil); return; }
    id payload=[NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:result length:size] options:0 error:nil];
    if(![payload isKindOfClass:NSDictionary.class]) { Finish(nil); return; }
    auto params=CefDictionaryValue::Create();
    switch(step_) {
      case Step::Frame: {
        id tree=payload[@"frameTree"];
        id frame=[tree isKindOfClass:NSDictionary.class] ? tree[@"frame"] : nil;
        id identifier=[frame isKindOfClass:NSDictionary.class] ? frame[@"id"] : nil;
        if(![identifier isKindOfClass:NSString.class]) { Finish(nil); return; }
        params->SetString("frameId",[identifier UTF8String]);
        params->SetString("worldName","Suye Page Tools");
        Send(browser->GetHost(),Step::World,"Page.createIsolatedWorld",params);
        return;
      }
      case Step::World: {
        id context=payload[@"executionContextId"];
        if(![context isKindOfClass:NSNumber.class]) { Finish(nil); return; }
        params->SetInt("contextId",[context intValue]);
        params->SetString("expression",expression_);
        params->SetBool("returnByValue",true);
        params->SetBool("awaitPromise",true);
        if(userGesture_) params->SetBool("userGesture",true);
        Send(browser->GetHost(),Step::Evaluate,"Runtime.evaluate",params);
        return;
      }
      case Step::Evaluate: {
        id remote=payload[@"result"];
        id value=[remote isKindOfClass:NSDictionary.class] ? remote[@"value"] : nil;
        Finish([value isKindOfClass:NSDictionary.class] ? value : nil);
        return;
      }
    }
  }
 private:
  enum class Step { Frame, World, Evaluate };
  void Send(CefRefPtr<CefBrowserHost> host,Step step,const char *method,CefRefPtr<CefDictionaryValue> params) {
    step_=step; messageID_=host->ExecuteDevToolsMethod(0,method,params);
    if(!messageID_) Finish(nil);
  }
  std::string expression_;
  bool userGesture_;
  BOOL (^shouldEvaluate_)(void);
  void (^completion_)(NSDictionary *);
  CefRefPtr<CefRegistration> registration_;
  Step step_=Step::Frame;
  int messageID_=0;
  IMPLEMENT_REFCOUNTING(IsolatedPageEvaluation);
};
class PageArchiveObserver final : public CefDevToolsMessageObserver {
 public:
  explicit PageArchiveObserver(void (^completion)(NSData *)) : completion_([completion copy]) {}
  void Begin(CefRefPtr<CefBrowserHost> host) {
    registration_=host->AddDevToolsMessageObserver(this);
    messageID_=host->ExecuteDevToolsMethod(0,"Page.captureSnapshot",nullptr);
    if(!messageID_) Finish(nil);
  }
  void Finish(NSData *data) {
    if(!completion_) return;
    auto reply=completion_; completion_=nil; registration_=nullptr; reply(data);
  }
  void OnDevToolsMethodResult(CefRefPtr<CefBrowser>,int messageID,bool success,const void *result,size_t size) override {
    if(messageID!=messageID_ || !completion_) return;
    if(!success || !result || !size || size>80*1024*1024) { Finish(nil); return; }
    id json=[NSJSONSerialization JSONObjectWithData:[NSData dataWithBytesNoCopy:const_cast<void *>(result) length:size freeWhenDone:NO] options:0 error:nil];
    id archive=[json isKindOfClass:NSDictionary.class] ? json[@"data"] : nil;
    Finish([archive isKindOfClass:NSString.class] ? [archive dataUsingEncoding:NSUTF8StringEncoding] : nil);
  }
 private:
  CefRefPtr<CefRegistration> registration_;
  int messageID_=0;
  void (^completion_)(NSData *);
  IMPLEMENT_REFCOUNTING(PageArchiveObserver);
};
class NavigationHistoryVisitor final : public CefNavigationEntryVisitor {
 public:
  using Completion = void (^)(NSArray<NSString *> *,NSInteger);
  explicit NavigationHistoryVisitor(Completion completion) : completion_([completion copy]), titles_([NSMutableArray array]) {}
  void Finish() {
    if(!completion_) return;
    auto reply=completion_; completion_=nil;
    NSArray *titles=[titles_ copy];
    NSInteger index=currentIndex_;
    dispatch_async(dispatch_get_main_queue(),^{ reply(titles,index); });
  }
  bool Visit(CefRefPtr<CefNavigationEntry> entry,bool current,int index,int total) override {
    if(!completion_) return false;
    if(current) currentIndex_=index;
    NSString *title=String(entry->GetTitle());
    [titles_ addObject:title.length ? title : String(entry->GetDisplayURL())];
    if(index+1==total) Finish();
    return true;
  }
 private:
  Completion completion_;
  NSMutableArray<NSString *> *titles_;
  int currentIndex_=-1;
  IMPLEMENT_REFCOUNTING(NavigationHistoryVisitor);
};
static std::string SiteScript(const char *script, NSArray *arguments) {
  NSData *data=[NSJSONSerialization dataWithJSONObject:arguments options:0 error:nil];
  if(!data) return {};
  return std::string(script)+"("+std::string(static_cast<const char *>(data.bytes),data.length)+")";
}
@implementation PBPrivateSession {
  CefRefPtr<CefRequestContext> _context;
}
- (instancetype)init {
  self=[super init];
  if(self) {
    _identifier=NSUUID.UUID.UUIDString;
    if(ready) {
      CefRequestContextSettings settings;
      _context=CefRequestContext::CreateContext(settings,nullptr);
      if(_context) {
        if(!privateWebsiteSessions) privateWebsiteSessions=[NSHashTable weakObjectsHashTable];
        [privateWebsiteSessions addObject:self];
        NSString *languages=PrivateWebsiteLanguages(websitePolicies[@"languages"]);
        if(languages.length && !SetWebsiteLanguages(_context,languages))
          Diagnostics(@"warning",@"website.language_preferences_failed");
      }
    }
  }
  return self;
}
- (CefRefPtr<CefRequestContext>)requestContext { return _context; }
@end

@implementation PBWebView {
  CefRefPtr<CefBrowser> _browser;
  CefRefPtr<SuyeClient> _client;
  NSString *_websiteAppearance;
  NSUInteger _findRevealGeneration;
}
- (instancetype)initWithURL:(NSString *)url {
  return [self initWithURL:url privateSession:nil];
}
- (instancetype)initForPopupWithPrivateBrowsing:(BOOL)privateBrowsing {
  self=[super initWithFrame:NSMakeRect(0,0,900,700)];
  if(self) {
    self.wantsLayer=YES; _interfaceLanguage=@"zh-Hans"; _previewModifier=@"shift";
    _downloadDirectory=[NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
    _askDownloadLocation=NO;
    _privateBrowsing=privateBrowsing;
  }
  return self;
}
- (instancetype)initWithURL:(NSString *)url privateSession:(PBPrivateSession *)session {
  self=[self initForPopupWithPrivateBrowsing:session!=nil];
  if(!self) return nil;
  auto context=session ? [session requestContext] : nullptr;
  if(session && (!context || context->IsGlobal() || !context->GetCachePath().empty())) {
    Diagnostics(@"error",@"engine.private_context_failed");
    return self;
  }
  CefWindowInfo info; info.SetAsChild((__bridge void *)self,CefRect(0,0,900,700));
  info.runtime_style=CEF_RUNTIME_STYLE_ALLOY;
  _client=new SuyeClient(self,session.identifier); CefBrowserSettings settings;
  [self attachBrowser:CefBrowserHost::CreateBrowserSync(info,_client,url.UTF8String,settings,nullptr,context)];
  if(!_browser) Diagnostics(@"error",@"engine.browser_create_failed");
  return self;
}
- (BOOL)pastePlainText {
  return PastePlainText(_browser);
}
- (void)attachBrowser:(CefRefPtr<CefBrowser>)browser {
  _browser=browser;
  if(!browser) return;
  NSView *child=(__bridge NSView *)browser->GetHost()->GetWindowHandle();
  child.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable; child.frame=self.bounds;
}
- (BOOL)isLoading { return _browser && _browser->IsLoading(); }
- (void)viewWillMoveToWindow:(NSWindow *)window {
  if(_browser && self.window && self.window!=window) CancelSitePrompts(_browser->GetIdentifier());
  [super viewWillMoveToWindow:window];
}
- (void)loadURL:(NSString *)url {if(_browser)_browser->GetMainFrame()->LoadURL(url.UTF8String);}
- (void)downloadURL:(NSString *)url {
  self.downloadClickWindowID=nil;
  if(_browser) _browser->GetHost()->StartDownload(url.UTF8String);
}
- (void)goBack {if(_browser)_browser->GoBack();}
- (void)goForward {if(_browser)_browser->GoForward();}
- (void)navigationHistory:(void (^)(NSArray<NSString *> *,NSInteger))completion {
  if(!_browser) { completion(@[],-1); return; }
  CefRefPtr<NavigationHistoryVisitor> visitor=new NavigationHistoryVisitor(completion);
  _browser->GetHost()->GetNavigationEntries(visitor,false);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),dispatch_get_main_queue(),^{ visitor->Finish(); });
}
- (void)goToHistoryOffset:(int)offset {
  if(!_browser || !offset || offset < -24 || offset > 24) return;
  if(offset==-1) { _browser->GoBack(); return; }
  if(offset==1) { _browser->GoForward(); return; }
  // CEF exposes the history snapshot but only single-step native navigation.
  if(auto frame=_browser->GetMainFrame())
    frame->ExecuteJavaScript("window.history.go("+std::to_string(offset)+")",frame->GetURL(),0);
}
- (void)reload {if(_browser)_browser->Reload();}
- (void)stop {if(_browser)_browser->StopLoad();}
- (void)closePage {[self closePageWithConfirmationWindow:nil];}
- (void)closePageWithConfirmationWindow:(NSWindow *)window {
  self.closeConfirmationWindow=window;
  if(_browser)_browser->GetHost()->CloseBrowser(false);
}
- (void)setPageZoom:(double)factor {if(_browser)_browser->GetHost()->SetZoomLevel(std::log(factor)/std::log(1.2));}
- (void)setWebsiteAppearance:(NSString *)appearance {
  if(!_browser || [_websiteAppearance isEqual:appearance]) return;
  _websiteAppearance=[appearance copy];
  auto params=CefDictionaryValue::Create(); auto features=CefListValue::Create();
  if([appearance isEqual:@"light"] || [appearance isEqual:@"dark"]) {
    auto feature=CefDictionaryValue::Create(); feature->SetString("name","prefers-color-scheme"); feature->SetString("value",appearance.UTF8String); features->SetDictionary(0,feature);
  }
  params->SetList("features",features);
  _browser->GetHost()->ExecuteDevToolsMethod(0,"Emulation.setEmulatedMedia",params);
}
- (void)applySiteAppearanceForOrigin:(NSString *)origin css:(NSString *)css {
  if(!_browser) return;
  auto frame=_browser->GetMainFrame();
  auto script=SiteScript(kApplySiteAppearance,@[origin,css]);
  if(frame && !script.empty()) frame->ExecuteJavaScript(script,frame->GetURL(),0);
}
- (void)pickSiteElementForOrigin:(NSString *)origin completion:(void (^)(NSString *))completion {
  auto script=SiteScript(kPickSiteElement,@[origin]);
  if(!_browser || script.empty()) { completion(nil); return; }
  auto host=_browser->GetHost();
  CefRefPtr<SiteElementObserver> observer=new SiteElementObserver(completion);
  observer->registration=host->AddDevToolsMessageObserver(observer);
  auto params=CefDictionaryValue::Create();
  params->SetString("expression",script);
  params->SetBool("awaitPromise",true);
  params->SetBool("returnByValue",true);
  observer->messageID=host->ExecuteDevToolsMethod(0,"Runtime.evaluate",params);
  if(!observer->messageID) { observer->Finish(nil); return; }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,27*NSEC_PER_SEC),dispatch_get_main_queue(),^{ observer->Finish(nil); });
}
- (void)evaluatePageScript:(std::string)script userGesture:(BOOL)userGesture shouldEvaluate:(BOOL (^)(void))shouldEvaluate completion:(void (^)(NSDictionary *))completion {
  if(!_browser || script.empty()) { completion(nil); return; }
  CefRefPtr<IsolatedPageEvaluation> observer=new IsolatedPageEvaluation(std::move(script),userGesture,shouldEvaluate,completion);
  observer->Begin(_browser->GetHost());
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,8*NSEC_PER_SEC),dispatch_get_main_queue(),^{ observer->Finish(nil); });
}
- (void)evaluatePageScript:(std::string)script userGesture:(BOOL)userGesture completion:(void (^)(NSDictionary *))completion {
  [self evaluatePageScript:std::move(script) userGesture:userGesture shouldEvaluate:nil completion:completion];
}
- (void)evaluatePageScript:(std::string)script completion:(void (^)(NSDictionary *))completion {
  [self evaluatePageScript:std::move(script) userGesture:NO completion:completion];
}
- (void)fillAddressForOrigin:(NSString *)origin values:(NSDictionary<NSString *, NSString *> *)values completion:(void (^)(BOOL))completion {
  if(!_browser || self.isPrivateBrowsing || _browser->IsLoading() || ![origin hasPrefix:@"https://"]) { completion(NO); return; }
  auto frame=_browser->GetMainFrame();
  if(!frame || ![SiteOrigin(String(frame->GetURL())) isEqual:origin]) { completion(NO); return; }
  [self evaluatePageScript:SiteScript(kFillAddress,@[origin,values]) completion:^(NSDictionary *result) {
    completion([result[@"filled"] isEqual:@YES]);
  }];
}
- (void)readWebAppManifest:(void (^)(NSDictionary *))completion {
  if(self.isPrivateBrowsing || !_browser || _browser->IsLoading()) { completion(nil); return; }
  static constexpr char script[]=R"JS((async () => {
    const link = document.querySelector('link[rel~="manifest"]');
    if (!window.isSecureContext || location.protocol !== 'https:' || !link) return null;
    const url = new URL(link.href);
    if (url.origin !== location.origin || url.username || url.password) return null;
    const response = await fetch(url, {credentials: 'same-origin', redirect: 'error', signal: AbortSignal.timeout(4500)});
    if (!response.ok || !response.body) return null;
    const reader = response.body.getReader();
    const decoder = new TextDecoder();
    let data = '', size = 0;
    try {
      for (;;) {
        const {done, value} = await reader.read();
        if (done) break;
        size += value.byteLength;
        if (size > 65536) return null;
        data += decoder.decode(value, {stream: true});
      }
    } finally { await reader.cancel(); }
    const manifest = JSON.parse(data + decoder.decode());
    if (!manifest || typeof manifest !== 'object' || Array.isArray(manifest)) return null;
    const fields = ['id', 'name', 'short_name', 'start_url', 'scope'];
    return {url: url.href, ...Object.fromEntries(fields.filter(key => typeof manifest[key] === 'string').map(key => [key, manifest[key]]))};
  })())JS";
  [self evaluatePageScript:script completion:completion];
}
- (void)pageTranslationOperation:(NSString *)operation token:(NSString *)token translations:(NSArray<NSString *> *)translations
                       completion:(void (^)(NSDictionary *))completion {
  [self evaluatePageScript:SiteScript(kPageTranslation,@[operation,token,translations]) completion:completion];
}
- (void)readArticle:(void (^)(NSDictionary *))completion {
  [self evaluatePageScript:kReadArticle completion:completion];
}
- (void)canSuspendDocument:(void (^)(BOOL))completion {
  if(!_browser || _browser->IsLoading() || self.capturingMedia) { completion(NO); return; }
  static constexpr char check[]=R"JS((() => {
    const article = document.querySelector('article,main,[role="main"]');
    const blocked = 'form,input,textarea,select,[contenteditable],video,audio,iframe,embed,object,canvas';
    const safe = document.readyState === 'complete' &&
      article && article.querySelectorAll('p').length >= 2 && !document.querySelector(blocked) &&
      !navigator.serviceWorker?.controller &&
      !performance.getEntriesByType('resource').some(entry => performance.now() - entry.responseEnd < 5000);
    return { safe: Boolean(safe) };
  })())JS";
  [self evaluatePageScript:check completion:^(NSDictionary *result) { completion([result[@"safe"] isEqual:@YES]); }];
}
- (void)hasLoginForm:(void (^)(BOOL))completion {
  if(self.isPrivateBrowsing || !_browser || _browser->IsLoading()) { completion(NO); return; }
  static constexpr char check[]=R"JS((() => {
    const fields = Array.from(document.querySelectorAll('input[type=password]')).filter(field =>
      !field.disabled && !field.readOnly && field.getClientRects().length &&
      getComputedStyle(field).visibility === 'visible' && !field.autocomplete.includes('new-password'));
    return { available: location.protocol === 'https:' && fields.length === 1 };
  })())JS";
  [self evaluatePageScript:check completion:^(NSDictionary *result) { completion([result[@"available"] isEqual:@YES]); }];
}
- (void)readLoginDraftForOrigin:(NSString *)origin completion:(void (^)(NSDictionary *))completion {
  if(self.isPrivateBrowsing || !_browser || _browser->IsLoading() || ![origin hasPrefix:@"https://"]) { completion(nil); return; }
  auto frame=_browser->GetMainFrame();
  if(!frame || ![SiteOrigin(String(frame->GetURL())) isEqual:origin]) { completion(nil); return; }
  static constexpr char collect[]=R"JS((([expected]) => {
    if (!window.isSecureContext || location.origin !== expected) return null;
    const visible = input => !input.matches(':disabled') && !input.closest('[hidden],[inert],[aria-hidden="true"]') &&
      input.getClientRects().length && getComputedStyle(input).visibility === 'visible';
    const passwords = [...document.querySelectorAll('input[type=password]')].filter(visible);
    if (passwords.length !== 1) return null;
    const password = passwords[0], form = password.form;
    const belongsHere = url => {
      try { return new URL(url, document.URL).origin === expected; }
      catch (_) { return false; }
    };
    if (!form || form.method.toLowerCase() !== 'post' || password.autocomplete.includes('new-password') ||
        !belongsHere(form.action) || [...form.elements].some(el => el.hasAttribute('formaction') && !belongsHere(el.formAction))) return null;
    const users = [...form.querySelectorAll('input')].filter(input => visible(input) &&
      ['text','email','tel'].includes(input.type) && (input.autocomplete.includes('username') ||
      input.type === 'email' || /^(user(name)?|email|login|identifier)$/i.test(input.name || input.id)));
    if (users.length !== 1 || !users[0].value || users[0].value.length > 500 ||
        !password.value || password.value.length > 4096) return null;
    return {origin: expected, username:users[0].value, password:password.value};
  }))JS";
  [self evaluatePageScript:SiteScript(collect,@[origin]) completion:completion];
}
- (void)setVideoPictureInPictureAutomatically:(BOOL)automatic completion:(void (^)(BOOL))completion {
  static constexpr char toggle[]=R"JS((async (automatic) => {
    try {
      if (document.pictureInPictureElement) {
        if (automatic) return { changed:false };
        await document.exitPictureInPicture();
        return { changed:true };
      }
      if (!document.pictureInPictureEnabled) return { changed:false };
      const videos = Array.from(document.querySelectorAll('video')).filter(video =>
        video.readyState > 0 && !video.disablePictureInPicture && video.getClientRects().length);
      const playing = videos.find(video => !video.paused && !video.ended && video.currentTime > 0);
      const video = playing || (automatic ? null : videos[0]);
      if (!video) return { changed:false };
      await video.requestPictureInPicture();
      return { changed:true };
    } catch (_) { return { changed:false }; }
  }))JS";
  [self evaluatePageScript:SiteScript(toggle,@[@(automatic)]) userGesture:YES completion:^(NSDictionary *result) { completion([result[@"changed"] isEqual:@YES]); }];
}
- (int64_t)browserTaskIdentifier {
  if (!_browser || !CefCurrentlyOn(TID_UI)) return -1;
  const auto manager = browserTaskManager;
  return manager ? manager->GetTaskIdForBrowserId(_browser->GetIdentifier()) : -1;
}
- (void)toggleVideoPictureInPicture:(void (^)(BOOL))completion {
  [self setVideoPictureInPictureAutomatically:NO completion:completion];
}
- (void)enterPictureInPictureForPlayingVideo {
  [self setVideoPictureInPictureAutomatically:YES completion:^(BOOL changed) {}];
}
- (void)readPageMedia:(void (^)(BOOL,BOOL))completion {
  static constexpr char state[]=R"JS((() => {
    const items = Array.from(document.querySelectorAll('audio,video')).filter(item => item.readyState > 0);
    return { available: items.length > 0, playing: items.some(item => !item.paused && !item.ended) };
  })())JS";
  [self evaluatePageScript:state completion:^(NSDictionary *result) {
    completion([result[@"available"] isEqual:@YES], [result[@"playing"] isEqual:@YES]);
  }];
}
- (void)estimateWebsiteStorage:(void (^)(NSDictionary *))completion {
  static constexpr char estimate[]=R"JS((async () => {
    if (!navigator.storage?.estimate) return null;
    const { usage, quota } = await navigator.storage.estimate();
    return { usage, quota, origin:location.origin };
  })())JS";
  [self evaluatePageScript:estimate completion:completion];
}
- (void)togglePageMediaPlayback:(void (^)(BOOL))completion {
  static constexpr char toggle[]=R"JS((async () => {
    const media = [...document.querySelectorAll('video,audio')].filter(item => item.readyState > 0);
    const item = media.find(item => !item.paused && !item.ended) || media[0];
    if (!item) return { changed:false };
    try {
      if (item.paused || item.ended) await item.play();
      else item.pause();
      return { changed:true };
    } catch (_) { return { changed:false }; }
  })())JS";
  [self evaluatePageScript:toggle userGesture:YES completion:^(NSDictionary *result) { completion([result[@"changed"] isEqual:@YES]); }];
}
- (void)cancelSiteElementPick {
  if(!_browser) return;
  auto frame=_browser->GetMainFrame();
  if(frame) frame->ExecuteJavaScript(kCancelSiteElementPick,frame->GetURL(),0);
}
- (void)fillLoginForOrigin:(NSString *)origin username:(NSString *)username password:(NSString *)password
                completion:(void (^)(BOOL))completion {
  if(!_browser || self.isPrivateBrowsing || _browser->IsLoading() || ![origin hasPrefix:@"https://"]) {
    completion(NO); return;
  }
  auto frame=_browser->GetMainFrame();
  if(!frame || ![SiteOrigin(String(frame->GetURL())) isEqual:origin]) { completion(NO); return; }
  auto script=SiteScript(kFillLogin,@[origin,username,password]);
  if(script.empty()) { completion(NO); return; }
  auto host=_browser->GetHost();
  CefRefPtr<SiteElementObserver> observer=new SiteElementObserver(^(NSString *value) {
    completion([value isEqual:@"filled"]);
  });
  observer->registration=host->AddDevToolsMessageObserver(observer);
  auto params=CefDictionaryValue::Create();
  params->SetString("expression",script);
  params->SetBool("returnByValue",true);
  observer->messageID=host->ExecuteDevToolsMethod(0,"Runtime.evaluate",params);
  if(!observer->messageID) { observer->Finish(nil); return; }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC),dispatch_get_main_queue(),^{ observer->Finish(nil); });
}
- (void)focusPage {if(_browser)_browser->GetHost()->SetFocus(true);}
- (void)setContentColorTracking:(BOOL)enabled {if(_browser){ auto frame=_browser->GetMainFrame(); if(frame){ auto message=CefProcessMessage::Create("Suye.TrackContentColor"); message->GetArgumentList()->SetBool(0,enabled); frame->SendProcessMessage(PID_RENDERER,message); } }}
- (void)refreshPageColor {if(_browser){ auto frame=_browser->GetMainFrame(); if(frame)frame->SendProcessMessage(PID_RENDERER,CefProcessMessage::Create("Suye.ReadColor")); }}
- (void)invalidateFindReveal { ++_findRevealGeneration; }
- (void)findText:(NSString *)text forward:(BOOL)forward next:(BOOL)next {
  [self invalidateFindReveal];
  if(_browser) _browser->GetHost()->Find(text.UTF8String,forward,false,next);
}
- (void)stopFinding {
  [self invalidateFindReveal];
  if(_browser) _browser->GetHost()->StopFinding(true);
}
- (void)revealFindMatch:(NSRect)bounds query:(NSString *)query {
  if(!_browser) return;
  // CEF 158 passes false for Chromium's scroll_to_match argument (CEF #4372).
  const double zoom=std::pow(1.2,_browser->GetHost()->GetZoomLevel());
  NSArray *arguments=@[@(bounds.origin.x/zoom),@(bounds.origin.y/zoom),
      @(bounds.size.width/zoom),@(bounds.size.height/zoom),query];
  const NSUInteger generation=++_findRevealGeneration;
  __weak PBWebView *weakSelf=self;
  [self evaluatePageScript:SiteScript(kRevealFindMatch,arguments) userGesture:NO shouldEvaluate:^BOOL {
    PBWebView *view=weakSelf;
    return view && view->_browser && view->_findRevealGeneration==generation;
  } completion:^(NSDictionary *) {}];
}
- (void)printPage {if(_browser)_browser->GetHost()->Print();}
- (void)savePageArchive {
  NSWindow *window=self.window;
  if(!_browser || !window || window.attachedSheet) return;
  auto frame=_browser->GetMainFrame();
  NSString *host=frame ? [NSURL URLWithString:String(frame->GetURL())].host : nil;
  NSString *filename=[(host.length ? host : @"Webpage") stringByAppendingPathExtension:@"mhtml"];
  __weak PBWebView *weakView=self;
  __weak NSWindow *weakWindow=window;
  CefRefPtr<PageArchiveObserver> observer=new PageArchiveObserver(^(NSData *archive) {
    NSWindow *owner=weakWindow;
    PBWebView *view=weakView;
    if(!view || !owner.isVisible || view.window!=owner || owner.attachedSheet) return;
    void (^showError)(void)=^{
      NSWindow *target=weakWindow;
      PBWebView *current=weakView;
      if(!current || !target.isVisible || target.attachedSheet) return;
      NSAlert *alert=[NSAlert new];
      alert.messageText=PageLabel(current,@"无法存储网页。");
      [alert addButtonWithTitle:PageLabel(current,@"好")];
      [alert beginSheetModalForWindow:target completionHandler:nil];
    };
    if(!archive.length) { showError(); return; }
    NSSavePanel *panel=[NSSavePanel savePanel];
    if(UTType *type=[UTType typeWithFilenameExtension:@"mhtml"]) panel.allowedContentTypes=@[type];
    panel.nameFieldStringValue=filename;
    [panel beginSheetModalForWindow:owner completionHandler:^(NSModalResponse response) {
      if(response==NSModalResponseOK && ![archive writeToURL:panel.URL options:NSDataWritingAtomic error:nil]) {
        dispatch_async(dispatch_get_main_queue(),showError);
      }
    }];
  });
  observer->Begin(_browser->GetHost());
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,10*NSEC_PER_SEC),dispatch_get_main_queue(),^{ observer->Finish(nil); });
}
- (void)showDeveloperTools {if(_browser){ CefWindowInfo info; info.runtime_style=CEF_RUNTIME_STYLE_CHROME; CefBrowserSettings settings; _browser->GetHost()->ShowDevTools(info,new ExtensionClient,settings,CefPoint()); }}
- (void)setAudioMuted:(BOOL)muted {if(_browser)_browser->GetHost()->SetAudioMuted(muted);}
- (void)captureThumbnail:(void (^)(NSImage *))completion {
  if(!_browser || self.bounds.size.width<1 || self.bounds.size.height<1) { completion(nil); return; }
  CefRefPtr<PageImageObserver> observer=new PageImageObserver(^(NSData *data,BOOL tooLarge) {
    if(!data.length) { completion(nil); return; }
    // A switcher can request several Retina viewports together. Decode only
    // preview-sized bitmaps off the UI thread, then hand them back to AppKit.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
      CGImageSourceRef source=CGImageSourceCreateWithData((__bridge CFDataRef)data,nullptr);
      NSDictionary *options=@{(id)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                              (id)kCGImageSourceThumbnailMaxPixelSize:@560,
                              (id)kCGImageSourceShouldCacheImmediately:@YES};
      CGImageRef bitmap=source ? CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options) : nullptr;
      if(source) CFRelease(source);
      dispatch_async(dispatch_get_main_queue(), ^{
        NSImage *image=bitmap ? [[NSImage alloc] initWithCGImage:bitmap size:NSZeroSize] : nil;
        if(bitmap) CGImageRelease(bitmap);
        completion(image);
      });
    });
  });
  observer->Begin(_browser->GetHost(),false,true);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC),dispatch_get_main_queue(),^{ observer->Finish(nil); });
}
- (void)capturePageImage:(BOOL)fullPage completion:(void (^)(NSData *,BOOL))completion {
  if(!_browser || self.bounds.size.width<1 || self.bounds.size.height<1) { completion(nil,NO); return; }
  CefRefPtr<PageImageObserver> observer=new PageImageObserver(completion);
  observer->Begin(_browser->GetHost(),fullPage,false);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,8*NSEC_PER_SEC),dispatch_get_main_queue(),^{ observer->Finish(nil); });
}
- (void)browserClosed { _browser=nullptr; _client=nullptr; }
@end
