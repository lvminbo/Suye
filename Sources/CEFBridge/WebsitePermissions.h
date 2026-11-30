// Private implementation included by SuyeBridge.mm. All calls run on CEF's UI thread.
static NSDictionary *websitePolicies = @{};
static NSHashTable<PBPrivateSession *> *privateWebsiteSessions;
static NSMutableArray *sitePermissionPrompts;
static NSObject *ContentBlockerLock() {
  static NSObject *lock=[NSObject new];
  return lock;
}
static bool contentBlockingEnabled=false;
static NSSet<NSString *> *contentBlockingExceptions;
static NSString *SiteOrigin(NSString *url) {
  NSURLComponents *parts=[NSURLComponents componentsWithString:url];
  NSString *scheme=parts.scheme.lowercaseString, *host=parts.host.lowercaseString;
  if(!([scheme isEqual:@"https"] || [scheme isEqual:@"http"]) || !host.length || parts.user || parts.password || (parts.port && (parts.port.integerValue<0 || parts.port.integerValue>65535))) return nil;
  parts.scheme=scheme; parts.host=host; parts.path=@""; parts.query=nil; parts.fragment=nil;
  if(parts.port.intValue==([scheme isEqual:@"https"]?443:80)) parts.port=nil;
  return parts.URL.absoluteString;
}
static bool PermissionType(NSString *kind,cef_content_setting_types_t& type) {
  if([kind isEqual:@"camera"]) type=CEF_CONTENT_SETTING_TYPE_MEDIASTREAM_CAMERA;
  else if([kind isEqual:@"microphone"]) type=CEF_CONTENT_SETTING_TYPE_MEDIASTREAM_MIC;
  else if([kind isEqual:@"location"]) type=CEF_CONTENT_SETTING_TYPE_GEOLOCATION;
  else if([kind isEqual:@"notifications"]) type=CEF_CONTENT_SETTING_TYPE_NOTIFICATIONS;
  else if([kind isEqual:@"clipboard"]) type=CEF_CONTENT_SETTING_TYPE_CLIPBOARD_READ_WRITE;
  else if([kind isEqual:@"localNetwork"]) type=CEF_CONTENT_SETTING_TYPE_LOCAL_NETWORK;
  else if([kind isEqual:@"loopbackNetwork"]) type=CEF_CONTENT_SETTING_TYPE_LOOPBACK_NETWORK;
  else if([kind isEqual:@"popups"]) type=CEF_CONTENT_SETTING_TYPE_POPUPS;
  else return false;
  return true;
}
static void ApplySitePolicy(NSString *origin,NSString *kind,NSString *policy) {
  cef_content_setting_types_t type;
  if(!PermissionType(kind,type)) return;
  auto value=[policy isEqual:@"allow"] ? CEF_CONTENT_SETTING_VALUE_ALLOW : [policy isEqual:@"block"] ? CEF_CONTENT_SETTING_VALUE_BLOCK : [policy isEqual:@"ask"] ? CEF_CONTENT_SETTING_VALUE_ASK : CEF_CONTENT_SETTING_VALUE_DEFAULT;
  auto context=CefRequestContext::GetGlobalContext();
  context->SetContentSetting(origin.UTF8String,origin.UTF8String,type,value);
  if(type==CEF_CONTENT_SETTING_TYPE_GEOLOCATION) {
    // Chromium's approximate-location setting is a structured permission, not a
    // ContentSetting integer. Keep both representations in sync during migration.
    CefRefPtr<CefValue> setting;
    if(value!=CEF_CONTENT_SETTING_VALUE_DEFAULT) {
      setting=CefValue::Create(); auto options=CefDictionaryValue::Create();
      int option=value==CEF_CONTENT_SETTING_VALUE_ALLOW?1:value==CEF_CONTENT_SETTING_VALUE_BLOCK?2:3;
      options->SetInt("approximate",option); options->SetInt("precise",option); setting->SetDictionary(options);
    }
    context->SetWebsiteSetting(origin.UTF8String,origin.UTF8String,CEF_CONTENT_SETTING_TYPE_GEOLOCATION_WITH_OPTIONS,setting);
  }
}
static bool SetWebsiteLanguages(CefRefPtr<CefRequestContext> context, NSString *languages) {
  // Use profile preferences so changes apply without recreating browsers.
  auto value=CefValue::Create();
  value->SetString(languages.UTF8String);
  CefString error;
  const bool selected=context->SetPreference("intl.selected_languages",value,error);
  const bool accepted=context->SetPreference("intl.accept_languages",value,error);
  return selected && accepted;
}
static NSString *PrivateWebsiteLanguages(NSArray<NSString *> *languages) {
  NSString *primary=languages.firstObject;
  if(languages.count<2) return primary;
  NSRange separator=[primary rangeOfString:@"-"];
  if(separator.location==NSNotFound) return primary;
  return [NSString stringWithFormat:@"%@,%@",primary,[primary substringToIndex:separator.location]];
}
static NSArray *ConfigureWebsites(NSDictionary *preferences) {
  if(!ready) return @[];
  @synchronized(ContentBlockerLock()) {
    contentBlockingEnabled=[preferences[@"blockKnownTrackers"] isEqual:@YES];
    NSArray *entries=[preferences[@"contentBlockingExceptions"] isKindOfClass:NSArray.class] ? preferences[@"contentBlockingExceptions"] : @[];
    contentBlockingExceptions=[NSSet setWithArray:entries];
  }
  NSMutableArray *failures=[NSMutableArray array];
  NSDictionary *rules=[preferences[@"rules"] isKindOfClass:NSDictionary.class] ? preferences[@"rules"] : @{};
  NSDictionary *old=[websitePolicies[@"rules"] isKindOfClass:NSDictionary.class] ? websitePolicies[@"rules"] : @{};
  for(NSString *origin in old) for(NSString *kind in old[origin]) if(!rules[origin][kind] && [SiteOrigin(origin) isEqual:origin]) ApplySitePolicy(origin,kind,@"default");
  for(NSString *origin in rules) if([SiteOrigin(origin) isEqual:origin] && [rules[origin] isKindOfClass:NSDictionary.class]) {
    for(NSString *kind in rules[origin]) {
      NSString *policy=rules[origin][kind];
      if([policy isEqual:@"allow"] || [policy isEqual:@"block"]) ApplySitePolicy(origin,kind,policy);
    }
  }
  NSDictionary *defaults=[preferences[@"defaults"] isKindOfClass:NSDictionary.class] ? preferences[@"defaults"] : @{};
  for(NSString *kind in @[@"camera",@"microphone",@"location",@"notifications",@"clipboard",@"localNetwork",@"loopbackNetwork",@"popups"]) {
    NSString *policy=[defaults[kind] isEqual:@"block"] ? @"block" : [kind isEqual:@"popups"] ? ([defaults[kind] isEqual:@"allow"] ? @"allow" : @"block") : @"ask";
    ApplySitePolicy(@"",kind,policy);
  }
  auto context=CefRequestContext::GetGlobalContext();
  if([preferences[@"sessionOnlyCookies"] isKindOfClass:NSNumber.class] || [websitePolicies[@"sessionOnlyCookies"] isKindOfClass:NSNumber.class]) {
    auto value=[preferences[@"sessionOnlyCookies"] isEqual:@YES] ? CEF_CONTENT_SETTING_VALUE_SESSION_ONLY : CEF_CONTENT_SETTING_VALUE_DEFAULT;
    context->SetContentSetting("","",CEF_CONTENT_SETTING_TYPE_COOKIES,value);
    if(value==CEF_CONTENT_SETTING_VALUE_SESSION_ONLY && context->GetContentSetting("","",CEF_CONTENT_SETTING_TYPE_COOKIES)!=value)
      [failures addObject:@"Session Cookies"];
  }
  if([preferences[@"blockThirdPartyCookies"] isKindOfClass:NSNumber.class]) {
    auto value=CefValue::Create(); value->SetInt([preferences[@"blockThirdPartyCookies"] boolValue]?1:0); CefString error;
    if(!context->SetPreference("profile.cookie_controls_mode",value,error)) [failures addObject:@"Cookie"];
  } else if([websitePolicies[@"blockThirdPartyCookies"] isKindOfClass:NSNumber.class]) {
    CefString error;
    if(!context->SetPreference("profile.cookie_controls_mode",nullptr,error)) [failures addObject:@"Cookie"];
  }
  NSArray<NSString *> *languages=[preferences[@"languages"] isKindOfClass:NSArray.class] ? preferences[@"languages"] : @[];
  if(languages.count) {
    bool applied=SetWebsiteLanguages(context,[languages componentsJoinedByString:@","]);
    // CEF can derive the request header from the full profile preference.
    NSString *privateLanguages=PrivateWebsiteLanguages(languages);
    for(PBPrivateSession *session in privateWebsiteSessions.allObjects) {
      if(!SetWebsiteLanguages([session requestContext],privateLanguages)) applied=false;
    }
    if(!applied) [failures addObject:@"Language"];
  }
  websitePolicies=[preferences copy]; return failures;
}
static bool ShouldBlockContent(NSString *page, NSString *request) {
  NSString *pageOrigin=SiteOrigin(page);
  if(!pageOrigin) return false;
  @synchronized(ContentBlockerLock()) {
    if(!contentBlockingEnabled || [contentBlockingExceptions containsObject:pageOrigin]) return false;
  }
  NSURL *destination=[NSURL URLWithString:request];
  NSString *host=destination.host.lowercaseString;
  if(!host.length || (! [destination.scheme isEqual:@"https"] && ![destination.scheme isEqual:@"http"])) return false;
  NSString *pageHost=[NSURL URLWithString:pageOrigin].host.lowercaseString;
  static NSArray<NSString *> *domains=@[@"doubleclick.net",@"googlesyndication.com",@"google-analytics.com",
    @"adnxs.com",@"adsrvr.org",@"taboola.com",@"outbrain.com",@"scorecardresearch.com"];
  for(NSString *domain in domains) {
    NSString *suffix=[@"." stringByAppendingString:domain];
    if(([host isEqual:domain] || [host hasSuffix:suffix]) &&
       ![pageHost isEqual:domain] && ![pageHost hasSuffix:suffix]) return true;
  }
  return false;
}
static NSArray *PermissionKinds(uint32_t flags) {
  NSMutableArray *kinds=[NSMutableArray array]; uint32_t recognized=0;
  for(NSArray *pair in @[@[@(CEF_PERMISSION_TYPE_CAMERA_STREAM),@"camera"],
                         @[@(CEF_PERMISSION_TYPE_MIC_STREAM),@"microphone"],
                         @[@(CEF_PERMISSION_TYPE_GEOLOCATION),@"location"],
                         @[@(CEF_PERMISSION_TYPE_NOTIFICATIONS),@"notifications"],
                         @[@(CEF_PERMISSION_TYPE_CLIPBOARD),@"clipboard"],
                         @[@(CEF_PERMISSION_TYPE_LOCAL_NETWORK),@"localNetwork"],
                         @[@(CEF_PERMISSION_TYPE_LOOPBACK_NETWORK),@"loopbackNetwork"]]) {
    uint32_t flag=[pair[0] unsignedIntValue]; recognized|=flag; if(flags&flag) [kinds addObject:pair[1]];
  }
  return (flags&~recognized) ? nil : kinds;
}
@interface PBSitePermissionPrompt : NSObject
@property int browserID;
@property uint64_t promptID;
@property BOOL finished;
@property(strong) NSAlert *alert;
@property(copy) void (^completion)(int);
- (void)finish:(int)decision;
@end
@implementation PBSitePermissionPrompt
- (void)finish:(int)decision {
  if(self.finished) return; self.finished=YES;
  void (^block)(int)=self.completion; self.completion=nil;
  [sitePermissionPrompts removeObject:self];
  if(self.alert.window.sheetParent) [NSApp endSheet:self.alert.window returnCode:NSModalResponseCancel];
  if(block) block(decision);
}
@end
static void CancelSitePrompts(int browserID,uint64_t promptID=UINT64_MAX,bool notify=true) {
  for(PBSitePermissionPrompt *prompt in [sitePermissionPrompts copy]) if(prompt.browserID==browserID && (promptID==UINT64_MAX || prompt.promptID==promptID)) { if(!notify) prompt.completion=nil; [prompt finish:0]; }
}
static void RequestSitePermissions(PBWebView *view,CefRefPtr<CefBrowser> browser,NSString *requesting,NSArray *kinds,uint64_t promptID,void (^completion)(int)) {
  NSString *origin=SiteOrigin(requesting);
  auto main=browser->GetMainFrame();
  NSString *top=main ? SiteOrigin(String(main->GetURL())) : nil;
  NSURLComponents *parts=origin ? [NSURLComponents componentsWithString:origin] : nil;
  BOOL secure=[parts.scheme isEqual:@"https"] || [@[@"localhost",@"127.0.0.1",@"[::1]",@"::1"] containsObject:parts.host];
  if(!origin || ![origin isEqual:top] || !secure || !kinds.count) { completion(0); return; }
  BOOL allAllowed=YES;
  BOOL privateBrowsing=view.isPrivateBrowsing;
  for(NSString *kind in kinds) {
    NSString *policy=privateBrowsing ? websitePolicies[@"defaults"][kind] : (websitePolicies[@"rules"][origin][kind] ?: websitePolicies[@"defaults"][kind]);
    if([policy isEqual:@"block"]) { completion(2); return; }
    if(privateBrowsing || ![policy isEqual:@"allow"]) allAllowed=NO;
  }
  if(allAllowed) { completion(1); return; }
  if(!view.window || !view.window.isVisible || view.window.attachedSheet) { completion(0); return; }
  if(!sitePermissionPrompts) sitePermissionPrompts=[NSMutableArray array];
  PBSitePermissionPrompt *prompt=[PBSitePermissionPrompt new]; prompt.browserID=browser->GetIdentifier(); prompt.promptID=promptID;
  NSBundle *bundle=[NSBundle bundleWithPath:[NSBundle.mainBundle pathForResource:view.interfaceLanguage ofType:@"lproj"]];
  auto text=^(NSString *key){ return [bundle localizedStringForKey:key value:key table:nil]; };
  NSMutableArray *names=[NSMutableArray array];
  NSDictionary *titles=@{@"camera":@"摄像头",@"microphone":@"麦克风",@"location":@"位置",@"notifications":@"通知",
                         @"clipboard":@"读取剪贴板",@"localNetwork":@"访问本地网络",@"loopbackNetwork":@"访问此 Mac 上的服务"};
  for(NSString *kind in kinds) [names addObject:text(titles[kind])];
  prompt.alert=[NSAlert new]; prompt.alert.messageText=text(@"允许此网站使用以下功能？");
  NSString *feature=[names componentsJoinedByString:@"、"];
  const bool onlyLoopback=kinds.count==1 && [kinds.firstObject isEqual:@"loopbackNetwork"];
  if(onlyLoopback) {
    feature=text(@"此网站想连接此 Mac 上运行的应用或服务。可以拒绝，只有需要这种连接的功能会受影响。");
  }
  NSString *detail=@"记住的选择可在“网站设置”中更改。系统权限仍由 macOS 确认。";
  if(privateBrowsing) detail=@"此选择不会保存到常规浏览资料。";
  else if(onlyLoopback) detail=@"记住的选择可在“网站设置”中更改。";
  prompt.alert.informativeText=[NSString stringWithFormat:@"%@\n\n%@\n\n%@",origin,feature,text(detail)];
  [prompt.alert addButtonWithTitle:text(@"暂不允许")];
  [prompt.alert addButtonWithTitle:text(privateBrowsing ? @"仅本次允许" : @"允许并记住")];
  if(!privateBrowsing) [prompt.alert addButtonWithTitle:text(@"阻止并记住")];
  __weak PBWebView *weakView=view;
  prompt.completion=^(int decision) {
    PBWebView *current=weakView; auto frame=browser->IsValid()?browser->GetMainFrame():nullptr;
    if(!current || !frame || ![origin isEqual:SiteOrigin(String(frame->GetURL()))]) { completion(0); return; }
    if(!privateBrowsing && (decision==1 || decision==2)) {
      NSString *policy=decision==1?@"allow":@"block";
      for(NSString *kind in kinds) {
        ApplySitePolicy(origin,kind,policy);
        [[NSNotificationCenter defaultCenter] postNotificationName:@"SuyeSitePermissionChanged" object:nil userInfo:@{@"origin":origin,@"kind":kind,@"policy":policy}];
      }
    }
    completion(decision);
  };
  [sitePermissionPrompts addObject:prompt];
  [prompt.alert beginSheetModalForWindow:view.window completionHandler:^(NSModalResponse response){ [prompt finish:response==NSAlertSecondButtonReturn?1:response==NSAlertThirdButtonReturn?2:0]; }];
}
