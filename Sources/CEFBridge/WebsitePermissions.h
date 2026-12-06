// Private implementation included by SuyeBridge.mm. All calls run on CEF's UI thread.
static NSDictionary *websitePolicies = @{};
static NSHashTable<PBPrivateSession *> *privateWebsiteSessions;
static NSMutableArray<PBSitePermissionRequest *> *sitePermissionPrompts;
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
static bool SetConnectionPreference(CefRefPtr<CefPreferenceManager> manager, const char *key,
                                    CefRefPtr<CefValue> value) {
  CefString error;
  return manager && manager->HasPreference(key) && manager->CanSetPreference(key) &&
      manager->SetPreference(key,value,error);
}

static bool SetSecureDNS(NSString *choice) {
  auto manager=CefPreferenceManager::GetGlobalPreferenceManager();
  constexpr auto modeKey="dns_over_https.mode", templatesKey="dns_over_https.templates";
  if(!manager || !manager->CanSetPreference(modeKey) || !manager->CanSetPreference(templatesKey)) return false;
  if(choice==nil) {
    const auto templateReset=SetConnectionPreference(manager,templatesKey,nullptr);
    return SetConnectionPreference(manager,modeKey,nullptr) && templateReset;
  }
  auto mode=CefValue::Create(), address=CefValue::Create();
  if([choice isEqual:@"system"]) { mode->SetString("off"); address->SetString(""); }
  else if([choice isEqual:@"automatic"]) { mode->SetString("automatic"); address->SetString(""); }
  else if([choice isEqual:@"cloudflare"]) {
    mode->SetString("secure"); address->SetString("https://cloudflare-dns.com/dns-query");
  } else if([choice isEqual:@"google"]) {
    mode->SetString("secure"); address->SetString("https://dns.google/dns-query");
  } else return false;
  const auto previous=manager->GetPreference(templatesKey);
  if(!SetConnectionPreference(manager,templatesKey,address)) return false;
  if(SetConnectionPreference(manager,modeKey,mode)) return true;
  SetConnectionPreference(manager,templatesKey,previous);
  return false;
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
  if(preferences[@"requireHTTPS"] || websitePolicies[@"requireHTTPS"]) {
    CefRefPtr<CefValue> enabled;
    if([preferences[@"requireHTTPS"] isKindOfClass:NSNumber.class]) {
      enabled=CefValue::Create();
      enabled->SetBool([preferences[@"requireHTTPS"] boolValue]);
    }
    const bool regular=SetConnectionPreference(context,"https_only_mode_enabled",enabled);
    const bool incognito=SetConnectionPreference(context,"https_first_mode_incognito_enabled",enabled);
    if(!regular || (!incognito && context->HasPreference("https_first_mode_incognito_enabled")))
      [failures addObject:@"HTTPS"];
  }
  if(preferences[@"secureDNS"] || websitePolicies[@"secureDNS"]) {
    NSString *choice=[preferences[@"secureDNS"] isKindOfClass:NSString.class] ? preferences[@"secureDNS"] : nil;
    if(!SetSecureDNS(choice)) [failures addObject:@"DNS"];
  }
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
@interface PBSitePermissionRequest ()
@property(nonatomic,copy,readwrite) NSString *origin;
@property(nonatomic,copy,readwrite) NSArray<NSString *> *kinds;
@property(nonatomic,readwrite) BOOL allowsOnce;
@property(nonatomic,readwrite) BOOL privateBrowsing;
@property int browserID;
@property uint64_t promptID;
@property BOOL finished;
@property(nonatomic,weak) PBWebView *page;
@property(nonatomic,copy) void (^completion)(PBSitePermissionDecision);
@end
@implementation PBSitePermissionRequest
- (void)resolve:(PBSitePermissionDecision)decision {
  if(self.finished) return;
  self.finished=YES;
  auto completion=self.completion;
  self.completion=nil;
  [sitePermissionPrompts removeObject:self];
  PBWebView *page=self.page;
  id<PBWebViewDelegate> delegate=page.pageDelegate;
  if(page && [delegate respondsToSelector:@selector(page:dismissSitePermission:)])
    [delegate page:page dismissSitePermission:self];
  if(completion) completion(decision);
}
@end

static constexpr uint64_t MediaPermissionPromptID=UINT64_MAX-1;

static void CancelSitePrompts(int browserID,uint64_t promptID=UINT64_MAX,bool notify=true) {
  for(PBSitePermissionRequest *prompt in [sitePermissionPrompts copy]) {
    if(prompt.browserID!=browserID || (promptID!=UINT64_MAX && prompt.promptID!=promptID)) continue;
    if(!notify) prompt.completion=nil;
    [prompt resolve:PBSitePermissionDecisionDismiss];
  }
}

static NSString *SitePolicy(NSString *origin,NSString *kind,BOOL privateBrowsing) {
  NSString *rule=privateBrowsing ? nil : websitePolicies[@"rules"][origin][kind];
  return rule ?: websitePolicies[@"defaults"][kind];
}

static void RequestSitePermissions(PBWebView *view,CefRefPtr<CefBrowser> browser,NSString *requesting,
    NSArray<NSString *> *kinds,uint64_t promptID,BOOL allowsOnce,
    void (^completion)(cef_permission_request_result_t,BOOL)) {
  NSString *origin=SiteOrigin(requesting);
  auto main=browser->GetMainFrame();
  NSString *top=main ? SiteOrigin(String(main->GetURL())) : nil;
  NSURLComponents *parts=origin ? [NSURLComponents componentsWithString:origin] : nil;
  BOOL secure=[parts.scheme isEqual:@"https"] || [@[@"localhost",@"127.0.0.1",@"[::1]",@"::1"] containsObject:parts.host];
  if(!origin || ![origin isEqual:top] || !secure || !kinds.count) {
    completion(CEF_PERMISSION_RESULT_DISMISS,NO);
    return;
  }
  BOOL allAllowed=YES;
  BOOL privateBrowsing=view.isPrivateBrowsing;
  for(NSString *kind in kinds) {
    NSString *policy=SitePolicy(origin,kind,privateBrowsing);
    if([policy isEqual:@"block"]) { completion(CEF_PERMISSION_RESULT_DENY,NO); return; }
    if(privateBrowsing || ![policy isEqual:@"allow"]) allAllowed=NO;
  }
  if(allAllowed) { completion(CEF_PERMISSION_RESULT_ACCEPT,NO); return; }
  NSWindow *window=view.window;
  id<PBWebViewDelegate> delegate=view.pageDelegate;
  if(!window.isVisible || window.attachedSheet || view.isHiddenOrHasHiddenAncestor ||
     ![delegate respondsToSelector:@selector(page:presentSitePermission:)]) {
    completion(CEF_PERMISSION_RESULT_DISMISS,NO);
    return;
  }

  if(!sitePermissionPrompts) sitePermissionPrompts=[NSMutableArray array];
  PBSitePermissionRequest *prompt=[PBSitePermissionRequest new];
  prompt.browserID=browser->GetIdentifier();
  prompt.promptID=promptID;
  prompt.page=view;
  prompt.origin=origin;
  prompt.kinds=kinds;
  prompt.allowsOnce=allowsOnce;
  prompt.privateBrowsing=privateBrowsing;
  __weak PBSitePermissionRequest *weakPrompt=prompt;
  __weak PBWebView *weakView=view;
  __weak NSWindow *weakWindow=window;
  prompt.completion=^(PBSitePermissionDecision decision) {
    PBWebView *current=weakView;
    NSWindow *owner=weakWindow;
    auto frame=browser->IsValid() ? browser->GetMainFrame() : nullptr;
    if(decision==PBSitePermissionDecisionDismiss || !current || !owner.isVisible || owner.attachedSheet ||
       current.window!=owner || current.isHiddenOrHasHiddenAncestor || !frame ||
       ![origin isEqual:SiteOrigin(String(frame->GetURL()))]) {
      completion(CEF_PERMISSION_RESULT_DISMISS,NO);
      return;
    }
    for(NSString *kind in kinds) {
      if([SitePolicy(origin,kind,privateBrowsing) isEqual:@"block"]) {
        // Dismiss instead of creating a Chromium exception for a changed rule.
        completion(CEF_PERMISSION_RESULT_DISMISS,NO);
        return;
      }
    }
    BOOL accepted=NO;
    switch(decision) {
      case PBSitePermissionDecisionAllowOnce: accepted=allowsOnce; break;
      case PBSitePermissionDecisionAllowSession: accepted=privateBrowsing && !allowsOnce; break;
      case PBSitePermissionDecisionAllowAndRemember: {
        id<PBWebViewDelegate> ownerDelegate=current.pageDelegate;
        PBSitePermissionRequest *request=weakPrompt;
        accepted=!privateBrowsing && request &&
          [ownerDelegate respondsToSelector:@selector(page:rememberSitePermission:)] &&
          [ownerDelegate page:current rememberSitePermission:request];
        break;
      }
      case PBSitePermissionDecisionDismiss: break;
    }
    completion(accepted ? CEF_PERMISSION_RESULT_ACCEPT : CEF_PERMISSION_RESULT_DISMISS,
               accepted && decision==PBSitePermissionDecisionAllowOnce);
  };
  [sitePermissionPrompts addObject:prompt];
  if(![delegate page:view presentSitePermission:prompt]) [prompt resolve:PBSitePermissionDecisionDismiss];
}

static void RespondToPermissionPrompt(CefRefPtr<CefBrowser> browser,NSString *origin,NSArray<NSString *> *kinds,
    CefRefPtr<CefPermissionPromptCallback> callback,cef_permission_request_result_t result,BOOL once) {
  if(!once) { callback->Continue(result); return; }

  // The attached CEF prompt accepts synchronously on the UI thread. Chromium hands
  // the network loader its decision during Continue; remove the allow setting
  // before the next request while preserving any existing permissions.
  auto context=browser->GetHost()->GetRequestContext();
  CefString url=SiteOrigin(origin).UTF8String;
  std::vector<cef_content_setting_types_t> reset;
  for(NSString *kind in kinds) {
    cef_content_setting_types_t type;
    if(PermissionType(kind,type) && context->GetContentSetting(url,url,type)==CEF_CONTENT_SETTING_VALUE_ASK)
      reset.push_back(type);
  }
  callback->Continue(result);
  for(auto type : reset) context->SetContentSetting(url,url,type,CEF_CONTENT_SETTING_VALUE_DEFAULT);
}
